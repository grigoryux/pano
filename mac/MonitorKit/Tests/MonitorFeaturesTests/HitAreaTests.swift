import AppKit
import Foundation
import MonitorCore
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Нажатия рядом с макетом. Обои «Заполнить» больше экрана и обрезаны на вид, но `clipShape` режет рисунок, а не область нажатий: невидимый
// край квадратных обоев лежал поверх карточек профилей и крупной строки панели и забирал нажатия себе («···» и «Отменить» не отзывались).
// Макет только показывает: мышь берут одни места окон, которые можно перетащить.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Обои больше экрана: кнопки рядом с макетом нажимаются", .serialized, .timeLimit(.hangGuard))
struct HitAreaTests {
    private typealias F = MonitorFixtures

    /// Подключён один ноутбук: на малом макете он крупный, и обои заходят на крупную строку панели дальше всего.
    private func laptopOnly(_ rig: ModelRig) async {
        rig.displays.monitors = MonitorsCanvasModel(monitors: F.monitors().filter(\.isBuiltIn))
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == 1 && !rig.model.profiles.isEmpty }
    }

    @Test("Окно обычного размера: «···» открывается у каждой карточки профиля", arguments: [NSSize(width: 1120, height: 980), NSSize(width: 900, height: 760)])
    func moreButtons(size: NSSize) async {
        let rig = ModelRig()
        rig.windows.infoList = F.threeProfileWindowProfiles()
        await rig.start()
        let window = stage(rig, size: size)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        for profile in rig.model.arrangements {
            #expect(await window.click("profile.\(profile.id).more"))
            #expect(await eventually(steps: 400) { rig.model.profileMenu == profile.id }, "«···» у «\(profile.name)»")
            rig.model.closeProfileMenu()
            await window.settle(200)
        }
    }

    @Test("Панель, подключён один ноутбук: ответ на вопрос и «Отменить» под крупной строкой нажимаются")
    func panelAnswers() async {
        let asks = ModelRig(permission: .notGranted)
        await laptopOnly(asks)
        let question = panel(asks)
        await question.settle(400)
        #expect(await question.click("status.callToAction"))
        #expect(await eventually(steps: 400) { asks.permissions.requestCount == 1 }, "«Выдать доступ…»")
        question.close()
        asks.model.stop()

        let returned = ModelRig(windows: WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: F.referenceNow), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true, confirmedSetID: F.oldSetID))
        await laptopOnly(returned)
        let window = panel(returned)
        await window.settle(400)
        #expect(await window.click("popover.undo"))
        #expect(await eventually(steps: 400) { returned.windows.calls.contains(.undo) })
        window.close()
        returned.model.stop()
    }

    private func panel(_ rig: ModelRig) -> HiddenWindow {
        HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 860))
    }
}
