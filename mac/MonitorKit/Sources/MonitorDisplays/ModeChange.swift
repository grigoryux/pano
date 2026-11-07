import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Смена разрешения по выбору владельца (карточка экрана в окне программы). Только по нажатию, только на подтверждённом наборе,
// который стоит как запомнено, не во время проверки записи и не посреди другого применения — иначе отказ словами, до любой записи.
//
// Порядок важен:
//  1. новая раскладка набора: у этого места — выбранный режим, соседи переставлены так, чтобы остаться вплотную (`ModeRelayout`);
//  2. она ЗАПИСЫВАЕТСЯ в файл раскладок ДО применения: иначе «Возвращать после сна» (а в режиме тени — «стоят не так») сочло бы новое
//     разрешение отклонением и вернуло прежнее;
//  3. запись — тем же планировщиком и применителем, что у «Применить сейчас» (одна транзакция, насовсем или на сеанс — по правилам
//     планировщика, проверка через 1,5 с и один повтор), но пишет САМА смена, а стабилизатор на это время стоит, как при проверке
//     записи: «Возвращать после сна» не поставит отвергнутый режим ещё раз и не застанет откат посреди своей записи, а колбэки от наших же
//     записей не запускают сбор. Тишины перед записью нет: набор подтверждён и стоит как запомнено;
//  4. итог — по факту и по ИЗМЕНЁННОМУ экрану: на нём выбранный режим, экраны стоят по новой раскладке. Панель DisplayLink может
//     пересоздать себя и принять режим не сразу — если запись была, смотрим ещё до `modeSettle`; мигнул другой экран набора — ждём его,
//     раскладку не откатываем. Изменённая панель за это время пересоздалась — через `modeRecheck` смотрим ещё раз, не вернула ли прежний;
//  5. не приняла (или приняла и вернула), пропала, система отказала, экраны уснули — раскладка в файле возвращается прежней, сдвинутые
//     экраны ставятся как были (и это тоже проверяется), итог — словами и честно: не вышло вернуть экраны — так и сказано;
//  6. стабилизатор оживает и сразу сверяет то, что стоит, с раскладкой из файла (новой или прежней).
// Вся смена — не дольше `modeChangeBudget`: выход из программы ждёт её итога.
// ═══════════════════════════════════════════════════════════════════════════════

/// Почему смену разрешения не начали (до любой записи).
public enum ModeChangeRefusal: Sendable, Equatable {
    case stopped
    /// Идёт проверка записи.
    case writeCheck
    /// Идёт другое применение раскладки по нажатию владельца или другая смена разрешения.
    case busy
    /// Экраны ещё меняются: набор собирается или раскладка пишется.
    case settling
    /// Экраны спят.
    case asleep
    /// Для этого набора раскладка не запомнена.
    case noProfile
    /// Набор неполный: подключено `have` из `want`.
    case incomplete(have: Int, want: Int)
    /// Раскладку набора подтвердить не удалось (macOS вернула своё, отказ записи, слишком часто).
    case notVerified(ApplyFailure)
    /// Экраны стоят не так, как запомнено (режим тени): сначала «Вернуть» или «Запомнить».
    case differs
    /// Экрана этого места нет в запомненной раскладке набора (или он не подключён).
    case unknownSlot
    /// Такого варианта у экрана нет: список устарел.
    case noSuchOption
    /// Запомненная раскладка набора сама недопустима (наложение, зазор, нет экрана в (0, 0)): пересчитывать её не от чего.
    case invalidLayout(String)
    /// С этим размером экраны не встают вплотную без наложений (причина словами).
    case noArrangement(String)
    /// Файл раскладок не записан: только для чтения, ошибка записи, чужая правка между чтением и записью.
    case store(LayoutStore.StoreError)
}

