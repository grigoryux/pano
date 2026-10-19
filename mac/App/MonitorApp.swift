import AppKit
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
            Text("Каркас (этап M0)")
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
    /// Программа живёт в строке меню: закрытие последнего окна её не завершает.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
