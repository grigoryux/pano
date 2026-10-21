import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Несколько расстановок и разрешение экрана «как человек»: настоящее окно программы в невидимом окне, нажатия настоящими событиями
// мыши (системный список разрешений — его средствами, см. `HiddenWindow.nativeControl`). Нажатие доходит до службы — один раз.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно: расстановки и разрешение экрана", .serialized, .timeLimit(.minutes(1)))
struct ArrangementsWindowTests {
    func setModeCalls(_ rig: ModelRig) -> [FakeDisplayControl.Call] {
        rig.displays.calls.filter { if case .setMode = $0 { true } else { false } }
    }

    @Test("Капсула другой расстановки на главной странице включает её: выбор, затем «Вернуть»; итог — с её именем")
    func chipSwitches() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.activeArrangement?.name == "Работа")
        #expect(await window.frame("arrangement.arr-work") != nil, "выбранная — капсулой")
        #expect(await window.click("arrangement.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.contains(.restoreNow(dryRun: false)), "включить — значит сразу поставить окна, как в ней")
        #expect(!rig.displays.calls.contains(.applyNow), "экраны не двигаются: их раскладка у расстановок общая")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.model.banner?.text.hasPrefix("Расстановка «Монтаж» включена · ") == true, "\(rig.model.banner as Any)")

        #expect(await window.click("arrangement.arr-edit"))
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1, "нажатие на выбранную ничего не делает")
    }

    @Test("В конце строки расстановок тихо сказано, сколько окон в выбранной; выбрали другую — подпись про неё")
    func summaryOfActive() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let summary = try #require(await window.frame("arrangement.summary"), "подпись в строке расстановок")
        let new = try #require(await window.frame("arrangement.new"))
        #expect(summary.minX >= new.maxX, "подпись — в конце строки, после «Запомнить как новую»")
        #expect(ArrangementChips.summary(try #require(rig.model.activeArrangement)) == "9 окон на 4 столах")
        #expect(await window.click("arrangement.arr-edit"))
        await rig.model.waitForActions()
        #expect(ArrangementChips.summary(try #require(rig.model.activeArrangement)) == "6 окон на 2 столах", "подпись — о выбранной")
        #expect(await window.frame("arrangement.summary") != nil)
    }

    @Test("«Запомнить» при нескольких расстановках называет обновлённую по имени")
    func rememberNamesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Расстановка «Работа» запомнена · 4 монитора · 9 окон", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("«Запомнить как новую»: экраны, затем окна новой расстановкой «Расстановка 3»; она становится выбранной")
    func newChipSavesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("arrangement.new"))
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Расстановка 3")) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.contains(.saveCurrentLayout), "раскладка экранов общая для расстановок — запоминается тоже")
        #expect(rig.model.activeArrangement?.name == "Расстановка 3")
        #expect(rig.model.banner?.text.hasPrefix("Новая расстановка «Расстановка 3» запомнена") == true, "\(rig.model.banner as Any)")
    }

    @Test("Без доступа к окнам новую расстановку не запомнить: капсула погашена, нажатие ничего не делает")
    func newChipNeedsPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        #expect(!rig.model.canSaveNewArrangement)
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("arrangement.new") != nil, "капсула есть, но погашена")
        _ = await window.click("arrangement.new")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
    }

    @Test("Правая панель «Расстановки»: «Включить», переименование и удаление с подтверждением доходят до службы")
    func inspectorActions() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)

        #expect(await window.click("arrangement.switch.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()

        #expect(await window.click("arrangement.rename.arr-work"))
        #expect(rig.model.renamingArrangement == "arr-work" && rig.model.arrangementDraft == "Работа")
        rig.model.arrangementDraft = "  Видео  "
        await window.settle(200)
        await rig.time.advance(1)  // «Сохранить» сразу после «Переименовать» не принимается (двойной щелчок)
        #expect(await window.click("arrangement.saveName"))
        #expect(await eventually { rig.windows.calls.contains(.renameArrangement("arr-work", "Видео")) }, "имя без лишних пробелов")
        await rig.model.waitForActions()

        #expect(await window.click("arrangement.delete.arr-edit"))
        #expect(rig.model.pendingArrangementDeletion == "arr-edit")
        #expect(await window.click("arrangement.confirmDelete"))
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains(.deleteArrangement("arr-edit")), "сразу после вопроса «да» не принимается (двойной щелчок)")
        await rig.time.advance(1)
        #expect(await window.click("arrangement.confirmDelete"))
        #expect(await eventually { rig.windows.calls.contains(.deleteArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .deleteArrangement("arr-edit") }.count == 1)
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
        #expect(rig.model.banner?.text == "TriFold-L: 2560×1600 · запомнено", "\(rig.model.banner as Any)")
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
