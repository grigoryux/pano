import AppKit
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Снимки строки «Скорость курсора» в НАСТОЯЩЕМ окне (системные переключатель и ползунок, а не двойники листов): правая панель
// «Настройки» на обычной ширине, состояния строки, обе темы. Только с `PANO_RENDER_DIR` (папка для снимков); в гейте не идут.
// Смотреть глазами: листы состояний меряют двойники иначе, чем системные элементы (см. «Ловушки» в CLAUDE.md).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Снимки строки «Скорость курсора»", .serialized, .timeLimit(.hangGuard(minutes: 2)), .enabled(if: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] != nil))
struct PointerSpeedRenders {
    private static var directory: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] ?? NSTemporaryDirectory())
    }

    @Test("Правая панель настроек: выключено с прежней программой, работает (вход выключен и включён), ниже максимума, отказ", arguments: ["dark", "light"])
    func states(theme: String) async throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let cases: [(name: String, state: PointerSpeedState, enabled: Bool, percent: Int, login: Bool)] = [
            ("legacy", .legacyHelperRunning, false, 45, false),
            ("active-login-off", .active, true, 45, false),
            ("active-login-on", .active, true, 100, true),
            ("needs-maximum", .needsMaximum, true, 70, true),
            ("failed", .failed("Скоростью курсора уже управляет другая программа. Выключите в ней ускорение и повторите."), true, 20, true),
        ]
        for item in cases {
            let layer = FakePointerSpeed()
            await layer.script([item.state])
            let rig = ModelRig(
                settings: AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: item.enabled, percent: item.percent)),
                pointerSpeed: layer)
            await rig.start()
            if item.login { rig.model.setLoginItem(true) }
            #expect(await eventually { rig.model.pointerSpeedState == item.state }, "\(item.name)")
            rig.model.togglePane(.settings)
            let window = HiddenWindow(InspectorPanel(model: rig.model), size: NSSize(width: InspectorPanel.idealWidth, height: 760))
            window.window.appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
            await window.settle(900)
            #expect(window.snapshot(to: Self.directory.appending(path: "pointer-\(item.name)-\(theme).png")), "снимок «\(item.name)»")
            window.close()
            rig.model.stop()
        }
    }
}