/// Чем кончилась смена разрешения.
public struct ModeChangeReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// Разрешение поставлено, экраны стоят по новой раскладке, она запомнена.
        case applied
        /// Это разрешение и так стоит: ничего не записано.
        case alreadyCurrent
        /// Разрешение поставлено и запомнено, но macOS расставила экраны по-своему: «Вернуть» поставит их как запомнено.
        case positionsDiffer
        /// Не начали (до любой записи).
        case refused(ModeChangeRefusal)
        /// Панель не приняла разрешение: на ней осталось `stayed`. `failure` — чем кончилась запись, если отказом.
        case rejected(stayed: ModeSpec, failure: ApplyFailure?)
        /// Панель приняла выбранное, но через секунды вернула `stayed` (за время смены она пересоздавалась — так делает DisplayLink).
        case revertedAfterAccept(stayed: ModeSpec)
        /// Изменённый экран пропал после смены разрешения и не вернулся за `modeSettle`.
        case displayLost
        /// Экраны уснули посреди смены (запись могла успеть пройти).
        case asleep
    }

    public var slot: SlotID
    /// Что стояло и что выбрано (nil — до выбора не дошло).
    public var from: ModeSpec?
    public var to: ModeSpec?
    public var outcome: Outcome
    /// Другие экраны, которые новая раскладка переставила, чтобы все остались вплотную.
    public var moved: [SlotID]
    /// Другие экраны набора, которых к концу смены не было на месте (мигнули): смену они не отменяют, раскладку для них поставит слой,
    /// когда они вернутся.
    public var othersMissing: [SlotID]
    /// Смена не удалась, и раскладка в файле возвращена прежней.
    public var rolledBack: Bool
    /// Почему раскладку в файле вернуть не вышло (чужая правка, ошибка записи).
    public var rollbackProblem: LayoutStore.StoreError?
    /// Экраны после отката: nil — ставить не пришлось (или нельзя: экрана нет, сон); true — стоят как в прежней раскладке; false — нет.
    public var screensRestored: Bool?
    /// Почему экраны не встали как были.
    public var restoreFailure: ApplyFailure?
    /// Система приняла хотя бы одну запись этой смены. Нет — панель и не спрашивали (отказ системы, «режима нет»): говорить
    /// «панель не приняла» было бы неправдой.
    public var wrote: Bool
    public var elapsedMs: Int

    public init(
        slot: SlotID, from: ModeSpec? = nil, to: ModeSpec? = nil, outcome: Outcome, moved: [SlotID] = [], othersMissing: [SlotID] = [],
        rolledBack: Bool = false, rollbackProblem: LayoutStore.StoreError? = nil, screensRestored: Bool? = nil,
        restoreFailure: ApplyFailure? = nil, wrote: Bool = false, elapsedMs: Int = 0
    ) {
        self.slot = slot
        self.from = from
        self.to = to
        self.outcome = outcome
        self.moved = moved
        self.othersMissing = othersMissing
        self.rolledBack = rolledBack
        self.rollbackProblem = rollbackProblem
        self.screensRestored = screensRestored
        self.restoreFailure = restoreFailure
        self.wrote = wrote
        self.elapsedMs = elapsedMs
    }
}

extension DisplayCoordinator {
    /// Варианты разрешения экрана (только чтение): по каталогу его режимов и режиму, который стоит сейчас.
    public nonisolated func modeChoices(for display: ObservedDisplay) async -> [ModeChoice] {
        ModeChoices.build(catalog: await modes.catalog(for: display.runtimeID), current: display.mode)
    }

