import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Смена разрешения по выбору владельца (карточка экрана в окне программы). Только по нажатию, только на подтверждённом наборе,
// который стоит как запомнено, не во время проверки записи и не посреди другого применения — иначе отказ словами, до любой записи.
//
// Порядок важен:
//  1. новая раскладка набора: у этого места — выбранный режим, соседи переставлены так, чтобы остаться вплотную (`ModeRelayout`);
//  2. она ЗАПИСЫВАЕТСЯ в файл раскладок ДО применения: иначе «Возвращать само» (а в режиме тени — «стоят не так») сочло бы новое
//     разрешение отклонением и вернуло прежнее;
//  3. применение — тем же путём, что «Применить сейчас»: одна транзакция, способ записи (насовсем или на сеанс) — по обычным правилам
//     планировщика, проверка через 1,5 с и один повтор. Режим тени не мешает: это явное действие владельца;
//  4. итог — по факту: на экране выбранный режим и экраны стоят по новой раскладке. Панель DisplayLink может пересоздать себя и принять
//     режим не сразу — если запись была, смотрим ещё до `modeSettle`;
//  5. не приняла, пропала или система отказала — раскладка в файле возвращается прежней, экраны (если их успели сдвинуть) — как были,
//     и итог словами.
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
        /// Панель не приняла разрешение: на ней осталось `stayed`. `failure` — чем кончилось применение, если отказом.
        case rejected(stayed: ModeSpec, failure: ApplyFailure?)
        /// Экран пропал после смены разрешения и не вернулся за `modeSettle`.
        case displayLost
        /// Экраны уснули посреди смены.
        case asleep
    }

    public var slot: SlotID
    /// Что стояло и что выбрано (nil — до выбора не дошло).
    public var from: ModeSpec?
    public var to: ModeSpec?
    public var outcome: Outcome
    /// Другие экраны, которые новая раскладка переставила, чтобы все остались вплотную.
    public var moved: [SlotID]
    /// Смена не удалась, и запомненная раскладка возвращена прежней.
    public var rolledBack: Bool
    /// Система приняла хотя бы одну запись этой смены. Нет — панель и не спрашивали (отказ системы, «слишком часто»): говорить
    /// «панель не приняла» было бы неправдой.
    public var wrote: Bool
    public var elapsedMs: Int

    public init(
        slot: SlotID, from: ModeSpec? = nil, to: ModeSpec? = nil, outcome: Outcome, moved: [SlotID] = [], rolledBack: Bool = false,
        wrote: Bool = false, elapsedMs: Int = 0
    ) {
        self.slot = slot
        self.from = from
        self.to = to
        self.outcome = outcome
        self.moved = moved
        self.rolledBack = rolledBack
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
    public func changeMode(of slot: SlotID, to choiceID: String, timeout: Duration = .seconds(90)) async -> ModeChangeReport {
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
        guard DisplayDiff.compare(snapshot: snapshot, profile: profile).isEmpty else { return finish(.refused(.differs)) }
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
        case .failure(let failure): return finish(.refused(.noArrangement(ModeChangeLog.text(failure))))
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

        // 2. Записать до применения (перед записью — ещё раз: каталог читался, экраны могли начать меняться).
        if let refusal = modeChangeRefusal(ownChange: true) { return finish(.refused(refusal)) }
        do {
            try await store.replace(updated, expecting: profile)
        } catch {
            return finish(.refused(.store(error as? LayoutStore.StoreError ?? .io(String(describing: error)))))
        }
        sink.record(LogEvent("mode.start", ModeChangeLog.startFields(report), at: wallTime()))

        // 3. Применить тем же путём, что «Применить сейчас».
        let commitsBefore = successfulCommits
        let end = await applyDocumentAndWait(await store.current(), timeout: timeout)
        report.wrote = successfulCommits > commitsBefore
        if case .suspended = end {
            report.rolledBack = await rollBack(updated, to: profile, putScreensBack: false, timeout: timeout)
            return finish(.asleep)
        }

        // 4. Итог по факту. Запись была, а экран ещё не такой — даём ему время (DisplayLink может пересоздать панель).
        var fact = await modeFact(slot: slot, profile: updated, wanted: choice.spec)
        if fact != .exact, report.wrote {
            let deadline = clock.now.advanced(by: config.modeSettle)
            while fact != .exact, clock.now < deadline, !isStopped {
                do { try await clock.sleep(for: config.pollInterval) } catch { break }
                fact = await modeFact(slot: slot, profile: updated, wanted: choice.spec)
            }
        }
        switch fact {
        case .exact:
            // Цикл мог кончиться отказом (панель пересоздалась посреди проверки), а потом всё встало: слой оценивает набор заново,
            // чтобы окно не показывало «не удалось» при верной раскладке.
            if state.phase == .degraded, !isStopped {
                state.phase = .idle
                handle(.started)
            }
            return finish(.applied)
        case .modeOnly:
            return finish(.positionsDiffer)
        case .otherMode(let stayed):
            // 5. Не приняла: раскладка — прежняя, экраны — как были.
            report.rolledBack = await rollBack(updated, to: profile, putScreensBack: true, timeout: timeout)
            return finish(.rejected(stayed: stayed, failure: Self.failure(of: end)))
        case .missing:
            report.rolledBack = await rollBack(updated, to: profile, putScreensBack: false, timeout: timeout)
            return finish(.displayLost)
        }
    }

    /// Можно ли начать смену разрешения сейчас. `ownChange` — проверка изнутри уже начатой смены (её собственный флаг не в счёт).
    func modeChangeRefusal(ownChange: Bool = false) -> ModeChangeRefusal? {
        if isStopped { return .stopped }
        if checking || checkPlanning { return .writeCheck }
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

    /// Что на экране по сравнению с новой раскладкой.
    enum ModeFact: Equatable {
        /// Выбранный режим, и все экраны стоят по новой раскладке.
        case exact
        /// Выбранный режим, но положения не те.
        case modeOnly
        /// Режим другой.
        case otherMode(ModeSpec)
        /// Экрана (или другого экрана набора) нет.
        case missing
    }

    func modeFact(slot: SlotID, profile: DisplayProfile, wanted: ModeSpec) async -> ModeFact {
        let snapshot = await probe.snapshot()
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
        guard diff.missing.isEmpty,
              let display = ProfileMatcher.bind(snapshot: snapshot, profile: profile).first(where: { $0.layout.slot == slot })?.display else {
            return .missing
        }
        guard display.mode.isClose(to: wanted) else { return .otherMode(display.mode) }
        return diff.isEmpty ? .exact : .modeOnly
    }

    /// Вернуть запомненную раскладку прежней (только если в файле всё ещё наша, иначе чужую правку не трогаем). `putScreensBack` — экраны
    /// успели сдвинуться (режим не принят, а положения записаны): тем же путём поставить их как в прежней раскладке. Возвращает,
    /// вернулась ли раскладка в файле.
    private func rollBack(_ updated: DisplayProfile, to original: DisplayProfile, putScreensBack: Bool, timeout: Duration) async -> Bool {
        do {
            try await store.replace(original, expecting: updated)
        } catch {
            return false
        }
        let document = await store.current()
        if putScreensBack, !isStopped {
            let diff = DisplayDiff.compare(snapshot: await probe.snapshot(), profile: original)
            if !diff.isEmpty, diff.missing.isEmpty {
                _ = await applyDocumentAndWait(document, timeout: timeout)
                return true
            }
        }
        // Экраны и так как были (или их нет): стабилизатор лишь получает прежний документ и, если подбор изменился, оценивает набор заново.
        await reloadDocument()
        return true
    }

    static func failure(of end: DisplayLayerStatus) -> ApplyFailure? {
        if case .failed(let failure) = end { return failure }
        return nil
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

    static func doneFields(_ report: ModeChangeReport) -> [String: LogValue] {
        var fields: [String: LogValue] = ["slots": .string(report.slot.rawValue), "elapsed_ms": .int(report.elapsedMs)]
        if let from = report.from { fields["from"] = .string(size(from)) }
        if let to = report.to { fields["to"] = .string(size(to)) }
        if report.rolledBack { fields["rolled_back"] = .bool(true) }
        // Была ли запись в систему — у всего, что дошло до применения (у отказа до записи её нет по определению).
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
        case .noArrangement(let why): ["refusal": "no_arrangement", "reason": .string(why)]
        case .store: ["refusal": "store"]
        }
    }

    /// Почему расстановка с новым размером не вышла — словами.
    static func text(_ failure: ModeRelayout.Failure) -> String {
        switch failure {
        case .unknownSlot: "такого места нет в раскладке"
        case .invalidLayout(let why): "запомненная раскладка недопустима: \(why)"
        case .noArrangement(let why): why
        }
    }
}
