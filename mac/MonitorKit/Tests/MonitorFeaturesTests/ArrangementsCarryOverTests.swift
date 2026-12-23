import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Новые мониторы вместо прежних (владелец 07.11.2026, «один раз» — 09.11.2026): у прежнего тройного «Первая» и «Вторая», у нового своих
// нет. Модель предлагает их ОДИН раз — «Взять» (запомнить мониторы → подтверждение набора → перенос) или «Не нужно»; решение (и свой
// профиль на новых мониторах) хранится в настройках, переживает перезапуск, и удалённые профили сами не возвращаются. Пунктирных капсул
// прежних мониторов больше нет, «Запомнить» при предложении — обычное «Запомнить» (первый профиль). И второй вход монитора: «Спрятать»,
// «Это другой монитор», «Показать».
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Профили прежних мониторов и второй вход: модель окна", .serialized, .timeLimit(.hangGuard))
struct ArrangementsCarryOverTests {
    private typealias F = MonitorFixtures

    /// Новые мониторы: положение не запомнено, слой окон набор не подтвердил, у прежнего набора — «Первая» и «Вторая».
    private func replacedRig(permission: PermissionState = .granted, handled: [String] = []) -> ModelRig {
        let rig = ModelRig(
            permission: permission, display: F.replacedSetDisplay, windows: F.replacedSetWindowState,
            settings: AppSettingsValues(autoRestore: true, carryOverHandled: handled))
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        return rig
    }