    /// Поставить экрану места `slot` вариант `choiceID` (`ModeChoice.id`) — порядок шагов в шапке файла. Только по нажатию владельца.
    public func changeMode(of slot: SlotID, to choiceID: String) async -> ModeChangeReport {
        let started = clock.now
        var report = ModeChangeReport(slot: slot, outcome: .alreadyCurrent)
        func finish(_ outcome: ModeChangeReport.Outcome) -> ModeChangeReport {
            report.outcome = outcome
            let elapsed = started.duration(to: clock.now)
            report.elapsedMs = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            sink.record(LogEvent("mode.done", ModeChangeLog.doneFields(report), at: wallTime()))
            return report
        }
        if let refusal = modeChangeRefusal() { return finish(.refused(refusal)) }
        modeChanging = true
        defer { modeChanging = false }

        // Что стоит сейчас и что запомнено. Пока читали, экраны могли начать меняться — состояние проверяется ещё раз.
        let snapshot = await probe.snapshot()
        let document = await store.current()
        if let refusal = modeChangeRefusal(ownChange: true) { return finish(.refused(refusal)) }
        let profile: DisplayProfile
        switch ProfileMatcher.match(snapshot: snapshot, document: document) {
        case .complete(let matched): profile = matched
        case .partial(let partial):
            let want = partial.profile.layouts.count
            return finish(.refused(.incomplete(have: want - partial.missing.count, want: want)))
        case .unknown: return finish(.refused(.noProfile))
        }
        // Второй вход, который надо спрятать (решение владельца, а macOS снова его показала), — тоже «стоят не так»: сначала «Вернуть».
        // Слой в этом цикле прятать уже не пытается (macOS не спрятала) — тогда и здесь не считается, как в состоянии слоя.
        let hides = state.hidesSuppressed ? [] : DuplicateHides.pending(
            snapshot: snapshot, decisions: document.duplicates, assignments: document.assignments, overrides: document.overrides)
        guard DisplayDiff.compare(snapshot: snapshot, profile: profile, hides: hides).isEmpty else { return finish(.refused(.differs)) }
        guard let display = ProfileMatcher.bind(snapshot: snapshot, profile: profile).first(where: { $0.layout.slot == slot })?.display else {
            return finish(.refused(.unknownSlot))
        }
        report.from = display.mode
        let choices = await modeChoices(for: display)
        guard let choice = choices.first(where: { $0.id == choiceID }) else { return finish(.refused(.noSuchOption)) }
        report.to = choice.spec
        if choice.isCurrent || choice.spec.isClose(to: display.mode) { return finish(.alreadyCurrent) }

        // 1. Новая раскладка набора: выбранный режим у этого места, соседи вплотную.
        var rects: [SlotID: CGRect] = [:]
        for layout in profile.layouts {
            rects[layout.slot] = CGRect(origin: layout.origin, size: CGSize(width: layout.mode.width, height: layout.mode.height))
        }
        let arranged: [SlotID: CGRect]
        switch ModeRelayout.arrange(rects, resizing: slot, to: CGSize(width: choice.spec.width, height: choice.spec.height)) {
        case .success(let result): arranged = result
        case .failure(.unknownSlot): return finish(.refused(.unknownSlot))
        case .failure(.invalidLayout(let why)): return finish(.refused(.invalidLayout(why)))
        case .failure(.noArrangement(let why)): return finish(.refused(.noArrangement(why)))
        }
        var updated = profile
        updated.layouts = profile.layouts.map { layout in
            var changed = layout
            if let rect = arranged[layout.slot] { changed.origin = rect.origin }
            if layout.slot == slot { changed.mode = choice.spec }
            return changed
        }
        updated.savedAt = wallTime()
        report.moved = zip(profile.layouts, updated.layouts)
            .filter { old, new in new.slot != slot && old.origin != new.origin }
            .map(\.1.slot).sorted()

        // 2. Записать в файл до применения (перед записью — ещё раз: каталог читался, экраны могли начать меняться).
        if let refusal = modeChangeRefusal(ownChange: true) { return finish(.refused(refusal)) }
        do {
            try await store.replace(updated, expecting: profile)
        } catch {
            return finish(.refused(.store(error as? LayoutStore.StoreError ?? .io(String(describing: error)))))
        }
        sink.record(LogEvent("mode.start", ModeChangeLog.startFields(report), at: wallTime()))

        // 3–5. Записи, итог по факту, при неудаче — откат. Стабилизатор всё это время стоит.
        beginModePause()
        let run = ModeChangeRun(
            slot: slot, profile: profile, updated: updated, wanted: choice.spec, originalID: display.runtimeID,
            deadline: started.advanced(by: config.modeChangeBudget))
        let outcome = await runChange(run, document: await store.current(), report: &report)
        // 6. Стабилизатор сверяет то, что стоит, с раскладкой из файла (новой или прежней): удача — «применено», как у «Применить сейчас».
        let changed: Int
        switch outcome {
        case .applied, .positionsDiffer: changed = report.wrote ? 1 + report.moved.count : 0
        default: changed = 0
        }
        endModePause(snapshot: await probe.snapshot(), document: await store.current(), changed: changed)
        return finish(outcome)
    }

