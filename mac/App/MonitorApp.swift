import AppKit
import MonitorCore
import MonitorDisplays
import MonitorMac
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Monitor — программа в строке меню, которая возвращает расстановку экранов и окон. Оболочка нарочно тонкая:
// только сцены и меню. Всё остальное — в пакете MonitorKit (там же тесты и снимки).
//
// ⛔ Программа никогда не выхватывает фокус: никаких NSApp.activate и поднятия окон поверх чужих, кроме
// обработчика клика самого владельца (`OwnerAction`, этап M4; за этим следит scripts/lint.sh).
// За этим Mac работает человек.
// ═══════════════════════════════════════════════════════════════════════════════

struct MonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Системное меню (не окно-поповер): открывается без активации программы и не забирает фокус.
        MenuBarExtra {
            Text("Запись событий экранов включена")
            Text("Журнал: ~/Library/Logs/Monitor/events.jsonl")
            Divider()
            Button("Выйти") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "display.2")
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var displayEvents: DisplayEventSource?

    /// Программа живёт в строке меню: закрытие последнего окна её не завершает.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ступень L0: только запись. Что происходит с экранами при пробуждении и переподключении, ложится в журнал;
        // ничего не применяется и не меняется.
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
        // Координатор по умолчанию в режиме тени: оценивает набор и пишет в журнал, что сделал бы; применяет только если
        // владелец включил автоприменение (или нажал «Применить сейчас»).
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
}
