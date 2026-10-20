import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Проверка записи: узнаёт на деле то, что нельзя узнать из тестов, — держится ли запись раскладки на ЭТИХ панелях
// (в том числе на панели DisplayLink, которая для системы виртуальная). Владелец жмёт одну кнопку: программа сдвигает
// экраны на сеанс (до выхода из системы, постоянная раскладка системы не трогается), через 1,5 с смотрит, держится ли
// сдвиг, ждёт заданное время и возвращает всё назад. Если система не принимает запись или сама отменяет её, это видно
// в отчёте, а не по тому, что «не сработало».
// ═══════════════════════════════════════════════════════════════════════════════

public enum WriteCheckKind: Sendable, Equatable {
    /// Поменять двух соседей местами (для панелей одного размера, напрямую подключённых).
    case swap(SlotID, SlotID)
    /// Сдвинуть экран по вертикали на `dy` точек (для панели DisplayLink: заодно видно, не пересоздаёт ли она себя).
    case nudge(SlotID, dy: Int)
}

public struct WriteCheckReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// Запись принята и удержалась; возврат сработал.
        case works
        /// Запись принята системой без ошибки, но положения не изменились.
        case notApplied(String)
        /// Положения изменились, но система вернула своё до проверки.
        case overriddenBySystem
        /// Система отказала на записи.
        case failed(ApplyFailure)
        /// Вернуть экраны назад не удалось: перетащите их вручную в «Системных настройках → Мониторы» или выйдите из системы
        /// (запись была только на сеанс).
        case revertFailed(ApplyFailure)
    }

    public var kind: WriteCheckKind
    public var outcome: Outcome
    /// После записи у какого-то экрана сменился номер в системе (панель DisplayLink пересоздана).
    public var runtimeIDsChanged: Bool
    public var elapsedMs: Int

    public init(kind: WriteCheckKind, outcome: Outcome, runtimeIDsChanged: Bool, elapsedMs: Int) {
        self.kind = kind
        self.outcome = outcome
        self.runtimeIDsChanged = runtimeIDsChanged
        self.elapsedMs = elapsedMs
    }
}

public enum WriteCheckPlanner {
    /// Строит два плана: сдвиг и возврат. Оба на сеанс. nil-ошибка — расстановка недопустима или нет нужных экранов.
    public static func plan(
        kind: WriteCheckKind,
        snapshot: DisplaySnapshot,
        assignments: [SlotAssignment],
        overrides: [DisplayOverride] = []
    ) -> Result<(forward: ApplyPlan, back: ApplyPlan), ApplyFailure> {
        let active = snapshot.active
        let resolutions = IdentityResolver.resolve(displays: active, assignments: assignments, overrides: overrides)
        func display(for slot: SlotID) -> ObservedDisplay? {
            guard let resolution = resolutions.first(where: { $0.slot == slot }) else { return nil }
            return active.first { $0.runtimeID == resolution.runtimeID }
        }

        var targets: [UInt32: CGPoint] = [:]
        switch kind {
        case .swap(let first, let second):
            guard let a = display(for: first), let b = display(for: second) else {
                return .failure(.precondition("нет экранов «\(first)» и «\(second)» среди активных"))
            }
            targets[a.runtimeID] = b.bounds.origin
            targets[b.runtimeID] = a.bounds.origin
        case .nudge(let slot, let dy):
            guard let a = display(for: slot) else { return .failure(.precondition("нет экрана «\(slot)» среди активных")) }
            targets[a.runtimeID] = CGPoint(x: a.bounds.origin.x, y: a.bounds.origin.y + CGFloat(dy))
        }

        var rects: [UInt32: CGRect] = [:]
        for display in active {
            rects[display.runtimeID] = CGRect(origin: targets[display.runtimeID] ?? display.bounds.origin, size: display.bounds.size)
        }
        if let problem = Arrangement.validate(rects) { return .failure(.planInvalid(problem)) }

        func steps(_ pick: (ObservedDisplay) -> (from: CGPoint, to: CGPoint)) -> [OriginStep] {
            active.map { display in
                let pair = pick(display)
                let slot = resolutions.first { $0.runtimeID == display.runtimeID }?.slot
                return OriginStep(runtimeID: display.runtimeID, slot: slot, from: pair.from, to: pair.to)
            }.sorted { $0.runtimeID < $1.runtimeID }
        }
        let forward = ApplyPlan(
            profileID: UUID(), fingerprint: DisplaySetFingerprint.make(for: active), modeSteps: [],
            originSteps: steps { ($0.bounds.origin, targets[$0.runtimeID] ?? $0.bounds.origin) },
            parkedExtras: [], option: .forSession, isComplete: true)
        let back = ApplyPlan(
            profileID: UUID(), fingerprint: forward.fingerprint, modeSteps: [],
            originSteps: steps { (targets[$0.runtimeID] ?? $0.bounds.origin, $0.bounds.origin) },
            parkedExtras: [], option: .forSession, isComplete: true)
        return .success((forward, back))
    }