    /// Можно ли начать смену разрешения сейчас. `ownChange` — проверка изнутри уже начатой смены (её собственный флаг не в счёт).
    func modeChangeRefusal(ownChange: Bool = false) -> ModeChangeRefusal? {
        if isStopped { return .stopped }
        if checking || checkPlanning { return .writeCheck }
        if hidingDuplicate { return .busy }
        if modeChanging && !ownChange { return .busy }
        if applyRequested { return .busy }
        switch state.phase {
        case .collecting, .planningModes, .applying, .verifying: return .settling
        case .suspended: return .asleep
        case .idle, .watching, .degraded: break
        }
        switch state.status {
        case .applied, .alreadyCorrect: return nil
        case .shadow: return .differs
        case .noProfile: return .noProfile
        case .partial(let have, let want): return .incomplete(have: have, want: want)
        case .failed(let failure): return .notVerified(failure)
        case .suspended: return .asleep
        case .assembling(let have, let want, _): return have < want ? .incomplete(have: have, want: want) : .settling
        case .idle, .settling, .applying: return .settling
        }
    }

    // MARK: - Сама смена (стабилизатор стоит)

    /// Что меняем: прежняя и новая раскладки набора, выбранный режим, номер изменённого экрана в системе на начало и срок всей смены.
    struct ModeChangeRun: Sendable {
        let slot: SlotID
        let profile: DisplayProfile
        let updated: DisplayProfile
        let wanted: ModeSpec
        let originalID: UInt32
        let deadline: C.Instant
    }

    /// Что на экранах по сравнению с новой раскладкой — по ИЗМЕНЁННОМУ экрану.
    enum ModeFact: Equatable {
        /// На нём выбранный режим, и все экраны стоят по новой раскладке.
        case exact
        /// На нём выбранный режим, но другого экрана набора нет на месте (мигнул): ждём его, раскладку не откатываем.
        case waitingForOthers([SlotID])
        /// На нём выбранный режим, все на месте, но положения не те.
        case modeOnly
        /// Режим на нём другой.
        case otherMode(ModeSpec)
        /// Его самого нет.
        case missing

        /// На изменённом экране выбранный режим (другой экран набора может ещё не вернуться).
        var holdsWantedMode: Bool {
            switch self {
            case .exact, .waitingForOthers: true
            case .modeOnly, .otherMode, .missing: false
            }
        }
    }

    struct ModeObservation: Equatable {
        var fact: ModeFact
        /// Номер изменённого экрана в системе (панель DisplayLink получает новый, когда пересоздаёт себя).
        var changedID: UInt32?
    }

