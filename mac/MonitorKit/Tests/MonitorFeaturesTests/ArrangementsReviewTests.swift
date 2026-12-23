import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Профили и разрешение по независимой проверке окна (21.10.2026): какой набор мониторов «текущий», когда список разрешений и
// карточки профилей погашены, что снимается при смене набора, правила имени, тексты итогов. Нажатия — настоящими событиями мыши в невидимом
// окне (системный список — его средствами, см. `HiddenWindow.nativeControl`).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Расстановки и разрешение: что нашла проверка окна", .serialized, .timeLimit(.hangGuard))
struct ArrangementsReviewTests {
    /// Окна по наборам, где слой окон работает по набору без правой панели (у него своя расстановка).
    static func trioIsCurrent() -> [WindowProfileInfo] {
        var infos = MonitorFixtures.windowProfiles()
        infos[0].isCurrent = false
        infos[1].isCurrent = true
        infos[1].arrangements = [ArrangementInfo(
            id: "arr-trio", name: "Без правой", windows: MonitorFixtures.sampleWindows(5, prefix: "arr-trio"), desktops: 2, savedAt: nil, isActive: true)]
        return infos
    }

    /// Слой окон подтвердил этот набор: по нему же он отмечает текущий в списке (`WindowControlAdapter.profileInfo`).
    static func confirmed(_ setID: String) -> WindowLayerState {
        WindowLayerState(status: .idle, counts: .zero, hasProfile: true, canUndo: false, confirmedSetID: setID)
    }

    /// Набор без правой панели.
    static let trioSetID = "2be8d5a90c11"

    // MARK: Какой набор текущий

    @Test("Несколько подходящих наборов: профили — у того, по которому работает слой окон; «Подключён сейчас» — у одного; новый — туда же")
    func currentSetIsTheWindowLayers() async {
        let rig = ModelRig(windows: Self.confirmed(Self.trioSetID))
        rig.windows.infoList = Self.trioIsCurrent()
        await rig.start()
        #expect(rig.model.currentProfile?.id == Self.trioSetID)
        #expect(rig.model.profiles.filter(\.isCurrent).map(\.id) == [Self.trioSetID], "«Подключён сейчас» — ровно у одного набора")
        #expect(rig.model.arrangements.map(\.name) == ["Без правой"], "профили — набора, по которому работает слой окон")
        await rig.model.run(.createProfile(name: ""))
        #expect(rig.windows.calls.contains(.saveNewArrangement("Второй")), "имя считается по профилям этого набора")
        #expect(rig.model.arrangements.map(\.name) == ["Без правой", "Второй"], "новый — у того же набора: карточка появилась")
        rig.model.stop()
    }

    @Test("Слой окон подтвердил набор, у которого нет строки у слоя экранов (лишний монитор — раскладка и окна под разными ключами): капсулы — его")
    func confirmedSetWithoutDisplayRowShowsItsChips() async {
        let rig = ModelRig()
        var infos = MonitorFixtures.windowProfiles()
        for index in infos.indices { infos[index].isCurrent = false }
        infos.append(WindowProfileInfo(
            setID: "c0ffee", pinnedCount: 4,
            arrangements: [ArrangementInfo(id: "arr-tv", name: "С телевизором", windows: MonitorFixtures.sampleWindows(4, prefix: "arr-tv"), isActive: true)],
            isCurrent: true, slots: [MonitorFixtures.left, MonitorFixtures.middle]))
        rig.windows.infoList = infos
        rig.windows.emit(WindowLayerState(status: .idle, counts: .zero, hasProfile: true, canUndo: false, confirmedSetID: "c0ffee"))
        await rig.start()
        defer { rig.model.stop() }
        #expect(!rig.model.profiles.contains { $0.id == "c0ffee" }, "у слоя экранов такой строки нет")
        #expect(rig.model.arrangements.map(\.name) == ["С телевизором"])
        #expect(rig.model.hasCurrentSet)
    }