    /// План возврата: поставить экраны текущего снимка туда, где они стояли в исходном (по ключу и номеру, а не по номеру
    /// в системе: пересозданная панель DisplayLink получила новый номер). Экрана нет в исходном — остаётся где стоит.
    static func restorePlan(from current: DisplaySnapshot, to original: DisplaySnapshot) -> ApplyPlan {
        let originalOrdinals = Ordinals.assign(original.active)
        var originalOrigin: [String: CGPoint] = [:]
        for display in original.active {
            originalOrigin["\(display.key)#\(originalOrdinals[display.runtimeID] ?? 0)"] = display.bounds.origin
        }
        let currentOrdinals = Ordinals.assign(current.active)
        let steps = current.active.map { display -> OriginStep in
            let token = "\(display.key)#\(currentOrdinals[display.runtimeID] ?? 0)"
            return OriginStep(runtimeID: display.runtimeID, slot: nil, from: display.bounds.origin, to: originalOrigin[token] ?? display.bounds.origin)
        }.sorted { $0.runtimeID < $1.runtimeID }
        return ApplyPlan(
            profileID: UUID(), fingerprint: DisplaySetFingerprint.make(for: current.active), modeSteps: [],
            originSteps: steps, parkedExtras: [], option: .forSession, isComplete: true)
    }

    /// Положения экранов снимка совпадают с целями плана (по номерам экранов; пересозданный экран — не совпадает).
    static func matches(_ snapshot: DisplaySnapshot, target plan: ApplyPlan) -> Bool {
        plan.originSteps.allSatisfy { step in
            guard let display = snapshot.active.first(where: { $0.runtimeID == step.runtimeID }) else { return false }
            return abs(display.bounds.origin.x - step.to.x) <= 0.5 && abs(display.bounds.origin.y - step.to.y) <= 0.5
        }
    }
}

extension DisplayCoordinator {
    /// Проверка записи (см. выше). Пока она идёт, колбэки системы игнорируются, чтобы наши же сдвиги не запустили сбор и
    /// применение; после — набор перечитывается. Всегда пытается вернуть экраны назад, даже если сдвиг не удержался.
    public func runWriteCheck(_ kind: WriteCheckKind, hold: Duration = .seconds(20)) async -> WriteCheckReport {
        guard !checking else {
            return WriteCheckReport(kind: kind, outcome: .failed(.precondition("проверка уже идёт")), runtimeIDsChanged: false, elapsedMs: 0)
        }
        beginCheckPause()
        let started = clock.now
        func elapsedMs() -> Int {
            let d = started.duration(to: clock.now)
            return Int(d.components.seconds * 1_000 + d.components.attoseconds / 1_000_000_000_000_000)
        }

        let before = await probe.snapshot()
        let document = await store.current()
        let forward: ApplyPlan
        switch WriteCheckPlanner.plan(kind: kind, snapshot: before, assignments: document.assignments, overrides: document.overrides) {
        case .failure(let failure):
            return finishWriteCheck(WriteCheckReport(kind: kind, outcome: .failed(failure), runtimeIDsChanged: false, elapsedMs: elapsedMs()))
        case .success(let plans):
            forward = plans.forward
        }
        sink.record(LogEvent("write_check.start", ["kind": .string(String(describing: kind)), "hold_s": .int(Int(hold.components.seconds))], at: wallTime()))

        if case .failure(let failure) = await applier.commit(forward) {
            return finishWriteCheck(WriteCheckReport(kind: kind, outcome: .failed(failure), runtimeIDsChanged: false, elapsedMs: elapsedMs()))
        }
        try? await clock.sleep(for: config.verifyDelay)
        let during = await probe.snapshot()
        let idsChanged = Set(during.active.map(\.runtimeID)) != Set(before.active.map(\.runtimeID))
        var outcome: WriteCheckReport.Outcome
        if WriteCheckPlanner.matches(during, target: forward) {
            outcome = .works
            try? await clock.sleep(for: hold)
        } else if !WriteCheckPlanner.restorePlan(from: during, to: before).changesAnything {
            outcome = .overriddenBySystem
        } else {
            outcome = .notApplied(idsChanged ? "панель пересоздана: номера экранов сменились" : "положения не совпали с запрошенными")
        }

        // Возврат: по свежему снимку и по ключам экранов, а не по номерам (пересозданная панель получает новый номер).
        let current = await probe.snapshot()
        let restore = WriteCheckPlanner.restorePlan(from: current, to: before)
        if restore.changesAnything {
            if case .failure(let failure) = await applier.commit(restore) {
                outcome = .revertFailed(failure)
            } else {
                try? await clock.sleep(for: config.verifyDelay)
                let after = await probe.snapshot()
                if WriteCheckPlanner.restorePlan(from: after, to: before).changesAnything {
                    outcome = .revertFailed(.mismatch("после возврата положения не такие, как были"))
                }
            }
        }
        return finishWriteCheck(WriteCheckReport(kind: kind, outcome: outcome, runtimeIDsChanged: idsChanged, elapsedMs: elapsedMs()))
    }

    private func finishWriteCheck(_ report: WriteCheckReport) -> WriteCheckReport {
        sink.record(LogEvent("write_check.done", [
            "outcome": .string(String(describing: report.outcome)), "ids_changed": .bool(report.runtimeIDsChanged),
            "elapsed_ms": .int(report.elapsedMs),
        ], at: wallTime()))
        endCheckPause()  // набор мог измениться, пока колбэки игнорировались: оценить заново
        return report
    }
}
