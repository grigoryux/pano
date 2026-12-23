import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Подключение через DisplayLink в окне (владелец 21.10.2026: «по драйверу подключения в интерфейсе вообще непонятно что и как»):
// подпись подключения под именем монитора и строка о следствии, кого ждём и почему, «Запустить DisplayLink Manager», когда программа
// выключена. Нажатия — настоящими событиями мыши.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно: монитор через DisplayLink", .serialized, .timeLimit(.hangGuard))
struct DisplayLinkWindowTests {
    let now = MonitorFixtures.referenceNow
    var waiting: RestoreStatus { .assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)) }

    // MARK: Тексты состояния

    @Test("Ждём монитор через DisplayLink: по имени, почему он позже; DisplayLink Manager выключен — «Запустить DisplayLink Manager»")
    func waitingTexts() {
        let late = StatusPresenter.present(
            waiting, now: now, autoRestore: true, missing: .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false))
        #expect(late.title == "Ждём TriFold-R · 7 с", "\(late.title)")
        #expect(late.subtitle == "Он через DisplayLink — появляется позже")
        #expect(late.callToAction == nil)

        let off = StatusPresenter.present(
            waiting, now: now, missing: .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true))
        #expect(off.subtitle == "Выключен DisplayLink Manager — без него TriFold-R не появится")
        #expect(off.callToAction == StatusCallToAction(title: "Запустить DisplayLink Manager", command: .startDisplayLink),
                "кнопка запускает программу — так и названа, полным именем программы")

        let plain = StatusPresenter.present(waiting, now: now)
        #expect(plain.title == "Ждём ещё 1 монитор · 7 с" && plain.callToAction == nil && plain.subtitle == nil, "кого ждём, не понять — без имени")
    }

    @Test("Неполный набор: DisplayLink Manager выключен — «Запустить DisplayLink Manager»; работает — проверить провод, «Запомнить», если так и надо")
    func incompleteTexts() {
        let off = StatusPresenter.present(
            .incompleteSet(have: 3, want: 4), now: now, missing: .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true))
        #expect(off.subtitle == "Выключен DisplayLink Manager — без него TriFold-R не появится")
        #expect(off.callToAction?.command == .startDisplayLink)
        let cable = StatusPresenter.present(
            .incompleteSet(have: 3, want: 4), now: now, missing: .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false))
        #expect(cable.subtitle == "Проверьте провод TriFold-R или нажмите «Запомнить»" && cable.callToAction?.command == .remember)
    }

    @Test("Кого не хватает — из холста: пропавший монитор DisplayLink по имени; драйвер выключен — «выключен»; пропало двое — без имени")
    func missingFromCanvas() async {
        let rig = ModelRig()
        rig.displays.monitors = MonitorFixtures.rightWithDisplayLinkOff()
        await rig.start()
        #expect(rig.model.missingScreen == .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true))
        rig.displays.monitors = MonitorFixtures.lateRight()
        await rig.model.reloadCanvas()
        #expect(rig.model.missingScreen == .init(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false))
        var two = MonitorFixtures.lateRight()
        two.monitors[0].presence = .ghost(waitingSince: nil)
        two.monitors[0].link = .direct
        rig.displays.monitors = two
        await rig.model.reloadCanvas()
        #expect(rig.model.missingScreen == nil, "двое пропали, и драйвер работает — по имени не назвать")
        rig.model.stop()
    }

    // MARK: Окно

    @Test("Подпись под именем — как подключён: «напрямую», «через DisplayLink», «встроенный»; место — только когда по имени монитор не узнать")
    func connectionCaptions() throws {
        let monitors = MonitorFixtures.monitors()
        func monitor(_ slot: SlotID) throws -> CanvasMonitor { try #require(monitors.first { $0.slot == slot }) }
        #expect(try ScreenCard.caption(for: monitor(MonitorFixtures.left)) == "напрямую")
        #expect(try ScreenCard.caption(for: monitor(MonitorFixtures.middle)) == "напрямую")
        #expect(try ScreenCard.caption(for: monitor(MonitorFixtures.right)) == "через DisplayLink")
        #expect(try ScreenCard.caption(for: monitor(MonitorFixtures.laptop)) == "встроенный")
        #expect(try ScreenCard.caption(for: monitor(MonitorFixtures.right), sharesName: true) == "правая · через DisplayLink", "двое с одним именем")
        var other = try monitor(MonitorFixtures.left)
        other.link = .otherDriver
        #expect(ScreenCard.caption(for: other) == "через драйвер")
        other.link = .unknown
        #expect(ScreenCard.caption(for: other) == "левая", "неизвестно — о подключении ни слова")
        #expect(ScreenCard.caption(for: other, sharesName: true) == "левая", "место не повторяется")
        let waiting = try #require(MonitorFixtures.lateRight().monitors.first { $0.slot == MonitorFixtures.right })
        #expect(ScreenCard.caption(for: waiting) == "ждём")
        let gone = try #require(MonitorFixtures.missingRight.monitors.first { $0.slot == MonitorFixtures.right })
        #expect(ScreenCard.caption(for: gone) == "не подключён")
        #expect(ScreenCard.caption(for: gone, sharesName: true) == "правая · не подключён")
    }

    @Test("В окне: подпись подключения у внешних мониторов, у ноутбука её нет (он встроенный)")
    func connectionCaptionsInWindow() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        for slot in ["левая", "средняя", "правая"] {
            #expect(await window.frame("monitor.link.\(slot)") != nil, "у «\(slot)» сказано, как подключена")
        }
        #expect(window.frames.frame("monitor.link.ноутбук") == nil, "у ноутбука — «встроенный»")
    }

    @Test("DisplayLink Manager выключен, правую ждём: «Запустить DisplayLink Manager» в окне запускает его — один раз, итог словами")
    func startFromWindow() async {
        let rig = ModelRig(display: DisplayLayerState(
            status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false))
        rig.displays.monitors = MonitorFixtures.rightWithDisplayLinkOff()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(rig.model.systemBanner?.primary?.command == .startDisplayLink, "\(rig.model.systemBanner as Any)")
        #expect(await window.click("banner.primary"), "кнопка — под вопросом наверху страницы")
        #expect(await eventually { rig.displays.calls.contains(.startDisplayLink) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .startDisplayLink }.count == 1)
        #expect(rig.model.banner?.text == "DisplayLink Manager запускается — монитор появится через несколько секунд", "\(rig.model.banner as Any)")
        #expect(rig.model.canvas.displayLink?.running == true, "холст перечитан: драйвер работает")
    }

    @Test("Панель из строки меню: та же кнопка «Запустить DisplayLink Manager» доходит до службы")
    func startFromPopover() async {
        let rig = ModelRig(display: DisplayLayerState(
            status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false))
        rig.displays.monitors = MonitorFixtures.rightWithDisplayLinkOff()
        await rig.start()
        let window = HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 760))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.displays.calls.contains(.startDisplayLink) })
        await rig.model.waitForActions()
    }

    @Test("Не запустился — итог плохой и говорит почему, без приставки, повторяющей название программы")
    func startFailure() async {
        let rig = ModelRig()
        rig.displays.startDisplayLinkResult = .failed("DisplayLink Manager не запустился — откройте его из папки «Программы»")
        await rig.start()
        await rig.model.run(.startDisplayLink)
        #expect(rig.model.banner?.tone == .bad)
        #expect(rig.model.banner?.text == "DisplayLink Manager не запустился — откройте его из папки «Программы»")
        rig.displays.startDisplayLinkResult = ActionResult(.failed)
        await rig.model.run(.startDisplayLink)
        #expect(rig.model.banner?.text == "Не получилось запустить DisplayLink Manager", "служба не сказала почему — общими словами")
        rig.model.stop()
    }
}
