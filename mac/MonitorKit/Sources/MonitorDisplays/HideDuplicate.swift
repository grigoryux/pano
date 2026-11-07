import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// «Спрятать» второй вход монитора (и обратное — «Показать»): только по нажатию владельца. Второй вход (`Duplicates.swift`) становится
// видеоповтором оригинала насовсем; решение запоминается, и после сна PANO прячет его сама в цикле применения.
//
// Порядок (по образцу смены разрешения, `ModeChange.swift`):
//  1. отказы — ДО любой записи: слой остановлен, идёт проверка мониторов, смена разрешения, другое «Спрятать» или «Применить сейчас»,
//     экраны собираются или пишутся («ещё меняются»), экраны спят, файл раскладок только для чтения, второго входа или оригинала нет
//     на рабочем столе (или их двое);
//  2. стабилизатор стоит (`beginModePause`): колбэки от нашей же записи сбор не запускают, слой окон замирает сразу;
//  3. ОДНА транзакция, только повтор, насовсем. Положения не трогаются: второй вход касается левой панели одним углом, и названное
//     положение остальных сделало бы план недопустимым;
//  4. итог — по факту: второй вход стал повтором оригинала (панель DisplayLink может пересоздать себя — смотрим до `hideSettle`, вся
//     операция — не дольше `hideBudget`);
//  5. решение записывается ТОЛЬКО при удаче: не спрятался к сроку, система отказала, экраны уснули — ничего не запомнено, и окно
//     спросит снова;
//  6. стабилизатор оживает и сразу, без тишины, сверяет набор (`endModePause`): спрятанный второй вход в набор уже не входит.
// Уже спрятан (повтор оригинала есть) — записи нет, только решение.
// ═══════════════════════════════════════════════════════════════════════════════

/// Почему «Спрятать» («Показать») не начали — до любой записи.
public enum HideRefusal: Sendable, Equatable {
    case stopped
    /// Идёт проверка мониторов.
    case writeCheck
    /// Идёт смена разрешения, другое «Спрятать» или «Применить сейчас».
    case busy
    /// Экраны ещё меняются: набор собирается или раскладка пишется.
    case settling
    /// Экраны спят.
    case asleep
    /// Файл раскладок записан более новой версией: решение не записать.
    case readOnly
    /// Второго входа или оригинала нет на рабочем столе (или их двое — кто есть кто, не понять).
    case displaysGone

    /// Строка отказа слоя (`ApplyFailure.precondition`) для других действий, пока идёт «Спрятать» («Показать»): окно переводит её словами.
    public static let busyReason = "идёт работа со вторым входом"
}

/// Чем кончилось «Спрятать» («Показать»).
public struct HideReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// Второй вход стал видеоповтором оригинала, решение «прятать» запомнено.
        case hidden
        /// Он и так повтор оригинала: записи не было, решение запомнено.
        case alreadyHidden
        /// «Показать»: повтор снят, второй вход снова свой экран; решение «не прятать» запомнено.
        case shown
        /// Повтора и так нет: записи не было, решение «не прятать» запомнено.
        case alreadyShown
        /// Не начали (до любой записи).
        case refused(HideRefusal)
        /// Система отказала на записи (`cg(step: "mirror:…")`): ничего не записано и не запомнено.
        case failed(ApplyFailure)
        /// Запись принята, а повтора к сроку нет (или он не снялся): решение не запомнено.
        case notApplied
        /// Спрятала (показала), но файл раскладок не записался: решение не запомнено.
        case notRemembered(LayoutStore.StoreError)
        /// Экраны уснули посреди: решение не запомнено.
        case asleep
    }

    public var outcome: Outcome
    /// «Показать» (снять повтор), а не «Спрятать».
    public var show: Bool
    /// Система приняла запись повтора.
    public var wrote: Bool
    public var elapsedMs: Int

    public init(outcome: Outcome, show: Bool = false, wrote: Bool = false, elapsedMs: Int = 0) {
        self.outcome = outcome
        self.show = show
        self.wrote = wrote
        self.elapsedMs = elapsedMs
    }
}

