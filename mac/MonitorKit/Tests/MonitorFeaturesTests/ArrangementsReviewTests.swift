import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки и разрешение по независимой проверке окна (21.10.2026): какой набор мониторов «текущий», когда список разрешений и
// капсулы погашены, что снимается при смене набора, правила имени, тексты итогов. Нажатия — настоящими событиями мыши в невидимом
// окне (системный список — его средствами, см. `HiddenWindow.nativeControl`).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Расстановки и разрешение: что нашла проверка окна", .serialized, .timeLimit(.minutes(1)))
struct ArrangementsReviewTests {
    /// Окна по наборам, где слой окон работает по набору без правой панели (у него своя расстановка).
    static func trioIsCurrent() -> [WindowProfileInfo] {
        var infos = MonitorFixtures.windowProfiles()
        infos[0].isCurrent = false
        infos[1].isCurrent = true
        infos[1].arrangements = [ArrangementInfo(id: "arr-trio", name: "Без правой", windows: 5, desktops: 2, savedAt: nil, isActive: true)]
        return infos
    }

    // MARK: Какой набор текущий

    @Test("Несколько подходящих наборов: расстановки — у того, по которому работает слой окон; «Подключён сейчас» — у одного; новая — туда же")
    func currentSetIsTheWindowLayers() async {
        let rig = ModelRig()
        rig.windows.infoList = Self.trioIsCurrent()
        await rig.start()
        #expect(rig.model.currentProfile?.id == "2be8d5a90c11")
        #expect(rig.model.profiles.filter(\.isCurrent).map(\.id) == ["2be8d5a90c11"], "«Подключён сейчас» — ровно у одного набора")
        #expect(rig.model.arrangements.map(\.name) == ["Без правой"], "капсулы — расстановки набора, по которому работает слой окон")
        await rig.model.run(.saveNewArrangement)
        #expect(rig.windows.calls.contains(.saveNewArrangement("Расстановка 2")), "имя считается по расстановкам этого набора")
        #expect(rig.model.arrangements.map(\.name) == ["Без правой", "Расстановка 2"], "новая — у того же набора: капсула появилась")
        rig.model.stop()
    }

    @Test("Набор ещё не подтверждён (слой окон свой не отметил): подключён сейчас — подходящий с наибольшим числом экранов")
    func fallbackToLargestFittingSet() {
        var infos = MonitorFixtures.windowProfiles()
        for index in infos.indices { infos[index].isCurrent = false }
        let rows = ProfileRow.merge(display: Array(MonitorFixtures.profiles().reversed()), windows: infos)
        #expect(rows.filter(\.isCurrent).map(\.id) == ["9f3ac01b27d4"])
        #expect(rows.first?.id == "9f3ac01b27d4", "текущий — первым")
        let none = ProfileRow.merge(display: MonitorFixtures.profiles().map { var row = $0; row.isCurrent = false; return row }, windows: infos)
        #expect(none.allSatisfy { !$0.isCurrent }, "ни один не подходит — текущего нет")
    }

