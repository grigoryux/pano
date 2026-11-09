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
// Капсулы расстановок — в шапке окна (её рисованная копия `WindowHeaderRow` над окном тестов, рамки `toolbar.arrangement.*`).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно: расстановки и разрешение экрана", .serialized, .timeLimit(.minutes(1)))
struct ArrangementsWindowTests {
    func setModeCalls(_ rig: ModelRig) -> [FakeDisplayControl.Call] {
        rig.displays.calls.filter { if case .setMode = $0 { true } else { false } }
    }

    private func restores(_ rig: ModelRig) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
    }

    @Test("Капсула — целиком: другая — выбор и сразу окна, как в ней («Включила профиль «Монтаж»»); второй щелчок двойного по ставшей выбранной ничего не запускает; через секунду выбранная — то же, что «Вернуть»")
    func chipAppliesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.activeArrangement?.name == "Работа")
        #expect(await window.frame("toolbar.arrangement.arr-work") != nil, "выбранная — капсулой в шапке")
        #expect(await window.click("toolbar.arrangement.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "включить — значит сразу поставить окна, как в ней")
        #expect(!rig.displays.calls.contains(.applyNow), "мониторы стоят как надо — их не двигаем")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.model.banner?.text == "Включила профиль «Монтаж»", "\(rig.model.banner as Any)")

        await window.settle(200)
        #expect(await window.click("toolbar.arrangement.arr-edit"))  // второй щелчок того же двойного — уже по выбранной
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "второй щелчок двойного «Вернуть» не запускает")

        await rig.time.advance(1)
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        #expect(await window.click("toolbar.arrangement.arr-edit"))
        await rig.model.waitForActions()
        #expect(restores(rig) == 2, "нажатие на выбранную — «Вернуть»")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1, "выбирать уже нечего")
        #expect(rig.model.banner?.text == "Вернула на места", "\(rig.model.banner as Any)")
    }

    @Test("Мониторы стоят не так — капсула сначала ставит их, потом окна; мониторы не встали — выбор остаётся, окна не трогаются, итог так и говорит")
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

    @Test("Капсулы в шапке по порядку: «pano» → расстановки по порядку создания → «+»; числа окон в шапке нет (владелец: меньше текста), оно — в подсказке капсулы")
    func chipsInToolbarOrder() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let wordmark = try #require(await window.frame("toolbar.wordmark"))
        let work = try #require(await window.frame("toolbar.arrangement.arr-work"))
        let edit = try #require(await window.frame("toolbar.arrangement.arr-edit"))
        let new = try #require(await window.frame("toolbar.arrangement.new"))
        #expect(wordmark.maxX <= work.minX && work.maxX <= edit.minX && edit.maxX <= new.minX, "\(wordmark) · \(work) · \(edit) · \(new)")
        #expect(abs(work.midY - edit.midY) < 0.5 && abs(edit.midY - new.midY) < 0.5, "одной строкой")
        #expect(window.frames.frame("arrangement.summary") == nil, "подписи «9 окон на 4 столах» нет")
        #expect(try #require(rig.model.activeArrangement).summary == "9 окон на 4 столах", "число окон — в подсказке")
    }

    @Test("«Запомнить» при нескольких профилях — коротко «Запомнила в «Работа»»: куда легли окна; какой обновит, сказано и в подсказке кнопки")
    func rememberNamesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Запомнила в «Работа»", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("«+» в шапке: мониторы, затем окна новым профилем «Третий»; он становится выбранным")
    func newChipSavesArrangement() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("toolbar.arrangement.new"))
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Третий")) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.contains(.saveCurrentLayout), "раскладка экранов общая для расстановок — запоминается тоже")
        #expect(rig.model.activeArrangement?.name == "Третий")
        #expect(rig.model.banner?.text == "Создала профиль «Третий»", "\(rig.model.banner as Any)")
    }

    @Test("Без доступа к окнам новую расстановку не запомнить: «+» погашен, нажатие до службы не доходит")
    func newChipNeedsPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        #expect(!rig.model.canSaveNewArrangement)
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("toolbar.arrangement.new") != nil, "«+» есть, но погашен")
        _ = await window.click("toolbar.arrangement.new")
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