    private func runChange(_ run: ModeChangeRun, document: LayoutDocument, report: inout ModeChangeReport) async -> ModeChangeReport.Outcome {
        var observation = ModeObservation(fact: .otherMode(report.from ?? run.wanted), changedID: run.originalID)
        var lastFailure: ApplyFailure?
        var seenIDs: Set<UInt32> = [run.originalID]

        // Запись и проверка через `verifyDelay`, один повтор (как у стабилизатора). Отказ системы с устаревшим номером экрана —
        // перечитать и повторить; «режима нет», недопустимый план — дальше не пишем.
        attempts: for attempt in 1...2 {
            if asleepDuringModePause || isStopped { break attempts }
            switch await writeLayout(run.updated, document: document, purpose: "change", attempt: attempt) {
            case .failure(let failure):
                lastFailure = failure
                if case .cg = failure, attempt == 1 { continue attempts }
                break attempts
            case .success(let wrote):
                if wrote { report.wrote = true }
            }
            guard await wait(config.verifyDelay) else { break attempts }
            observation = await observe(run)
            if let id = observation.changedID { seenIDs.insert(id) }
            switch observation.fact {
            case .exact, .waitingForOthers, .missing: break attempts
            case .modeOnly, .otherMode: continue attempts
            }
        }
        if !report.wrote {  // ничего не записали — смотрим, что стоит
            observation = await observe(run)
        }

        // Выдержка по факту, только если запись была. Оставляем время на перепроверку и откат: вся смена укладывается в срок.
        let reserve = config.modeRecheck + config.verifyDelay + config.verifyDelay
        if report.wrote {
            let settleEnd = min(clock.now.advanced(by: config.modeSettle), run.deadline.advanced(by: .zero - reserve))
            while observation.fact != .exact, clock.now < settleEnd, !asleepDuringModePause {
                guard await wait(config.pollInterval) else { break }
                observation = await observe(run)
                if let id = observation.changedID { seenIDs.insert(id) }
            }
        }
        if asleepDuringModePause {
            await rollBack(run, putScreensBack: false, report: &report)
            return .asleep
        }

        // Принял, но пересоздавался за время смены (DisplayLink): через несколько секунд — ещё раз, не вернул ли прежний режим.
        if observation.fact.holdsWantedMode, seenIDs.count > 1, clock.now.advanced(by: config.modeRecheck) <= run.deadline.advanced(by: .zero - config.verifyDelay) {
            if await wait(config.modeRecheck) { observation = await observe(run) }
            if case .otherMode(let stayed) = observation.fact {
                await rollBack(run, putScreensBack: true, report: &report)
                return .revertedAfterAccept(stayed: stayed)
            }
        }

        switch observation.fact {
        case .exact:
            return .applied
        case .waitingForOthers(let missing):
            report.othersMissing = missing
            return .applied
        case .modeOnly:
            return .positionsDiffer
        case .otherMode(let stayed):
            await rollBack(run, putScreensBack: true, report: &report)
            return .rejected(stayed: stayed, failure: lastFailure)
        case .missing:
            await rollBack(run, putScreensBack: false, report: &report)
            return .displayLost
        }
    }