extension DisplayCoordinator {
    /// «Спрятать»: второй вход `duplicate` — видеоповтор оригинала `original` насовсем (порядок — в шапке файла).
    public func hideDuplicate(_ duplicate: DisplayKey, of original: DisplayKey) async -> HideReport {
        await changeDuplicate(duplicate, of: original, show: false)
    }

    /// «Показать»: снять повтор со второго входа и запомнить «не прятать».
    public func showDuplicate(_ duplicate: DisplayKey, of original: DisplayKey) async -> HideReport {
        await changeDuplicate(duplicate, of: original, show: true)
    }

    /// Можно ли начать сейчас. `own` — проверка изнутри уже начатого (его собственный флаг не в счёт).
    func hideRefusal(own: Bool = false) -> HideRefusal? {
        if isStopped { return .stopped }
        if checking || checkPlanning { return .writeCheck }
        if modeChanging || (hidingDuplicate && !own) || applyRequested { return .busy }
        switch state.phase {
        case .collecting, .planningModes, .applying, .verifying: return .settling
        case .suspended: return .asleep
        case .idle, .watching, .degraded: return nil
        }
    }

    private func changeDuplicate(_ duplicate: DisplayKey, of original: DisplayKey, show: Bool) async -> HideReport {
        let started = clock.now
        var report = HideReport(outcome: .refused(.stopped), show: show)
        func finish(_ outcome: HideReport.Outcome) -> HideReport {
            report.outcome = outcome
            let elapsed = started.duration(to: clock.now)
            report.elapsedMs = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            sink.record(LogEvent("display.hide", HideLog.fields(report), at: wallTime()))
            return report
        }
        if let refusal = hideRefusal() { return finish(.refused(refusal)) }
        hidingDuplicate = true
        defer { hidingDuplicate = false }

        // 1. Что стоит сейчас и что в файле. Пока читали, экраны могли начать меняться — состояние проверяется ещё раз.
        let snapshot = await probe.snapshot()
        let document = await store.current()
        if let refusal = hideRefusal(own: true) { return finish(.refused(refusal)) }
        guard !document.isReadOnly else { return finish(.refused(.readOnly)) }
        let decision = DuplicateDecision(duplicate: duplicate, original: original, hide: !show, decidedAt: wallTime())
        let originals = snapshot.active.filter { $0.key == original }
        guard duplicate != original, originals.count == 1, let master = originals.first else { return finish(.refused(.displaysGone)) }
        let masterSlot = IdentityResolver.resolve(snapshot: snapshot, assignments: document.assignments, overrides: document.overrides)
            .first { $0.runtimeID == master.runtimeID }?.slot

        let step: MirrorStep
        if show {
            // Повтора нет — снимать нечего: только решение.
            guard let mirror = DuplicateHides.mirror(of: decision, in: snapshot) else {
                return finish(await rememberOnly(decision, as: .alreadyShown))
            }
            step = MirrorStep(runtimeID: mirror.runtimeID, masterID: nil, masterSlot: masterSlot)
        } else {
            if DuplicateHides.isHidden(decision, in: snapshot) { return finish(await rememberOnly(decision, as: .alreadyHidden)) }
            let copies = snapshot.active.filter { $0.key == duplicate }
            guard copies.count == 1, let copy = copies.first else { return finish(.refused(.displaysGone)) }
            step = MirrorStep(runtimeID: copy.runtimeID, masterID: master.runtimeID, masterSlot: masterSlot)
        }

        // 2–4. Стабилизатор стоит; одна транзакция — только повтор, насовсем; итог по факту.
        beginModePause()
        let plan = ApplyPlan(
            profileID: UUID(), fingerprint: DisplaySetFingerprint.make(for: snapshot.displays), modeSteps: [], originSteps: [],
            parkedExtras: [], option: .permanently, isComplete: true, mirrorSteps: [step])
        var outcome: HideReport.Outcome
        switch await applier.commit(plan) {
        case .failure(let failure):
            outcome = .failed(failure)
        case .success:
            report.wrote = true
            // Запись владельца — в счёт предохранителя автоматики, как у смены разрешения.
            state.applyTimes.append(startInstant.duration(to: clock.now))
            outcome = await settleDuplicate(decision, show: show, started: started)
        }
        // 5. Решение — только при удаче.
        if outcome == .hidden || outcome == .shown {
            do {
                try await store.setDuplicateDecision(decision)
            } catch {
                outcome = .notRemembered(error as? LayoutStore.StoreError ?? .io(String(describing: error)))
            }
        }
        // 6. Стабилизатор сверяет набор сразу (уснули за это время — узнаёт о сне).
        endModePause(snapshot: await probe.snapshot(), document: await store.current(), changed: 0)
        return finish(outcome)
    }