    /// Мониторы уже запомнены, слой окон подтвердил новый набор, а профилей у него нет (перенос ещё не сделан или не удался).
    private func knownRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(
            permission: permission, display: DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true), windows: confirmed())
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        return rig
    }

    private func confirmed() -> WindowLayerState {
        WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false, confirmedSetID: F.newSetID)
    }

    /// Так отвечают настоящие слои после того, как мониторы запомнены: положение есть, слой окон подтвердил новый набор.
    private func confirmNewSet(_ rig: ModelRig) {
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        rig.windows.emit(confirmed())
    }

    /// Запуск модели, когда мониторов на холсте не четыре (`ModelRig.start` ждёт ровно четыре).
    private func start(_ rig: ModelRig, monitors count: Int) async {
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == count && !rig.model.profiles.isEmpty }
    }

    /// Двигает часы модели шагами ожидания подтверждения (200 мс), пока условие не выполнится.
    private func advanceUntil(_ rig: ModelRig, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<60 {
            if condition() { return true }
            await rig.time.advance(milliseconds: 200)
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func adoptCalls(_ rig: ModelRig) -> [FakeWindowControl.Call] {
        rig.windows.calls.filter { if case .adoptArrangements = $0 { true } else { false } }
    }

    private func restoreCalls(_ rig: ModelRig) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
    }

    // MARK: Предложение

    @Test("Новые мониторы: предложены «Первая» и «Вторая» прежних — один раз, вопросом наверху («Взять» / «Не нужно»); пунктирных карточек и капсул нет")
    func offersTheCarryOver() async throws {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.arrangements.isEmpty, "у новых мониторов своих профилей нет — чужих не показываем")
        let source = try #require(rig.model.carryOverSource)
        #expect(source.setID == F.oldSetID && source.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(rig.model.canCarryOver)
        #expect(rig.model.carryOverPrompt?.title == "Взять прежние профили?", "прежние профили — вопросом, а не пунктиром (он возвращал удалённое)")
        #expect(rig.model.newProfileHint == nil && !rig.model.newProfileIsNextStep, "синий призыв один — «Взять»: «+» спокойный")
        #expect(rig.model.carryOverPrompt?.subtitle.hasPrefix("«Первая» и «Вторая» остались от прежних мониторов") == true)
        #expect(rig.model.hasCurrentSet)
        #expect(rig.model.profileStatus == ProfileStatusLine.noProfiles)
    }

    @Test("Не предлагаем: пока мониторы меняются, пока не решено про второй вход (подсказка — решить), у набора уже свои профили, у прежних нет общих двух панелей, про этот набор уже решено")
    func noOfferWhenNotApplicable() async {
        let busy = replacedRig()
        await busy.start()
        busy.displays.emit(DisplayLayerState(status: .settling(since: F.referenceNow), hasProfile: false, setIsComplete: true))
        #expect(await eventually { busy.model.displayState.status.isBusy })
        #expect(busy.model.carryOverSource == nil)
        busy.model.stop()

        let duplicate = replacedRig()
        duplicate.displays.monitors = F.duplicateSet
        await start(duplicate, monitors: 5)
        #expect(duplicate.model.carryOverSource == nil)
        #expect(!duplicate.model.availability.carryOver)
        #expect(duplicate.model.carryOverHint == "Сначала решите про второй вход TriFold-M")
        #expect(duplicate.model.arrangements.isEmpty && duplicate.model.carryOverPrompt == nil, "до решения — ни своих профилей, ни прежних")
        duplicate.model.stop()

        let own = knownRig()
        var infos = F.replacedSetWindowProfiles()
        infos.append(WindowProfileInfo(
            setID: F.newSetID, pinnedCount: 3,
            arrangements: [ArrangementInfo(id: "own", name: "Первый", windows: F.sampleWindows(3, prefix: "own"), isActive: true)],
            isCurrent: true, slots: [F.left, F.middle]))
        own.windows.infoList = infos
        await own.start()
        #expect(own.model.arrangements.map(\.id) == ["own"])
        #expect(own.model.carryOverSource == nil)
        #expect(own.model.carryOverPrompt == nil, "свой профиль есть — предложения нет")
        own.model.stop()

        let laptopOnly = replacedRig()
        var monitors = F.replacedSet
        monitors.monitors.removeAll { [F.middle, F.right].contains($0.slot) }
        laptopOnly.displays.monitors = monitors
        await start(laptopOnly, monitors: 2)
        #expect(laptopOnly.model.carryOverSource == nil, "общая только левая — не «те же мониторы»")
        laptopOnly.model.stop()

        let decided = replacedRig(handled: [F.oldSetID])
        await decided.start()
        #expect(decided.model.carryOverSource == nil, "про прежний набор уже решено — не спрашиваем снова")
        #expect(decided.model.presentation.title == "Мониторы ещё не запомнены")
        decided.model.stop()
    }

    // MARK: «Взять»

    @Test("«Взять»: сначала мониторы (не запомнены), затем ждёт, пока набор подтвердится, и только тогда переносит; окна не двигает; решено навсегда; итог — «Перенесла профили «Первая» и «Вторая»»")
    func savesThenWaitsThenAdopts() async throws {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.carryOverArrangements(from: F.oldSetID))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        #expect(await eventually { rig.time.clock.sleeperCount >= 1 }, "ждёт подтверждения набора")
        await rig.time.advance(milliseconds: 400)
        try await Task.sleep(for: .milliseconds(20))
        #expect(adoptCalls(rig).isEmpty, "набор не подтверждён — не переносит")
        #expect(rig.model.activity == .carryingOver)
        #expect(rig.model.callToActionTitle(StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: F.oldSetID))) == "Переношу…")
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { !adoptCalls(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(rig.model.banner?.text == "Перенесла профили «Первая» и «Вторая»", "\(rig.model.banner as Any)")
        #expect(rig.model.arrangements.map(\.name) == ["Первая", "Вторая"] && rig.model.activeArrangement?.name == "Первая")
        #expect(restoreCalls(rig) == 0, "окна не двигаются: встанут по нажатию на карточку или «Вернуть»")
        #expect(rig.model.carryOverSource == nil, "перенесли — предлагать нечего")
        #expect(rig.store.load().carryOverHandled == [F.oldSetID], "решение записано в настройки")
        #expect(rig.model.activity == nil && rig.model.applyingArrangement == nil)
    }

    @Test("Мониторы уже запомнены — «Взять» их не переписывает, сразу переносит")
    func skipsSavingKnownMonitors() async {
        let rig = knownRig()
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.carryOverSource?.setID == F.oldSetID, "набор подтверждён, профилей нет — перенос ещё предлагается")
        await rig.model.run(.carryOverArrangements(from: F.oldSetID))
        #expect(!rig.displays.calls.contains(.saveCurrentLayout))
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
    }

    @Test("Мониторы не запомнились или перенос не удался — итог говорит почему, а предложение остаётся (не решено: повторить можно)")
    func failuresKeepTheOffer() async {
        let rig = replacedRig()
        rig.displays.saveResult = .refused("мониторы ещё меняются — подождите несколько секунд и повторите")
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.carryOverArrangements(from: F.oldSetID))
        #expect(adoptCalls(rig).isEmpty)
        #expect(rig.model.banner?.text == "Не перенесла — мониторы ещё меняются — подождите несколько секунд и повторите", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        #expect(rig.store.load().carryOverHandled.isEmpty && rig.model.carryOverSource?.setID == F.oldSetID)

        let failing = knownRig()
        failing.windows.adoptResult = .failed("мониторы изменились — повторите")
        await failing.start()
        defer { failing.model.stop() }
        await failing.model.run(.carryOverArrangements(from: F.oldSetID))
        #expect(failing.model.banner?.text == "Не перенесла — мониторы изменились — повторите" && failing.model.banner?.tone == .bad)
        #expect(failing.store.load().carryOverHandled.isEmpty && failing.model.carryOverSource?.setID == F.oldSetID)
    }

    @Test("У этих мониторов уже свои профили: перенос — отказ словами слоя, окна не двигаются")
    func refusedWhenTargetHasArrangements() async {
        let rig = knownRig()
        var infos = F.replacedSetWindowProfiles()
        infos.append(WindowProfileInfo(
            setID: F.newSetID, arrangements: [ArrangementInfo(id: "own", name: "Своя", windows: F.sampleWindows(2, prefix: "own"), isActive: true)],
            isCurrent: true, slots: [F.left, F.middle]))
        rig.windows.infoList = infos
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.carryOverSource == nil, "свои профили есть — не предлагаем")
        await rig.model.run(.carryOverArrangements(from: F.oldSetID))
        #expect(rig.model.banner?.text == "Не перенесла — у этих мониторов уже есть свои профили", "\(rig.model.banner as Any)")
        #expect(restoreCalls(rig) == 0)
        #expect(rig.model.arrangements.map(\.name) == ["Своя"])
    }

    // MARK: «Не нужно»

    @Test("«Не нужно»: предложение уходит сразу и навсегда — решение в настройках; ничего не переносится, мониторы не запоминаются")
    func declineIsForever() async {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.declineCarryOver(F.oldSetID))
        #expect(rig.model.carryOverSource == nil, "сразу, без ожидания службы")
        #expect(rig.store.load().carryOverHandled == [F.oldSetID])
        await rig.model.waitForActions()
        #expect(adoptCalls(rig).isEmpty && !rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.model.presentation.title == "Мониторы ещё не запомнены", "дальше — обычное «не запомнено»")
        rig.model.perform(.declineCarryOver(F.oldSetID))
        #expect(rig.store.load().carryOverHandled == [F.oldSetID], "повтор ничего не дублирует")
    }

    @Test("Решение переживает перезапуск: «Не нужно» записано в settings.json, новая модель с тем же файлом не спрашивает снова; прочие настройки целы")
    func declineSurvivesRestart() async throws {
        let dir = TempDir()
        let file = dir.file("settings.json")
        func model(_ store: JSONSettingsStore) -> (AppModel, FakeWindowControl) {
            let displays = FakeDisplayControl(state: F.replacedSetDisplay, monitors: F.replacedSet, profiles: F.replacedSetProfiles())
            let windows = FakeWindowControl(state: F.replacedSetWindowState, info: F.replacedSetWindowProfiles())
            let model = AppModel(
                displays: displays, windows: windows, permissions: FakePermissionChecker(.granted), loginItem: FakeLoginItem(),
                settings: store, time: ManualTime().source)
            return (model, windows)
        }
        let (first, _) = model(JSONSettingsStore(url: file))
        first.start()
        await first.bootstrapTask?.value
        #expect(await eventually { first.carryOverSource?.setID == F.oldSetID })
        first.setAutoRestore(true)
        first.perform(.declineCarryOver(F.oldSetID))
        first.stop()
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("carryOverHandled") && text.contains(F.oldSetID), "\(text)")

        let (second, windows) = model(JSONSettingsStore(url: file))
        second.start()
        await second.bootstrapTask?.value
        _ = await eventually { second.canvas.monitors.count == 4 && !second.windowProfiles.isEmpty }
        #expect(second.settings.autoRestore && second.settings.carryOverHandled == [F.oldSetID])
        #expect(second.carryOverSource == nil, "после перезапуска не спрашивает")
        #expect(!windows.calls.contains { if case .adoptArrangements = $0 { true } else { false } })
        second.stop()
    }

    @Test("Взятые профили удалили все — предложение само не возвращается: про прежний набор решено")
    func deletingCarriedProfilesDoesNotBringTheOfferBack() async throws {
        let rig = knownRig()
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.carryOverArrangements(from: F.oldSetID))
        #expect(rig.model.arrangements.count == 2)
        for item in rig.model.arrangements {
            rig.model.requestArrangementDeletion(item.id)
            await rig.time.advance(1)
            await rig.model.confirmArrangementDeletion()
        }
        #expect(rig.model.arrangements.isEmpty, "у этих мониторов профилей снова нет")
        #expect(rig.model.carryOverSource == nil, "а «Первая» и «Вторая» прежних сами не возвращаются")
        #expect(rig.model.profileStatus == ProfileStatusLine.noProfiles)
        #expect(adoptCalls(rig).count == 1)
    }

    // MARK: Свой профиль на новых мониторах

    @Test("«Запомнить», пока предлагаются прежние профили: обычное «Запомнить» — мониторы и окна первым профилем «Первый», без переноса; предложение решено")
    func rememberCreatesTheFirstProfile() async {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.remember)
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { rig.windows.calls.contains(.saveWindows(pinned: true)) })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig).isEmpty, "«Запомнить» ничего не переносит")
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
        #expect(rig.model.arrangements.map(\.name) == ["Первый"] && rig.model.activeArrangement?.name == "Первый")
        #expect(rig.model.banner?.text == "Создала профиль «Первый»", "\(rig.model.banner as Any)")
        #expect(rig.store.load().carryOverHandled == [F.oldSetID], "свой профиль у мониторов есть — прежние не предлагаем")
        #expect(rig.model.carryOverSource == nil)
    }

    @Test("«Запомнить» без доступа к окнам: мониторы — да, профиля нет — предложение остаётся")
    func rememberWithoutPermissionKeepsTheOffer() async {
        let rig = knownRig(permission: .notGranted)
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.remember)
        #expect(rig.displays.calls.contains(.saveCurrentLayout) && !rig.windows.calls.contains(.saveWindows(pinned: true)))
        #expect(rig.model.banner?.text == "Запомнила мониторы, а окна — нет: нужен доступ", "\(rig.model.banner as Any)")
        #expect(rig.store.load().carryOverHandled.isEmpty && rig.model.carryOverSource?.setID == F.oldSetID)
    }

    @Test("«Новый профиль» на новых мониторах: мониторы → подтверждение набора → окна новым профилем; пустое имя — «Первый»; предложение решено")
    func createProfileDecidesTheOffer() async {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.createProfile(name: "  "))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { rig.windows.calls.contains(.saveNewArrangement("Первый")) })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig).isEmpty)
        #expect(rig.model.arrangements.map(\.name) == ["Первый"])
        #expect(rig.model.banner?.text == "Создала профиль «Первый»", "\(rig.model.banner as Any)")
        #expect(rig.store.load().carryOverHandled == [F.oldSetID])
    }

    // MARK: Второй вход монитора

    @Test("Второй вход, о котором не решено: «Запомнить» выключено с подсказкой «Сначала решите про второй вход TriFold-M»; нажатие ничего не запоминает")
    func undecidedDuplicateBlocksRemember() async {
        let rig = ModelRig()
        rig.displays.monitors = F.duplicateSet
        await start(rig, monitors: 5)
        defer { rig.model.stop() }
        #expect(rig.model.undecidedDuplicate?.slot == F.middleDuplicate && rig.model.undecidedDuplicateName == "TriFold-M")
        #expect(rig.model.actionContext.duplicateUndecided)
        #expect(!rig.model.availability.remember && !rig.model.availability.saveLayout)
        #expect(rig.model.layoutHint == "Сначала решите про второй вход TriFold-M")
        await rig.model.run(.remember)
        #expect(!rig.displays.calls.contains(.saveCurrentLayout))
    }

    @Test("«Спрятать», «Это другой монитор», «Показать» доходят до слоя ровно раз; итоги — коротко словами")
    func duplicateCommandsReachTheLayer() async {
        let rig = ModelRig()
        rig.displays.monitors = F.duplicateSet
        await start(rig, monitors: 5)
        defer { rig.model.stop() }
        await rig.model.run(.hideDuplicate(F.middleDuplicate))
        #expect(rig.displays.calls.filter { $0 == .hideDuplicate(F.middleDuplicate) }.count == 1)
        #expect(rig.model.banner?.text == "Спрятала второй вход")
        #expect(rig.model.undecidedDuplicate == nil && rig.model.hiddenDuplicateOriginals.map(\.slot) == [F.middle])
        await rig.model.run(.hideDuplicate(F.middleDuplicate))
        #expect(rig.model.banner?.text == "Не спрятала — это не второй вход монитора", "плитки уже нет: \(rig.model.banner as Any)")

        await rig.model.run(.showDuplicate(F.middle))
        #expect(rig.displays.calls.filter { $0 == .showDuplicate(F.middle) }.count == 1)
        #expect(rig.model.banner?.text == "Показала второй вход")
        #expect(rig.model.hiddenDuplicateOriginals.isEmpty)

        let other = ModelRig()
        other.displays.monitors = F.duplicateSet
        await start(other, monitors: 5)
        defer { other.model.stop() }
        await other.model.run(.notDuplicate(F.middleDuplicate))
        #expect(other.displays.calls.filter { $0 == .notDuplicate(F.middleDuplicate) }.count == 1)
        #expect(other.model.banner?.text == "Запомнила: это другой монитор")
        #expect(other.model.undecidedDuplicate == nil, "вопроса больше нет")
        #expect(other.model.availability.remember, "«Запомнить» снова работает")
    }

    @Test("«Спрятать» не вышло: служба сама говорит, что сделала, — как есть; иначе «Не спрятала — …»; пока прячет — выход ждёт")
    func duplicateFailures() async {
        let rig = ModelRig()
        rig.displays.monitors = F.duplicateSet
        rig.displays.hideDuplicateResult = .failed("macOS не спрятала второй вход — повторите")
        await start(rig, monitors: 5)
        defer { rig.model.stop() }
        await rig.model.run(.hideDuplicate(F.middleDuplicate))
        #expect(rig.model.banner?.text == "macOS не спрятала второй вход — повторите" && rig.model.banner?.tone == .bad)
        rig.displays.hideDuplicateResult = .refused("мониторы ещё меняются — повторите через несколько секунд")
        await rig.model.run(.hideDuplicate(F.middleDuplicate))
        #expect(rig.model.banner?.text == "Не спрятала — мониторы ещё меняются — повторите через несколько секунд")

        let gate = Gate()
        rig.displays.duplicateGate = gate
        rig.displays.hideDuplicateResult = .done(count: 1)
        rig.model.perform(.hideDuplicate(F.middleDuplicate))
        #expect(await eventually { rig.model.activity == .hidingDuplicate })
        #expect(QuitGate.mustWait(rig.model), "второй вход прячется — выход ждёт")
        await gate.open()
        await rig.model.waitForActions()
        #expect(!QuitGate.mustWait(rig.model))
    }
}
