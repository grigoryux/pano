import AppKit
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import MonitorMac
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Monitor — программа в строке меню, которая возвращает расстановку экранов и окон. Оболочка нарочно тонкая:
// только сцены. Всё остальное — в пакете MonitorKit (там же тесты и листы состояний).
//
//   • Меню — обычное системное (`MenuBarExtra` со стилем `.menu`), не окно-поповер: оно не берёт фокус.
//   • Окно одно (сцена `Window`) и не открывается само: ни при запуске (`.suppressed`), ни при восстановлении
//     сеанса (`.disabled`). Открывает его только владелец — пунктом меню или повторным запуском программы.
//   • Сцены `Settings` нет: настройки — одна из панелей окна.
//
// ⛔ Программа никогда не выхватывает фокус сама. Единственное место, где она выходит на передний план, —
// `OwnerAction.bringForward()` (MonitorFeatures); зовётся из нажатий владельца и из повторного запуска, за этим следит
// scripts/lint.sh. За этим Mac работает человек.
// ═══════════════════════════════════════════════════════════════════════════════

struct MonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = LiveFactory.model()

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.menu)

        Window(LiveFactory.displayName, id: MainWindow.sceneID) {
            MainWindow(model: model)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        // Высота подобрана так, чтобы «Сейчас» — состояние, холст и кнопки действий — помещалось без прокрутки.
        .defaultSize(width: 940, height: 790)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var displayEvents: DisplayEventSource?

    /// Программа живёт в строке меню: закрытие последнего окна её не завершает.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Слой экранов работает с первого запуска: запись событий (ступень L0) и координатор в режиме тени. Автоприменение
        // выключено, пока владелец не включит его; ничего не меняется без его решения.
        let paths = MonitorPaths.live()
        let log = JSONLEventLog(url: paths.eventsFile)
        let info = Bundle.main.infoDictionary
        log.record(LogEvent("app.start", [
            "bundle": .string(Bundle.main.bundleIdentifier ?? "?"),
            "version": .string(info?["CFBundleShortVersionString"] as? String ?? "?"),
            "build": .string(info?["CFBundleVersion"] as? String ?? "?"),
            "macos": .string(ProcessInfo.processInfo.operatingSystemVersionString),
        ]))
        let probe = LiveDisplayProbe()
        let recorder = DisplayRecorderCore(probe: probe, sink: log, clock: ContinuousClock(), annotator: WindowCountAnnotator.annotate)
        let coordinator = DisplayCoordinator(
            probe: probe, modes: CGModeCatalog(), applier: DisplayLayoutApplier(api: CGDisplayConfigAPI()),
            store: LayoutStore(url: paths.layoutsFile, sink: log), sink: log, clock: ContinuousClock())
        let source = DisplayEventSource(
            receivers: [recorder, coordinator],
            onStart: {
                await recorder.start()
                await coordinator.start()
            })
        source.start()
        displayEvents = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        displayEvents?.stop()
    }

    /// Повторный запуск уже работающей программы (двойной щелчок по ней в Finder, `open`, Spotlight): значок в строке
    /// меню может спрятаться за вырез экрана, и это единственный способ достучаться до окна. Это просьба владельца,
    /// поэтому окно открывается и выходит вперёд — через ту же команду, что и пункт меню «Открыть окно».
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        LiveFactory.model().perform(.openWindow(nil))
        return true
    }
}
