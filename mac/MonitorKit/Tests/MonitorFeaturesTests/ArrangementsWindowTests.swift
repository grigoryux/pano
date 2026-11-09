import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Несколько профилей (модель) и разрешение экрана «как человек»: настоящее окно программы в невидимом окне, нажатия настоящими
// событиями мыши (системный список разрешений — его средствами, см. `HiddenWindow.nativeControl`). Нажатие доходит до службы — один раз.
// Карточки профилей и их меню — `ProfilesWindowTests`.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно: профили (модель) и разрешение экрана", .serialized, .timeLimit(.minutes(1)))
struct ArrangementsWindowTests {
    func setModeCalls(_ rig: ModelRig) -> [FakeDisplayControl.Call] {
        rig.displays.calls.filter { if case .setMode = $0 { true } else { false } }
    }

    private func restores(_ rig: ModelRig) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
    }

    @Test("Мониторы стоят не так — нажатие на карточку сначала ставит их, потом окна; мониторы не встали — выбор остаётся, окна не трогаются, итог так и говорит")
    func chipFixesMonitorsFirst() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.applyArrangement("arr-edit"))
        #expect(rig.windows.calls.contains(.selectArrangement("arr-edit")))
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1, "сначала мониторы")
        #expect(restores(rig) == 1, "затем окна")
        #expect(rig.model.banner?.text == "Включила профиль «Монтаж»", "\(rig.model.banner as Any)")

        let stuck = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        stuck.displays.applyResult = .failed("macOS вернула своё положение мониторов")
        await stuck.start()
        defer { stuck.model.stop() }
        await stuck.model.run(.applyArrangement("arr-edit"))
        #expect(stuck.windows.calls.contains(.selectArrangement("arr-edit")), "выбор сделан")
        #expect(restores(stuck) == 0, "мониторы не встали — окна не трогаем")
        #expect(stuck.model.activeArrangement?.name == "Монтаж", "выбор остаётся")
        #expect(stuck.model.banner?.text == "Включила профиль «Монтаж», но мониторы не встали: macOS вернула своё положение мониторов",
                "\(stuck.model.banner as Any)")
        #expect(stuck.model.banner?.tone == .bad)
    }

    @Test("«Запомнить» при нескольких профилях — коротко «Запомнила в «Работа»»: куда легли окна; какой обновит, сказано и в подсказке кнопки")
    func rememberNamesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Запомнила в «Работа»", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("Пустое имя не уходит в службу; «Отмена» закрывает поле имени")
    func renameRules() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.beginRename("arr-edit")
        rig.model.arrangementDraft = "   "
        rig.model.commitRename()
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .renameArrangement = $0 { true } else { false } })
        #expect(rig.model.renamingArrangement == "arr-edit", "поле остаётся: имя пустое")
        rig.model.cancelRename()
        #expect(rig.model.renamingArrangement == nil)
        rig.model.stop()
    }

    @Test("Разрешение: системный список на карточке экрана достижим; выбор ставит разрешение именно этому экрану — один раз")
    func resolutionPicker() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left]?.isEmpty == false }, "разрешения прочитаны при открытии окна")
        await window.settle(300)
        let popup = try #require(await window.nativeControl(NSPopUpButton.self, in: "resolution.левая"))
        #expect(window.isReachable(popup))
        #expect(window.frames.frame("resolution.reason.левая") == nil, "список доступен — строки причины под ним нет")
        #expect(popup.itemTitles.contains("1280×800 · Retina · по умолчанию"), "\(popup.itemTitles)")
        let index = try #require(popup.itemTitles.firstIndex(of: "2560×1600"), "\(popup.itemTitles)")
        // Пункт системного списка — его собственным действием (как при выборе мышью; цикл слежения меню не запускается).
        let menu = try #require(popup.menu)
        menu.performActionForItem(at: index)
        #expect(await eventually { setModeCalls(rig) == [.setMode("L-2560", MonitorFixtures.left)] })
        await rig.model.waitForActions()
        #expect(rig.model.banner?.text == "TriFold-L: 2560×1600", "\(rig.model.banner as Any)")
        #expect(rig.model.modeOptions[MonitorFixtures.left]?.first(where: \.isCurrent)?.id == "L-2560", "список перечитан: новое — «сейчас»")
        #expect(setModeCalls(rig).count == 1)
    }

    @Test("Выбор того же разрешения ничего не ставит; без подтверждённого набора список погашен")
    func resolutionRules() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left] != nil })
        await rig.model.run(.setMode(MonitorFixtures.left, "L-2048"))
        #expect(setModeCalls(rig).isEmpty, "уже стоит — служба не зовётся")
        rig.model.stop()

        let busy = ModelRig(display: DisplayLayerState(status: .settling(since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: true))
        await busy.start()
        #expect(!busy.model.canSetMode, "экраны меняются — разрешение не трогаем")
        await busy.model.run(.setMode(MonitorFixtures.left, "L-2560"))
        #expect(setModeCalls(busy).isEmpty)
        busy.model.stop()
    }
}
