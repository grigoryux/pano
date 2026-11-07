import AppKit
import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import MonitorMac
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Сборка настоящей программы: все службы создаются один раз, здесь же связываются между собой.
//
//   экраны:  колбэки системы и сон → запись событий и координатор экранов → (фазы) → координатор окон;
//   окна:    события рабочего стола (стол, запуск программы, сон) → координатор окон;
//   окно программы: модель на переводчиках (`MonitorBridge`) поверх координаторов; один переключатель
//            «Автовосстановление» ведёт и экраны, и окна.
//
// Автовосстановление выключено, пока владелец не включит его (режим тени): координаторы считают и пишут в журнал, что
// сделали бы, но ничего не меняют. «Применить сейчас» срабатывает и при выключенном.
// ═══════════════════════════════════════════════════════════════════════════════

/// Живой слой затемнения подходит порту окна как есть.
extension ScreenDimmer: DimmingControlling {}
/// Так же и живая скорость курсора (`@retroactive`: оболочка — единственное место, где слой и порт встречаются).
extension LivePointerSpeed: @retroactive PointerSpeedControlling {}

@MainActor
final class LiveRuntime {
    let paths: MonitorPaths
    let log: JSONLEventLog
    let model: AppModel

    private let recorder: DisplayRecorderCore<ContinuousClock>
    private let displayCoordinator: DisplayCoordinator<ContinuousClock>
    private let displayAdapter: DisplayControlAdapter<ContinuousClock>
    private let windowCoordinator: WindowCoordinator
    private let windowTriggers: WorkspaceTriggers
    private let windowAdapter: WindowControlAdapter
    private let displayEvents: DisplayEventSource
    private let dimmer: ScreenDimmer
    private var windowLoop: Task<Void, Never>?
    private var started = false

    init(installed: InstalledCopy?) {
        let paths = MonitorPaths.live()
        let log = JSONLEventLog(url: paths.eventsFile)
        let info = Bundle.main.infoDictionary
        log.record(LogEvent("app.start", [
            "bundle": .string(Bundle.main.bundleIdentifier ?? "?"),
            "version": .string(info?["CFBundleShortVersionString"] as? String ?? "?"),
            "build": .string(info?["CFBundleVersion"] as? String ?? "?"),
            "macos": .string(ProcessInfo.processInfo.operatingSystemVersionString),
        ]))

        // Экраны.
        let probe = LiveDisplayProbe()
        let store = LayoutStore(url: paths.layoutsFile, sink: log)
        let recorder = DisplayRecorderCore(probe: probe, sink: log, clock: ContinuousClock(), annotator: WindowCountAnnotator.annotate)
        let displayCoordinator = DisplayCoordinator(
            probe: probe, modes: CGModeCatalog(), applier: DisplayLayoutApplier(api: CGDisplayConfigAPI()),
            store: store, sink: log, clock: ContinuousClock())

        // Окна: режим тени, пока владелец не включит автовосстановление. Места экранов для показа рабочих столов, пока набор не
        // подтверждён (первый запуск, неполный набор), — те же, что на холсте окна (с тем же чтением подключений).
        let connections = LiveConnectionProbe()
        let windowLayer = LiveWindowLayer.make(
            paths: paths, events: log, screenSlots: ScreenSlotsAdapter(probe: probe, store: store, connections: connections))
        let windowAdapter = WindowControlAdapter(backend: windowLayer.coordinator, windowsFile: paths.windowsFile)
        // Установка DisplayLink Manager — только по нажатию владельца: скачать с сайта производителя, проверить подпись, открыть установщик.
        let displayAdapter = DisplayControlAdapter(
            coordinator: displayCoordinator, store: store, probe: probe, sink: log, connections: connections,
            installer: LiveDisplayLinkInstaller(folder: LiveDisplayLinkInstaller.cacheFolder(for: paths), sink: log),
            autoApplyChanged: { [windowAdapter] on in await windowAdapter.setAutoRestore(on) })

        let permission = PermissionAdapter(
            checker: AXPermissionProbe(), memoryFile: paths.dataRoot.appending(path: "permission.json"),
            request: { AXPermissionRequest.show() })

        self.paths = paths
        self.log = log
        self.recorder = recorder
        self.displayCoordinator = displayCoordinator
        self.displayAdapter = displayAdapter
        self.windowCoordinator = windowLayer.coordinator
        self.windowTriggers = windowLayer.triggers
        self.windowAdapter = windowAdapter
        self.displayEvents = DisplayEventSource(
            receivers: [recorder, displayCoordinator],
            onStart: {
                await recorder.start()
                await displayCoordinator.start()
            })
        self.dimmer = ScreenDimmer()
        self.model = AppModel(
            displays: displayAdapter,
            windows: windowAdapter,
            permissions: permission,
            loginItem: LiveLoginItem(),
            settings: JSONSettingsStore(url: paths.settingsFile),
            installedCheck: { installed?.update() },
            dimmer: dimmer,
            pointerSpeed: LivePointerSpeed(folder: paths.dataRoot, home: paths.home, sink: log)
        )
    }

    /// Запускает слежение: колбэки экранов, запись событий, координаторы. Повторный вызов ничего не делает. Окна и
    /// экраны при этом не меняются: автовосстановление выключено, пока владелец не включит его.
    func start() {
        guard !started else { return }
        started = true
        displayAdapter.start()
        windowAdapter.start()
        displayEvents.start()
        // Фазы экранов («неустойчиво», «подтверждено», «не удалось») — слою окон: он сам решает, когда снимать и возвращать окна.
        let phases = displayCoordinator.phases
        let triggers = windowTriggers.stream
        let windows = windowCoordinator
        windowLoop = Task { await windows.run(phases: phases, triggers: triggers) }
    }

    func stop() {
        guard started else { return }
        started = false
        displayEvents.stop()
        windowLoop?.cancel()
        windowLoop = nil
        displayAdapter.stop()
        windowAdapter.stop()
        let recorder = self.recorder
        let coordinator = self.displayCoordinator
        Task {
            await recorder.stop()
            await coordinator.stop()
        }
    }
}