    func observe(_ run: ModeChangeRun) async -> ModeObservation {
        let snapshot = await probe.snapshot()
        let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: run.updated)
        guard let display = bindings.first(where: { $0.layout.slot == run.slot })?.display else {
            return ModeObservation(fact: .missing, changedID: nil)
        }
        guard display.mode.isClose(to: run.wanted) else { return ModeObservation(fact: .otherMode(display.mode), changedID: display.runtimeID) }
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: run.updated)
        if !diff.missing.isEmpty { return ModeObservation(fact: .waitingForOthers(diff.missing), changedID: display.runtimeID) }
        return ModeObservation(fact: diff.entries.isEmpty ? .exact : .modeOnly, changedID: display.runtimeID)
    }

    /// Одна запись раскладки `profile` тем же планировщиком и применителем, что у «Применить сейчас»: план по свежему снимку (режимы —
    /// из каталога тех экранов, у кого режим не тот), одна транзакция, насовсем или на сеанс — по правилам планировщика.
    /// `false` — писать было нечего: экраны уже так стоят.
    func writeLayout(_ profile: DisplayProfile, document: LayoutDocument, purpose: String, attempt: Int) async -> Result<Bool, ApplyFailure> {
        let snapshot = await probe.snapshot()
        var available: [UInt32: [ModeSpec]] = [:]
        for binding in ProfileMatcher.bind(snapshot: snapshot, profile: profile) {
            guard let display = binding.display, !binding.layout.mode.isClose(to: display.mode) else { continue }
            available[display.runtimeID] = await modes.modes(for: display.runtimeID)
        }
        let plan: ApplyPlan
        switch ApplyPlanner.plan(
            snapshot: snapshot, profile: profile, assignments: document.assignments, overrides: document.overrides, availableModes: available
        ) {
        case .failure(let failure): return .failure(failure)
        case .success(let planned): plan = planned
        }
        guard plan.changesAnything else { return .success(false) }
        sink.record(LogEvent("mode.write", ModeChangeLog.writeFields(plan, purpose: purpose, attempt: attempt), at: wallTime()))
        let result = await applier.commit(plan)
        if case .success = result {
            // Записи владельца — в счёт предохранителя автоматики: сразу после череды смен «Возвращать после сна» по-прежнему ограничено.
            state.applyTimes.append(startInstant.duration(to: clock.now))
        }
        return result.map { true }
    }

    /// Пауза по часам координатора; `false` — прервана (остановка, отмена).
    private func wait(_ duration: Duration) async -> Bool {
        do { try await clock.sleep(for: duration) } catch { return false }
        return !isStopped
    }

    /// Вернуть раскладку в файле прежней (только если там всё ещё наша — чужую правку не трогаем) и, если просят и можно, поставить
    /// экраны как в прежней раскладке. Итог этой записи тоже проверяется по факту: не встали — так и сказано.
    private func rollBack(_ run: ModeChangeRun, putScreensBack: Bool, report: inout ModeChangeReport) async {
        do {
            try await store.replace(run.profile, expecting: run.updated)
            report.rolledBack = true
        } catch {
            // В файле уже не наша раскладка (или файл не пишется): экраны по прежней не ставим — она больше не запомненная.
            report.rollbackProblem = error as? LayoutStore.StoreError ?? .io(String(describing: error))
            return
        }
        guard putScreensBack, !asleepDuringModePause, !isStopped else { return }
        let diff = DisplayDiff.compare(snapshot: await probe.snapshot(), profile: run.profile)
        guard !diff.isEmpty else { return }  // экраны и так как были
        guard diff.missing.isEmpty else {
            report.screensRestored = false
            report.restoreFailure = .precondition("не все экраны набора на месте")
            return
        }
        switch await writeLayout(run.profile, document: await store.current(), purpose: "rollback", attempt: 1) {
        case .failure(let failure):
            report.screensRestored = false
            report.restoreFailure = failure
        case .success:
            guard await wait(config.verifyDelay) else {
                report.screensRestored = false
                return
            }
            let after = DisplayDiff.compare(snapshot: await probe.snapshot(), profile: run.profile)
            report.screensRestored = after.isEmpty
            if !after.isEmpty { report.restoreFailure = .mismatch("экраны встали не так, как были") }
        }
    }
}

/// Поля журнала о смене разрешения: короткие метки и размеры в точках, без имён экранов (только места) и без описаний значений Swift.
enum ModeChangeLog {
    static func size(_ spec: ModeSpec) -> String { "\(spec.width)×\(spec.height)" }

    static func startFields(_ report: ModeChangeReport) -> [String: LogValue] {
        var fields: [String: LogValue] = ["slots": .string(report.slot.rawValue), "moves": .int(report.moved.count)]
        if let from = report.from { fields["from"] = .string(size(from)) }
        if let to = report.to {
            fields["to"] = .string(size(to))
            fields["hidpi"] = .bool(to.isHiDPI)
            if to.hz > 0 { fields["hz"] = .double(to.hz) }
        }
        return fields
    }