    /// Записи в экраны нет: только решение — и стабилизатор получает документ.
    private func rememberOnly(_ decision: DuplicateDecision, as outcome: HideReport.Outcome) async -> HideReport.Outcome {
        do {
            try await store.setDuplicateDecision(decision)
        } catch {
            return .notRemembered(error as? LayoutStore.StoreError ?? .io(String(describing: error)))
        }
        await reloadDocument()
        return outcome
    }

    /// Ждёт по факту, пока второй вход станет повтором оригинала (`show` — пока снова станет своим экраном): до `hideSettle`, но в
    /// пределах `hideBudget` от начала.
    private func settleDuplicate(_ decision: DuplicateDecision, show: Bool, started: C.Instant) async -> HideReport.Outcome {
        let end = min(clock.now.advanced(by: config.hideSettle), started.advanced(by: config.hideBudget))
        while true {
            if asleepDuringModePause { return .asleep }
            let snapshot = await probe.snapshot()
            let hidden = DuplicateHides.isHidden(decision, in: snapshot)
            if show, !hidden, DuplicateHides.isShown(decision, in: snapshot) { return .shown }
            if !show, hidden { return .hidden }
            guard clock.now < end, await pauseForDuplicate(config.pollInterval) else { return asleepDuringModePause ? .asleep : .notApplied }
        }
    }

    /// Пауза по часам координатора; `false` — прервана (остановка, отмена).
    private func pauseForDuplicate(_ duration: Duration) async -> Bool {
        do { try await clock.sleep(for: duration) } catch { return false }
        return !isStopped
    }
}

/// Поля журнала о «Спрятать» («Показать»): короткие метки и числа, без имён мониторов (только места в метке шага).
enum HideLog {
    static func fields(_ report: HideReport) -> [String: LogValue] {
        var fields: [String: LogValue] = [
            "action": .string(report.show ? "show" : "hide"), "auto": .bool(false), "elapsed_ms": .int(report.elapsedMs),
        ]
        switch report.outcome {
        case .refused(let refusal):
            fields["outcome"] = .string("refused")
            fields["refusal"] = .string(label(refusal))
            return fields
        case .hidden: fields["outcome"] = .string("hidden")
        case .alreadyHidden: fields["outcome"] = .string("already_hidden")
        case .shown: fields["outcome"] = .string("shown")
        case .alreadyShown: fields["outcome"] = .string("already_shown")
        case .notApplied: fields["outcome"] = .string("not_applied")
        case .asleep: fields["outcome"] = .string("asleep")
        case .failed(let failure):
            fields.merge(ApplyFailureLog.fields(failure)) { current, _ in current }
            fields["outcome"] = .string("failed")
        case .notRemembered(let error):
            fields["outcome"] = .string("not_remembered")
            fields["error"] = .string(ModeChangeLog.storeLabel(error))
        }
        fields["wrote"] = .bool(report.wrote)
        return fields
    }

    static func label(_ refusal: HideRefusal) -> String {
        switch refusal {
        case .stopped: "stopped"
        case .writeCheck: "write_check"
        case .busy: "busy"
        case .settling: "settling"
        case .asleep: "asleep"
        case .readOnly: "read_only"
        case .displaysGone: "displays_gone"
        }
    }
}