    @Test("Мониторы набора в «Расстановках» — слева направо, ноутбук последним: по холсту, а без него — по месту из имени")
    func setScreensOrder() throws {
        let screens = try #require(MonitorFixtures.profiles().first).screens
        #expect(screens.first?.name == "Экран ноутбука", "слой экранов отдаёт ноутбук первым")
        let expected = ["TriFold-L", "TriFold-M", "TriFold-R", "Экран ноутбука"]
        #expect(ProfilesPane.ordered(screens, on: MonitorFixtures.monitors()).map(\.name) == expected, "по холсту")
        #expect(ProfilesPane.ordered(screens, on: []).map(\.name) == expected, "без холста — по месту из имени")
        var swapped = MonitorFixtures.monitors()
        swapped[0].bounds.origin.x = 8
        swapped[1].bounds.origin.x = -2040
        #expect(ProfilesPane.ordered(screens, on: swapped).map(\.name) == ["TriFold-M", "TriFold-L", "TriFold-R", "Экран ноутбука"],
                "средняя стоит левее левой — так и показано")
        let trio = MonitorFixtures.profiles()[1].screens
        #expect(ProfilesPane.ordered(trio, on: MonitorFixtures.monitors()).map(\.name) == ["TriFold-L", "TriFold-M", "Экран ноутбука"])
    }

    // MARK: Когда погашено

    @Test("Список разрешений погашен, когда слой экранов всё равно откажет; подсказка говорит, что сделать")
    func resolutionGating() async throws {
        func reason(_ state: DisplayLayerState) async -> String? {
            let rig = ModelRig(display: state)
            await rig.start()
            defer { rig.model.stop() }
            return rig.model.modeUnavailableReason
        }
        #expect(await reason(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true)) == nil)
        #expect(await reason(DisplayLayerState(status: .applied(at: nil), hasProfile: true, setIsComplete: true)) == nil)
        #expect(await reason(DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))?.contains("«Вернуть»") == true)
        #expect(await reason(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))?.contains("«Запомнить»") == true)
        #expect(await reason(DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false)) != nil)
        #expect(await reason(DisplayLayerState(status: .settling(since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: true)) != nil)

        // Коротко — видимой строкой под погашенным списком.
        func short(_ state: DisplayLayerState) async -> String? {
            let rig = ModelRig(display: state)
            await rig.start()
            defer { rig.model.stop() }
            return rig.model.modeUnavailableShortReason
        }
        let now = MonitorFixtures.referenceNow
        #expect(await short(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true)) == nil)
        #expect(await short(DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true)) == "Сначала «Вернуть»")
        #expect(await short(DisplayLayerState(status: .degraded(reason: "macOS вернула своё"), hasProfile: true, setIsComplete: true)) == "Сначала «Вернуть»")
        #expect(await short(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)) == "Сначала «Запомнить»")
        // Ждём монитор или мониторы меняются — это уже в заголовке: строка под каждым списком повторяла бы его на трёх карточках.
        #expect(await short(DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false)) == nil)
        #expect(await short(DisplayLayerState(status: .assembling(have: 3, want: 4, since: now), hasProfile: true, setIsComplete: false)) == nil)
        #expect(await short(DisplayLayerState(status: .settling(since: now), hasProfile: true, setIsComplete: true)) == nil)

        // В окне: экраны стоят не так — системный список погашен, выбор до службы не доходит.
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left]?.isEmpty == false })
        await window.settle(300)
        let popup = try #require(await window.nativeControl(NSPopUpButton.self, in: "resolution.левая"))
        #expect(!popup.isEnabled, "экраны стоят не так — список погашен")
        let reasonLine = try #require(await window.frame("resolution.reason.левая"), "под погашенным списком — короткая причина")
        let list = try #require(await window.frame("resolution.левая"))
        #expect(reasonLine.minY >= list.maxY - 1, "причина — под списком: \(reasonLine) против \(list)")
        await rig.model.run(.setMode(MonitorFixtures.left, "L-2560"))
        #expect(!rig.displays.calls.contains { if case .setMode = $0 { true } else { false } })
    }

    @Test("Другую расстановку не включить без доступа к окнам и пока слой окон сам их возвращает: капсула погашена, нажатие ничего не делает")
    func switchGating() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        #expect(!rig.model.canSwitchArrangement)
        #expect(rig.model.switchArrangementHint?.contains("«Права»") == true, "\(rig.model.switchArrangementHint as Any)")
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("arrangement.arr-edit") != nil, "капсула есть")
        _ = await window.click("arrangement.arr-edit")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains(.selectArrangement("arr-edit")))

        let busy = ModelRig(windows: WindowLayerState(
            status: .restoring(done: 1, total: 9), counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false))
        await busy.start()
        #expect(!busy.model.canSwitchArrangement, "слой окон сам возвращает окна — выбор подождёт")
        await busy.model.run(.switchArrangement("arr-edit"))
        #expect(!busy.windows.calls.contains(.selectArrangement("arr-edit")))
        busy.model.stop()
    }

    // MARK: Вопросы и имя

    @Test("Вопрос удаления и поле имени снимаются, когда их расстановки больше нет или сменился набор мониторов")
    func staleQuestionsDropped() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestArrangementDeletion("arr-edit")
        #expect(rig.model.pendingArrangementDeletion == "arr-edit")
        rig.windows.infoList = Self.trioIsCurrent()
        await rig.model.reloadProfiles()
        #expect(rig.model.pendingArrangementDeletion == nil, "набор сменился — вопрос снят")

        rig.windows.infoList = MonitorFixtures.windowProfiles()
        await rig.model.reloadProfiles()
        rig.model.beginRename("arr-edit")
        #expect(rig.model.renamingArrangement == "arr-edit")
        var gone = MonitorFixtures.windowProfiles()
        gone[0].arrangements.removeAll { $0.id == "arr-edit" }
        rig.windows.infoList = gone
        await rig.model.reloadProfiles()
        #expect(rig.model.renamingArrangement == nil, "расстановки больше нет — поле имени закрыто")
        rig.model.stop()
    }

    @Test("Имя длиннее 40 знаков или как у другой расстановки: поле остаётся с набранным и объяснением; Esc закрывает поле, а не панель")
    func renameRulesAndEscape() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.beginRename("arr-edit")
        rig.model.arrangementDraft = String(repeating: "я", count: 41)
        rig.model.commitRename()
        #expect(rig.model.renamingArrangement == "arr-edit" && rig.model.arrangementDraft.count == 41, "набранное не пропало")
        #expect(rig.model.banner?.text == "Имя длиннее 40 знаков — сократите его", "\(rig.model.banner as Any)")
        rig.model.arrangementDraft = "работа"
        rig.model.commitRename()
        #expect(rig.model.renamingArrangement == "arr-edit", "имя как у «Работа» — поле остаётся")
        #expect(rig.model.banner?.text == "Расстановка «работа» уже есть — выберите другое имя", "\(rig.model.banner as Any)")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .renameArrangement = $0 { true } else { false } })
        rig.model.cancelRename()

        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        rig.model.beginRename("arr-work")
        await window.settle(300)
        #expect(rig.model.hasInlineQuestion)
        #expect(window.pressEscape(), "Esc нашёл «Отмену» поля имени")
        #expect(await eventually { rig.model.renamingArrangement == nil }, "Esc закрыл поле имени")
        #expect(rig.model.selectedPane == .profiles, "а панель осталась открытой")
        await window.settle(200)
        #expect(window.pressEscape())
        #expect(await eventually { rig.model.selectedPane == .now }, "второй Esc закрывает панель")
    }

    @Test("Двойной щелчок по «Переименовать» не закрывает поле: «Сохранить» на её месте первые мгновения не нажимается")
    func renameDoubleClick() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let rename = try #require(await window.frame("arrangement.rename.arr-edit"))
        let spot = CGPoint(x: rename.midX, y: rename.midY)
        window.click(at: spot)
        #expect(await eventually { rig.model.renamingArrangement == "arr-edit" })
        await window.settle(300)
        let save = try #require(await window.frame("arrangement.saveName"))
        #expect(save.contains(spot), "в точке первого щелчка теперь «Сохранить»: \(save) против \(rename)")
        window.click(at: spot)  // второй щелчок того же двойного
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.model.renamingArrangement == "arr-edit", "поле осталось — можно набирать")
    }

    @Test("Удаление расстановки: «Отмена» встаёт на место корзины и покрывает её, «Удалить» левее — двойной щелчок не удаляет")
    func deleteDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let trash = try #require(await window.frame("arrangement.delete.arr-edit"))
        let spot = CGPoint(x: trash.midX, y: trash.midY)
        window.click(at: spot)
        #expect(await eventually { rig.model.pendingArrangementDeletion == "arr-edit" })
        await window.settle(300)
        let cancel = try #require(await window.frame("arrangement.cancelDelete"))
        let confirm = try #require(await window.frame("arrangement.confirmDelete"))
        #expect(cancel.minX <= trash.minX + 1 && cancel.maxX >= trash.maxX - 1, "«Отмена» покрывает корзину по ширине: \(cancel) против \(trash)")
        #expect(abs(cancel.midY - trash.midY) < 2, "и по высоте")
        #expect(cancel.contains(spot) && !confirm.contains(spot), "в точке первого щелчка теперь «Отмена»")
        #expect(confirm.maxX <= cancel.minX, "«Удалить» левее «Отмены»")
        let question = try #require(await window.frame("arrangement.question"), "вопрос встал вместо строки подробностей")
        #expect(question.maxY <= cancel.minY, "вопрос — над кнопками, а не втиснут в их строку: \(question) против \(cancel)")
        #expect(question.height >= 14, "вопрос обычного размера, не сжат: \(question.height)")
        window.click(at: spot)
        #expect(await eventually { rig.model.pendingArrangementDeletion == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .deleteArrangement = $0 { true } else { false } })
    }

    @Test("Панель «Расстановки»: «Запомнить как новую», «Отмена» вопроса удаления и «Отмена» поля имени — настоящими нажатиями")
    func paneButtons() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await window.click("arrangement.delete.arr-edit"))
        #expect(rig.model.pendingArrangementDeletion == "arr-edit")
        await window.settle(200)
        #expect(await window.click("arrangement.cancelDelete"))
        #expect(rig.model.pendingArrangementDeletion == nil)
        #expect(await window.click("arrangement.rename.arr-edit"))
        #expect(rig.model.renamingArrangement == "arr-edit")
        await window.settle(200)
        #expect(await window.click("arrangement.cancelName"))
        #expect(rig.model.renamingArrangement == nil)
        await window.settle(200)
        #expect(await window.click("arrangements.new"))
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Расстановка 3")) })
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .deleteArrangement = $0 { true } else { false } })
        #expect(!rig.windows.calls.contains { if case .renameArrangement = $0 { true } else { false } })
    }

    // MARK: Итоги

    @Test("Удалили выбранную: итог говорит, какая выбрана теперь; «Что изменится» снимается")
    func deleteSelectedNamesNewOne() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.preview = ChangePreview(layout: nil, windows: nil, createdAt: MonitorFixtures.referenceNow)
        rig.model.requestArrangementDeletion("arr-work")
        await rig.time.advance(1)
        await rig.model.confirmArrangementDeletion()
        #expect(rig.windows.calls.contains(.deleteArrangement("arr-work")))
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.model.banner?.text == "Расстановка «Работа» удалена · выбрана «Монтаж»", "\(rig.model.banner as Any)")
        #expect(rig.model.preview == nil)
        rig.model.stop()
    }

    @Test("Одна расстановка: «Запомнить» и «Вернуть» говорят без имени — выбирать не из чего")
    func singleArrangementUnnamed() async {
        let rig = ModelRig()
        var infos = MonitorFixtures.windowProfiles()
        infos[0].arrangements = [infos[0].arrangements[0]]
        rig.windows.infoList = infos
        await rig.start()
        #expect(rig.model.activeArrangementNameIfMany == nil)
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Расстановка запомнена · 4 монитора · 9 окон", "\(rig.model.banner as Any)")
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        await rig.model.run(.restore)
        #expect(rig.model.banner?.text == "Расстановка возвращена · 3 окна", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("После возврата состояние называет выбранную расстановку, когда их несколько; одна — без имени")
    func statusNamesArrangement() async {
        let now = MonitorFixtures.referenceNow
        #expect(StatusPresenter.present(.applied(at: nil), now: now, arrangement: "Работа").title == "Расстановка «Работа» возвращена")
        #expect(StatusPresenter.present(.applied(at: nil), now: now).title == "Расстановка возвращена")
        #expect(StatusPresenter.present(.restoring(done: 1, total: 3), now: now, arrangement: "Работа").title == "Возвращаю расстановку «Работа»")

        let rig = ModelRig(display: DisplayLayerState(status: .applied(at: now), hasProfile: true, setIsComplete: true))
        await rig.start()
        #expect(rig.model.presentation.title == "Расстановка «Работа» возвращена", "\(rig.model.presentation.title)")
        rig.model.stop()
    }

    @Test("Включили другую: экраны не двигаются, итог называет включённую; отказ слоя окон — словами, без «включена»")
    func switchTexts() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 6, moved: 6)
        await rig.model.run(.switchArrangement("arr-edit"))
        #expect(!rig.displays.calls.contains(.applyNow), "экраны стоят не так, но включение расстановки их не трогает")
        #expect(rig.model.banner?.text == "Расстановка «Монтаж» включена · окна возвращены · 6 окон", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)

        rig.windows.arrangementResult = .failed("не удалось записать файл окон — ничего не изменилось")
        await rig.model.run(.switchArrangement("arr-work"))
        #expect(rig.model.banner?.text == "Не получилось с расстановкой: не удалось записать файл окон — ничего не изменилось", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .bad)
        rig.model.stop()
    }

    @Test("Смена разрешения: добавка службы к итогу не теряется («соседние мониторы переставлены вплотную»), «Что изменится» снимается")
    func modeSetKeepsServiceText() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left] != nil })
        rig.displays.setModeResult = .done(count: 2, message: "соседние мониторы переставлены вплотную")
        rig.model.preview = ChangePreview(layout: nil, windows: nil, createdAt: MonitorFixtures.referenceNow)
        await rig.model.run(.setMode(MonitorFixtures.left, "L-2560"))
        #expect(rig.model.banner?.text == "TriFold-L: 2560×1600 · запомнено · соседние мониторы переставлены вплотную", "\(rig.model.banner as Any)")
        #expect(rig.model.preview == nil)
        rig.model.stop()
    }

    @Test("Разрешения перечитываются, пока окно открыто, когда экран сменил размер (разрешение сменили в «Системных настройках»)")
    func modeOptionsFollowScreens() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.right]?.first(where: \.isCurrent)?.id == "R-2560" })
        var options = rig.displays.modeOptionsBySlot
        var right = try #require(options[MonitorFixtures.right])
        for index in right.indices { right[index].isCurrent = right[index].id == "R-1920" }
        options[MonitorFixtures.right] = right
        rig.displays.modeOptionsBySlot = options
        var monitors = rig.displays.monitors
        let index = try #require(monitors.monitors.firstIndex { $0.slot == MonitorFixtures.right })
        monitors.monitors[index].bounds.size = CGSize(width: 1920, height: 1200)
        rig.displays.monitors = monitors
        await rig.model.reloadCanvas()
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.right]?.first(where: \.isCurrent)?.id == "R-1920" }, "экран сменил размер — список перечитан")
        rig.model.stop()
    }
}