    static func writeFields(_ plan: ApplyPlan, purpose: String, attempt: Int) -> [String: LogValue] {
        let moved = plan.originSteps.filter { $0.from != $0.to }.map { $0.slot?.rawValue ?? "#\($0.runtimeID)" }
        return [
            "purpose": .string(purpose), "attempt": .int(attempt), "option": .string(plan.option.rawValue), "modes": .int(plan.modeSteps.count),
            "moves": .int(moved.count), "slots": .string(moved.joined(separator: ",")),
        ]
    }

    static func doneFields(_ report: ModeChangeReport) -> [String: LogValue] {
        var fields: [String: LogValue] = ["slots": .string(report.slot.rawValue), "elapsed_ms": .int(report.elapsedMs)]
        if let from = report.from { fields["from"] = .string(size(from)) }
        if let to = report.to { fields["to"] = .string(size(to)) }
        if report.rolledBack { fields["rolled_back"] = .bool(true) }
        if let problem = report.rollbackProblem { fields["rollback_problem"] = .string(storeLabel(problem)) }
        if let restored = report.screensRestored { fields["screens_restored"] = .bool(restored) }
        if let failure = report.restoreFailure, case .string(let label)? = ApplyFailureLog.fields(failure)["failure"] {
            fields["restore_failure"] = .string(label)
        }
        if !report.othersMissing.isEmpty { fields["others_missing"] = .string(report.othersMissing.map(\.rawValue).joined(separator: ",")) }
        // Была ли запись в систему — у всего, что дошло до записи (у отказа до неё записи нет по определению).
        switch report.outcome {
        case .refused, .alreadyCurrent: break
        default: fields["wrote"] = .bool(report.wrote)
        }
        switch report.outcome {
        case .applied: fields["outcome"] = .string("applied")
        case .alreadyCurrent: fields["outcome"] = .string("already_current")
        case .positionsDiffer: fields["outcome"] = .string("positions_differ")
        case .displayLost: fields["outcome"] = .string("display_lost")
        case .asleep: fields["outcome"] = .string("asleep")
        case .revertedAfterAccept(let stayed):
            fields["outcome"] = .string("reverted_after_accept")
            fields["stayed"] = .string(size(stayed))
        case .rejected(let stayed, let failure):
            fields["outcome"] = .string("rejected")
            fields["stayed"] = .string(size(stayed))
            if let failure { fields.merge(ApplyFailureLog.fields(failure)) { current, _ in current } }
        case .refused(let refusal):
            fields["outcome"] = .string("refused")
            fields.merge(refusalFields(refusal)) { current, _ in current }
        }
        return fields
    }

    static func refusalFields(_ refusal: ModeChangeRefusal) -> [String: LogValue] {
        switch refusal {
        case .stopped: ["refusal": "stopped"]
        case .writeCheck: ["refusal": "write_check"]
        case .busy: ["refusal": "busy"]
        case .settling: ["refusal": "settling"]
        case .asleep: ["refusal": "asleep"]
        case .noProfile: ["refusal": "no_profile"]
        case .incomplete(let have, let want): ["refusal": "incomplete", "have": .int(have), "want": .int(want)]
        case .notVerified(let failure): ApplyFailureLog.fields(failure).merging(["refusal": "not_verified"]) { _, new in new }
        case .differs: ["refusal": "differs"]
        case .unknownSlot: ["refusal": "unknown_slot"]
        case .noSuchOption: ["refusal": "no_such_option"]
        case .invalidLayout(let why): ["refusal": "invalid_layout", "reason": .string(why)]
        case .noArrangement(let why): ["refusal": "no_arrangement", "reason": .string(why)]
        case .store(let error): ["refusal": "store", "error": .string(storeLabel(error))]
        }
    }

    /// Вид ошибки файла раскладок для журнала.
    static func storeLabel(_ error: LayoutStore.StoreError) -> String {
        switch error {
        case .readOnly: "read_only"
        case .noDisplays: "no_displays"
        case .unknownProfile: "unknown_profile"
        case .conflict: "conflict"
        case .io: "io"
        case .slotCollision: "slot_collision"
        }
    }
}
