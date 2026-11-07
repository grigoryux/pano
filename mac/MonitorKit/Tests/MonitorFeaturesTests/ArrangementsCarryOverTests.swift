import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Новые мониторы вместо прежних (владелец 07.11.2026): у прежнего тройного «Первая» и «Вторая», у нового своих нет. Модель предлагает
// перенос, «Перенести» и серая капсула идут по порядку «запомнить мониторы → подтверждение набора → перенос (→ включить)», «Запомнить»
// при предложении переноса ничего не теряет. И второй вход монитора: «Спрятать», «Это другой монитор», «Показать».
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Перенос расстановок с прежних мониторов и второй вход: модель окна", .serialized, .timeLimit(.minutes(1)))
struct ArrangementsCarryOverTests {
    private typealias F = MonitorFixtures

    /// Новые мониторы: положение не запомнено, слой окон набор не подтвердил, у прежнего набора — «Первая» и «Вторая».
    private func replacedRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(permission: permission, display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        return rig
    }

    /// Мониторы уже запомнены, слой окон подтвердил новый набор, а расстановок у него нет (перенос ещё не сделан или не удался).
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

    @Test("Новые мониторы: предложены «Первая» и «Вторая» прежних — серыми капсулами в шапке (нажатие — перенести и включить), без «+»; своих капсул нет")
    func offersTheCarryOver() async throws {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.arrangements.isEmpty, "у новых мониторов своих расстановок нет — чужих не показываем")
        let source = try #require(rig.model.carryOverSource)
        #expect(source.setID == F.oldSetID && source.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(rig.model.canCarryOver)
        let strip = try #require(rig.model.toolbarSpec.arrangements)
        #expect(strip.source == .predecessor(setID: F.oldSetID) && !strip.offersNew && strip.enabled && strip.hint == nil)
        #expect(strip.chips.map(\.name) == ["Первая", "Вторая"])
        #expect(strip.chips.map(\.command) == [
            .carryOverArrangements(from: F.oldSetID, apply: "arr-first"), .carryOverArrangements(from: F.oldSetID, apply: "arr-second"),
        ])
        #expect(rig.model.hasCurrentSet, "раздел «Для этих мониторов» в «Расстановках» есть")
    }

    @Test("Не предлагаем: пока мониторы меняются, пока не решено про второй вход (подсказка — решить), у набора уже свои расстановки, у прежних нет общих двух панелей")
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
        // В шапке до решения — прежние «Первая» и «Вторая» погашенными, с той же подсказкой, а не «+ Новая расстановка».
        let waiting = duplicate.model.toolbarSpec.arrangements
        #expect(waiting?.source == .predecessor(setID: F.oldSetID))
        #expect(waiting?.chips.map(\.name) == ["Первая", "Вторая"])
        #expect(waiting?.enabled == false && waiting?.offersNew == false)
        #expect(waiting?.hint == "Сначала решите про второй вход TriFold-M")
        duplicate.model.stop()

        let own = knownRig()
        var infos = F.replacedSetWindowProfiles()
        infos.append(WindowProfileInfo(
            setID: F.newSetID, pinnedCount: 3, arrangements: [ArrangementInfo(id: "own", name: "Первая", windows: 3, isActive: true)],
            isCurrent: true, slots: [F.left, F.middle]))
        own.windows.infoList = infos
        await own.start()
        #expect(own.model.arrangements.map(\.id) == ["own"])
        #expect(own.model.carryOverSource == nil)
        #expect(own.model.toolbarSpec.arrangements?.source == .current)
        own.model.stop()

        let laptopOnly = replacedRig()
        var monitors = F.replacedSet
        monitors.monitors.removeAll { [F.middle, F.right].contains($0.slot) }
        laptopOnly.displays.monitors = monitors
        await start(laptopOnly, monitors: 2)
        #expect(laptopOnly.model.carryOverSource == nil, "общая только левая — не «те же мониторы»")
        laptopOnly.model.stop()
    }

    // MARK: «Перенести»

    @Test("«Перенести»: сначала мониторы (не запомнены), затем ждёт, пока набор подтвердится, и только тогда переносит; окна не двигает; итог — «Перенесла «Первая» и «Вторая»»")
    func savesThenWaitsThenAdopts() async throws {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.carryOverArrangements(from: F.oldSetID, apply: nil))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        #expect(await eventually { rig.time.clock.sleeperCount >= 1 }, "ждёт подтверждения набора")
        await rig.time.advance(milliseconds: 400)
        try await Task.sleep(for: .milliseconds(20))
        #expect(adoptCalls(rig).isEmpty, "набор не подтверждён — не переносит")
        #expect(rig.model.activity == .carryingOver && rig.model.applyingArrangement?.kind == .carryingOver)
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { !adoptCalls(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(rig.model.banner?.text == "Перенесла «Первая» и «Вторая»", "\(rig.model.banner as Any)")
        #expect(rig.model.arrangements.map(\.name) == ["Первая", "Вторая"] && rig.model.activeArrangement?.name == "Первая")
        #expect(restoreCalls(rig) == 0, "без нажатой капсулы окна не двигаются")
        #expect(rig.model.carryOverSource == nil, "перенесли — предлагать нечего")
        #expect(rig.model.toolbarSpec.arrangements?.source == .current)
        #expect(rig.model.activity == nil && rig.model.applyingArrangement == nil)
    }

    @Test("Мониторы уже запомнены — «Перенести» их не переписывает, сразу переносит")
    func skipsSavingKnownMonitors() async {
        let rig = knownRig()
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.carryOverSource?.setID == F.oldSetID, "набор подтверждён, расстановок нет — перенос ещё предлагается")
        await rig.model.run(.carryOverArrangements(from: F.oldSetID, apply: nil))
        #expect(!rig.displays.calls.contains(.saveCurrentLayout))
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
    }

    @Test("Мониторы не запомнились — перенос не начинается, итог говорит почему")
    func stopsWhenMonitorsCannotBeSaved() async {
        let rig = replacedRig()
        rig.displays.saveResult = .refused("мониторы ещё меняются — подождите несколько секунд и повторите")
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.carryOverArrangements(from: F.oldSetID, apply: nil))
        #expect(adoptCalls(rig).isEmpty)
        #expect(rig.model.banner?.text == "Не перенесла — мониторы ещё меняются — подождите несколько секунд и повторите", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
    }

    @Test("Серая капсула «Вторая»: мониторы → подтверждение → перенос с выбором «Вторая» → «Вернуть»; итог — «Перенесла и включила «Вторая»»")
    func greyChipSavesAdoptsAndApplies() async throws {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        let chip = try #require(rig.model.toolbarSpec.arrangements?.chips.last)
        rig.model.perform(chip.command)
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { restoreCalls(rig) == 1 })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, "arr-second")])
        #expect(rig.model.activeArrangement?.name == "Вторая")
        #expect(!rig.displays.calls.contains(.applyNow), "мониторы только что запомнены — их не двигаем")
        #expect(rig.model.banner?.text == "Перенесла и включила «Вторая»", "\(rig.model.banner as Any)")
    }

    @Test("Серая капсула без доступа к окнам: расстановки перенесены и «Вторая» выбрана, окна не тронуты — итог так и говорит")
    func withoutPermissionLeavesWindows() async {
        let rig = knownRig(permission: .notGranted)
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.availability.carryOver, "переносу доступ к окнам не нужен")
        await rig.model.run(.carryOverArrangements(from: F.oldSetID, apply: "arr-second"))
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, "arr-second")])
        #expect(restoreCalls(rig) == 0)
        #expect(rig.model.activeArrangement?.name == "Вторая")
        #expect(rig.model.banner?.text == "Перенесла, а окна не сдвинула: нужен доступ к окнам — откройте «Права»", "\(rig.model.banner as Any)")
    }

    @Test("У этих мониторов уже свои расстановки: перенос — отказ словами слоя, окна не двигаются")
    func refusedWhenTargetHasArrangements() async {
        let rig = knownRig()
        var infos = F.replacedSetWindowProfiles()
        infos.append(WindowProfileInfo(
            setID: F.newSetID, arrangements: [ArrangementInfo(id: "own", name: "Своя", windows: 2, isActive: true)], isCurrent: true,
            slots: [F.left, F.middle]))
        rig.windows.infoList = infos
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.carryOverArrangements(from: F.oldSetID, apply: "arr-second"))
        #expect(rig.model.banner?.text == "Не перенесла — у этих мониторов уже есть свои расстановки", "\(rig.model.banner as Any)")
        #expect(restoreCalls(rig) == 0)
        #expect(rig.model.arrangements.map(\.name) == ["Своя"])
    }

    @Test("Двойной щелчок по серой капсуле переносит один раз: второй щелчок попадает на уже выбранную копию и «Вернуть» не запускает")
    func doubleClickCarriesOverOnce() async throws {
        let rig = knownRig()
        await rig.start()
        defer { rig.model.stop() }
        let command = AppCommand.carryOverArrangements(from: F.oldSetID, apply: "arr-second")
        rig.model.perform(command)
        rig.model.perform(command)
        await rig.model.waitForActions()
        #expect(adoptCalls(rig).count == 1)
        #expect(restoreCalls(rig) == 1)
        let active = try #require(rig.model.activeArrangement)
        #expect(rig.model.toolbarSpec.arrangements?.chips.first { $0.isActive }?.command == .applyArrangement(active.id))
        #expect(await eventually { rig.model.canApplyArrangement }, "капсулу можно нажать — второй щелчок отсекает не доступность")
        rig.model.perform(.applyArrangement(active.id))
        await rig.model.waitForActions()
        #expect(restoreCalls(rig) == 1, "второй щелчок двойного по ставшей выбранной капсуле ничего не запускает")
        await rig.time.advance(1)
        rig.model.perform(.applyArrangement(active.id))
        await rig.model.waitForActions()
        #expect(restoreCalls(rig) == 2, "через секунду нажатие на выбранную — снова «Вернуть»")
    }

    // MARK: «Запомнить» при предложении переноса

    @Test("«Запомнить», когда у прежних мониторов есть расстановки: мониторы → перенос «Первая» и «Вторая» → окна сейчас — новой «Третьей» (выбрана); ничего не теряется")
    func rememberCarriesOverAndAddsThird() async {
        let rig = replacedRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.remember)
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        confirmNewSet(rig)
        #expect(await advanceUntil(rig) { rig.windows.calls.contains(.saveNewArrangement("Третья")) })
        await rig.model.waitForActions()
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(!rig.windows.calls.contains(.saveWindows(pinned: true)), "перенесённую «Первая» снимком не переписываем")
        #expect(rig.model.arrangements.map(\.name) == ["Первая", "Вторая", "Третья"] && rig.model.activeArrangement?.name == "Третья")
        #expect(rig.model.banner?.text == "Запомнила и перенесла «Первая» и «Вторая»", "\(rig.model.banner as Any)")
    }

    @Test("«Запомнить» с переносом без доступа к окнам: мониторы и перенос — да, окна сейчас — нет, итог так и говорит")
    func rememberCarriesOverWithoutPermission() async {
        let rig = knownRig(permission: .notGranted)
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.remember)
        #expect(adoptCalls(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
        #expect(rig.model.banner?.text == "Запомнила мониторы и перенесла «Первая» и «Вторая», а окна — нет: нужен доступ", "\(rig.model.banner as Any)")
    }

    @Test("«Запомнить»: перенос не удался — окна не запоминаются (иначе перенести было бы уже нельзя), итог говорит почему")
    func rememberStopsWhenAdoptionFails() async {
        let rig = knownRig()
        rig.windows.adoptResult = .failed("мониторы изменились — повторите")
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.remember)
        #expect(!rig.windows.calls.contains(.saveWindows(pinned: true)))
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
        #expect(rig.model.banner?.text == "Запомнила мониторы, а расстановки не перенесла: мониторы изменились — повторите", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .bad)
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