    @Test("Слой окон подтвердил набор, для которого окна не запомнены: чужих капсул нет, даже если подходящий набор с расстановками подключён")
    func confirmedSetWithoutWindowsShowsNoForeignChips() async {
        let rig = ModelRig()
        var infos = MonitorFixtures.windowProfiles()
        for index in infos.indices { infos[index].isCurrent = false }
        rig.windows.infoList = infos
        rig.windows.emit(WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false, confirmedSetID: "new-set"))
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.currentProfile?.id == "9f3ac01b27d4", "подходящий набор слоя экранов есть")
        #expect(rig.model.currentWindows == nil && rig.model.arrangements.isEmpty, "но слой окон работает по другому — его капсул нет")
        #expect(rig.model.hasCurrentSet)
        #expect(rig.model.carryOverSource?.setID == "9f3ac01b27d4", "профили подходящего набора — только предложением «Взять» / «Не нужно»")
    }

    @Test("Набор подтверждён, а список профилей ещё прежний (перечитывается следом): профили — сразу подтверждённого набора, без «Профилей пока нет» и без чужих на миг")
    func confirmedSetWinsOverTheStaleMark() async {
        let rig = ModelRig()
        var infos = MonitorFixtures.windowProfiles()
        for index in infos.indices { infos[index].isCurrent = false }
        infos.append(WindowProfileInfo(
            setID: "c0ffee", pinnedCount: 4,
            arrangements: [ArrangementInfo(id: "arr-tv", name: "С телевизором", windows: MonitorFixtures.sampleWindows(4, prefix: "arr-tv"), isActive: true)],
            isCurrent: true, slots: [MonitorFixtures.left, MonitorFixtures.middle]))
        rig.windows.infoList = infos
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.arrangements.map(\.name) == ["Работа", "Монтаж"], "подтверждён набор стола, хотя отметка в списке — у другого")
        for index in infos.indices { infos[index].isCurrent = false }
        rig.windows.infoList = infos
        await rig.model.reloadProfiles()
        #expect(rig.model.arrangements.map(\.name) == ["Работа", "Монтаж"], "и когда отметки нет ни у кого")
    }

    @Test("Набор не подтверждён: окна подходящего набора — только если у него все подключённые мониторы; меньший набор на большом капсул не одалживает")
    func unconfirmedSmallerSetLendsNoChips() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false))
        var infos = MonitorFixtures.windowProfiles()
        for index in infos.indices { infos[index].isCurrent = false }
        infos[2].arrangements = [ArrangementInfo(
            id: "arr-laptop", name: "Только ноутбук", windows: MonitorFixtures.sampleWindows(2, prefix: "arr-laptop"), isActive: true)]
        rig.windows.infoList = infos
        var summaries = MonitorFixtures.profiles()
        summaries[0].isCurrent = false
        summaries[1].isCurrent = false
        rig.displays.profileList = summaries
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.currentProfile?.id == "c4417e6d9a03", "подходит только «ноутбук»")
        #expect(rig.model.arrangements.isEmpty, "у него один монитор из четырёх подключённых — его капсулы не наши")

        infos[0].arrangements = MonitorFixtures.arrangements()
        rig.windows.infoList = infos
        summaries[0].isCurrent = true
        rig.displays.profileList = summaries
        await rig.model.reloadProfiles()
        #expect(rig.model.currentProfile?.id == "9f3ac01b27d4")
        #expect(rig.model.arrangements.map(\.name) == ["Работа", "Монтаж"], "все подключённые мониторы — его: капсулы его")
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

    @Test("Мониторы набора в «Запомненных мониторах» — слева направо по запомненному месту, ноутбук последним")
    func setScreensOrder() throws {
        let screens = try #require(MonitorFixtures.profiles().first).screens
        #expect(screens.first?.name == "Экран ноутбука", "слой экранов отдаёт ноутбук первым")
        #expect(RememberedMonitors.title(screens) == "TriFold-L, TriFold-M, TriFold-R и экран ноутбука")
        let trio = MonitorFixtures.profiles()[1].screens
        #expect(RememberedMonitors.title(trio) == "TriFold-L, TriFold-M и экран ноутбука")
    }

    // MARK: Когда погашено

    @Test("Список разрешений погашен, когда слой экранов всё равно откажет; почему — подсказкой при наведении, видимой строки под списком нет")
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

        // В окне: мониторы не запомнены или стоят не так — системный список погашен, выбор до службы не доходит, а строки причины под
        // списком нет ни у одной карточки («Сначала «Запомнить»» на каждой карточке было повтором — что нажать, говорит состояние).
        for state in [
            DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true),
            DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true),
        ] {
            let rig = ModelRig(display: state)
            await rig.start()
            let window = stage(rig)
            await window.settle(500)
            #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left]?.isEmpty == false })
            await window.settle(300)
            let popup = try #require(await window.nativeControl(NSPopUpButton.self, in: "resolution.левая"))
            #expect(!popup.isEnabled, "\(state.status): список погашен")
            for slot in LiveLayoutTests.slots {
                #expect(await window.frame("resolution.\(slot)", steps: 20) != nil, "\(state.status): у «\(slot)» список есть")
                #expect(window.frames.frame("resolution.reason.\(slot)") == nil, "\(state.status): под списком «\(slot)» строки причины нет")
            }
            await rig.model.run(.setMode(MonitorFixtures.left, "L-2560"))
            #expect(!rig.displays.calls.contains { if case .setMode = $0 { true } else { false } })
            window.close()
            rig.model.stop()
        }
    }

    @Test("Карточку профиля не нажать без доступа к окнам, пока слой окон сам возвращает окна и пока мониторы меняются: погашены и выбранная, и другая, нажатие ничего не делает")
    func applyGating() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        #expect(!rig.model.canApplyArrangement)
        #expect(rig.model.applyArrangementHint == "Сначала выдайте доступ к окнам", "\(rig.model.applyArrangementHint as Any)")
        let look = ProfileLook.make(
            item: rig.model.arrangements[1], canApply: rig.model.canApplyArrangement, hint: rig.model.applyArrangementHint, applying: nil, activity: nil)
        #expect(!look.enabled && look.dimmed && look.help == rig.model.applyArrangementHint, "погашена надолго — бледная, почему — при наведении")
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("profile.arr-edit") != nil, "карточка есть")
        _ = await window.click("profile.arr-edit")
        _ = await window.click("profile.arr-work")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains(.selectArrangement("arr-edit")))
        #expect(!rig.windows.calls.contains(.restoreNow(dryRun: false)), "и выбранная не «возвращает»")

        let busy = ModelRig(windows: WindowLayerState(
            status: .restoring(done: 1, total: 9), counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false))
        await busy.start()
        #expect(!busy.model.canApplyArrangement, "слой окон сам возвращает окна — нажатие подождёт")
        await busy.model.run(.applyArrangement("arr-edit"))
        #expect(!busy.windows.calls.contains(.selectArrangement("arr-edit")))
        busy.model.stop()

        let moving = ModelRig(display: DisplayLayerState(status: .settling(since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: true))
        await moving.start()
        #expect(!moving.model.canApplyArrangement && moving.model.applyArrangementHint == "Мониторы ещё подключаются")
        moving.model.stop()

        // Мониторы не встали прошлый раз: капсула поставит их снова — если их положение запомнено.
        let failed = ModelRig(display: DisplayLayerState(status: .degraded(reason: "macOS вернула своё"), hasProfile: true, setIsComplete: true))
        await failed.start()
        #expect(failed.model.canApplyArrangement)
        failed.model.stop()
        let forgotten = ModelRig(display: DisplayLayerState(status: .degraded(reason: "macOS вернула своё"), hasProfile: false, setIsComplete: true))
        await forgotten.start()
        #expect(!forgotten.model.canApplyArrangement)
        forgotten.model.stop()
    }

    // MARK: Вопросы и имя

    @Test("Вопрос удаления и поле имени снимаются, когда их расстановки больше нет или сменился набор мониторов")
    func staleQuestionsDropped() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestArrangementDeletion("arr-edit")
        #expect(rig.model.pendingArrangementDeletion == "arr-edit")
        rig.windows.infoList = Self.trioIsCurrent()
        rig.windows.emit(Self.confirmed(Self.trioSetID))
        #expect(await eventually { rig.model.pendingArrangementDeletion == nil }, "набор сменился — вопрос снят")

        rig.windows.infoList = MonitorFixtures.windowProfiles()
        rig.windows.emit(Self.confirmed(MonitorFixtures.oldSetID))
        #expect(await eventually { rig.model.arrangements.contains { $0.id == "arr-edit" } })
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

    @Test("Имя длиннее 40 знаков или как у другого профиля: поле остаётся с набранным и объяснением; ничего не уходит в службу")
    func renameRules() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.beginRename("arr-edit")
        rig.model.arrangementDraft = String(repeating: "я", count: 41)
        rig.model.commitRename()
        #expect(rig.model.renamingArrangement == "arr-edit" && rig.model.arrangementDraft.count == 41, "набранное не пропало")
        #expect(rig.model.banner?.text == "Имя — не длиннее 40 знаков", "\(rig.model.banner as Any)")
        rig.model.arrangementDraft = "работа"
        rig.model.commitRename()
        #expect(rig.model.renamingArrangement == "arr-edit", "имя как у «Работа» — поле остаётся")
        #expect(rig.model.banner?.text == "«работа» уже есть — нужно другое имя", "\(rig.model.banner as Any)")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .renameArrangement = $0 { true } else { false } })
        rig.model.stop()
    }

    // MARK: Итоги

    @Test("Удалили выбранный профиль: итог говорит, какой выбран теперь; «Что изменится» и список «Не вернула» снимаются")
    func deleteSelectedNamesNewOne() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.preview = ChangePreview(layout: nil, windows: nil, createdAt: MonitorFixtures.referenceNow)
        rig.model.lastMissing = [MissingWindow(id: "w", bundleID: MonitorFixtures.Apps.telegram, kind: .appNotRunning)]
        rig.model.requestArrangementDeletion("arr-work")
        await rig.time.advance(1)
        await rig.model.confirmArrangementDeletion()
        #expect(rig.windows.calls.contains(.deleteArrangement("arr-work")))
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.model.banner?.text == "Удалила профиль «Работа» · теперь «Монтаж»", "\(rig.model.banner as Any)")
        #expect(rig.model.preview == nil)
        #expect(rig.model.lastMissing.isEmpty, "итог «Вернуть» был про удалённый профиль")
        rig.model.stop()
    }

    @Test("Один профиль: «Запомнить» называет его («Запомнила в «Работа»» — куда легли окна), «Вернуть» — коротко, без имени")
    func singleArrangementUnnamed() async {
        let rig = ModelRig()
        var infos = MonitorFixtures.windowProfiles()
        infos[0].arrangements = [infos[0].arrangements[0]]
        rig.windows.infoList = infos
        await rig.start()
        #expect(rig.model.activeArrangementNameIfMany == nil)
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Запомнила в «Работа»", "\(rig.model.banner as Any)")
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        await rig.model.run(.restore)
        #expect(rig.model.banner?.text == "Вернула на места", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("После возврата состояние — «Всё на месте» и когда вернула, без имени расстановки: оно рядом на капсуле, а «Расстановка «Расстановка 2» возвращена» владелец не понял")
    func statusDoesNotRepeatArrangement() async {
        let now = MonitorFixtures.referenceNow
        let applied = StatusPresenter.present(.applied(at: nil), now: now)
        #expect(applied.title == "Всё на месте" && applied.subtitle == "Вернула только что", "\(applied)")
        #expect(StatusPresenter.present(.restoring(done: 1, total: 3), now: now).title == "Возвращаю окна")

        let rig = ModelRig(display: DisplayLayerState(status: .applied(at: now), hasProfile: true, setIsComplete: true))
        await rig.start()
        #expect(rig.model.presentation.title == "Всё на месте", "\(rig.model.presentation.title)")
        #expect(!(rig.model.presentation.subtitle ?? "").contains("Расстановка"), "\(rig.model.presentation)")
        rig.model.stop()
    }

    @Test("Тексты карточки: другой профиль — «Включила профиль «Монтаж»», окна вернулись не все — сколько; окна не тронуты — почему; выбор не записался — словами, без «включила»; выбранный — как у «Вернуть»")
    func applyTexts() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 6, moved: 6)
        await rig.model.run(.applyArrangement("arr-edit"))
        #expect(rig.model.banner?.text == "Включила профиль «Монтаж»", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)

        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 6, moved: 4, reasons: [PartialReason(.appNotRunning, 2)])
        await rig.model.run(.applyArrangement("arr-work"))
        #expect(rig.model.banner?.text == "Включила профиль «Работа»: вернула 4 окна из 6", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)

        rig.windows.arrangementResult = .failed("не удалось записать файл окон — ничего не изменилось")
        let restores = rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
        await rig.model.run(.applyArrangement("arr-edit"))
        #expect(rig.model.banner?.text == "Не вышло с профилем: не удалось записать файл окон — ничего не изменилось", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .bad)
        #expect(rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count == restores, "выбор не записался — окна не трогаем")
        rig.model.stop()

        let skipped = ActionMessages.switched(
            layout: .nothingToDo, windows: nil, windowsSkipped: "Сначала выдайте доступ к окнам", name: "Монтаж", autoRestore: false)
        #expect(skipped.text == "Включила профиль «Монтаж», но окна не сдвинула: сначала выдайте доступ к окнам" && skipped.tone == .attention)
        let notPlaced = ActionMessages.switched(
            layout: .refused("мониторы ещё меняются — повторите"), windows: nil, windowsSkipped: nil, name: "Монтаж", autoRestore: false)
        #expect(notPlaced.text == "Включила профиль «Монтаж», но мониторы не встали: мониторы ещё меняются — повторите" && notPlaced.tone == .attention)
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
        #expect(rig.model.banner?.text == "TriFold-L: 2560×1600 · соседние мониторы переставлены вплотную", "\(rig.model.banner as Any)")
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
