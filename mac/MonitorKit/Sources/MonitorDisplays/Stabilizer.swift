import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Стабилизатор: решает, КОГДА набор экранов собрался и устоялся, и что с ним делать. Чистая функция
// `reduce(состояние, событие, время) → [действия]`: ни часов, ни системы, ни потоков — поэтому каждый сценарий
// (пробуждение из гибернации, DisplayLink догоняет через минуту, система возвращает своё) проверяется мгновенно.
//
// Главные решения (по замерам 19.10 и плану):
//  • Ждём ПОЛНЫЙ набор, а не просто «тишину N секунд»: колбэки молчат секундами, пока экраны ещё собираются.
//  • Первый же колбэк = `.unstable` без задержки: слой окон замораживает снимки, пока система не сгребла окна.
//  • Меньший профиль применим, но если больший ещё ждёт недостающий экран, подождём (до 45 с).
//  • Применение: одна транзакция, проверка через 1,5 с, один повтор; второй откат = «macOS вернула своё».
//  • Предохранители: не больше 4 применений за 5 минут; помехи сразу после нашей фиксации удлиняют тишину 3/6/12/30 с.
// ═══════════════════════════════════════════════════════════════════════════════

public struct StabilizerConfig: Sendable, Equatable {
    public var pollInterval: Duration = .milliseconds(500)
    /// Тишина, после которой набор считается устоявшимся. Растёт с каждой «помехой» (колбэк сразу после нашей фиксации).
    public var quietLevels: [Duration] = [.seconds(3), .seconds(6), .seconds(12), .seconds(30)]
    /// После пробуждения тишина не меньше этого: колбэки молчали до 7,5 с, пока экраны собирались (замер 19.10).
    public var quietAfterWake: Duration = .seconds(6)
    /// Набор неизвестен (нет такого профиля): ждать столько и признать «неизвестным».
    public var unknownSetTimeout: Duration = .seconds(10)
    /// Профиль подходит не полностью: ждать недостающие экраны столько.
    public var partialTimeout: Duration = .seconds(45)
    /// Пауза после применения до проверки.
    public var verifyDelay: Duration = .milliseconds(1500)
    /// Сколько после фиксации следим, не вернула ли система своё.
    public var watchWindow: Duration = .seconds(10)
    public var maxAppliesPerWindow = 4
    public var applyRateWindow: Duration = .seconds(300)
    /// Колбэк в течение этого времени после фиксации — «помеха».
    public var disturbanceWindow: Duration = .seconds(10)
    /// Как часто смотрим набор, пока он «деградировал» (колбэки могут молчать, а экран прийти).
    public var degradedPollInterval: Duration = .seconds(5)
    /// Смена разрешения записана, а экран ещё не такой, как выбрано (панель DisplayLink может пересоздать себя и принять режим не сразу;
    /// после гибернации экраны приходили за 11–12 с): сколько ещё смотрим по факту, прежде чем сказать «не приняла» и вернуть как было.
    public var modeSettle: Duration = .seconds(15)
    /// Панель за время смены пересоздалась и приняла режим: через столько проверить ещё раз, не вернула ли прежний.
    public var modeRecheck: Duration = .seconds(3)
    /// Вся смена разрешения целиком — не дольше (выход из программы ждёт её до 50 с, помощник перезапуска — 60 с).
    public var modeChangeBudget: Duration = .seconds(35)
    /// «Спрятать» («Показать») второй вход записан, а повтора ещё нет (панель DisplayLink может пересоздать себя): сколько смотрим по
    /// факту, прежде чем сказать «macOS не спрятала».
    public var hideSettle: Duration = .seconds(15)
    /// Всё «Спрятать» («Показать») целиком — не дольше.
    public var hideBudget: Duration = .seconds(20)

    public init() {}
}

/// Состояние для интерфейса: что сейчас происходит с экранами. Числа и причины — без имён приложений.
public enum DisplayLayerStatus: Sendable, Equatable {
    case idle
    /// «Ждём экраны 3 из 4 · 7 с»: `since` — когда началось ожидание.
    case assembling(have: Int, want: Int, since: Date)
    /// Набор полон, ждём, пока устоится.
    case settling
    case applying
    /// Раскладка применена и подтверждена; `changed` — сколько экранов сдвинуто или переключено.
    case applied(changed: Int)
    case alreadyCorrect
    /// Автоприменение выключено: показано, что было бы сделано.
    case shadow(wouldChange: Int)
    /// Набор неизвестен: профиля для него нет («Сохранить»).
    case noProfile
    /// Ждали недостающие экраны, не дождались (слушаем дальше).
    case partial(have: Int, want: Int)
    case failed(ApplyFailure)
    case suspended
}

extension DisplayLayerStatus {
    /// Цикл сбора и применения дошёл до конца: дальше слой ждёт новых событий. Промежуточные состояния («ждём», «применяю») — нет.
    public var endsCycle: Bool {
        switch self {
        case .applied, .alreadyCorrect, .shadow, .noProfile, .partial, .failed, .suspended: true
        case .idle, .assembling, .settling, .applying: false
        }
    }
}

public enum StabilizerTimer: Sendable, Hashable {
    case poll
    case verify
    case watchEnd
}

public enum StabilizerEvent: Sendable {
    case hint(DisplayHint)
    case probed(DisplaySnapshot)
    case modesProbed([UInt32: [ModeSpec]])
    case timerFired(StabilizerTimer)
    case applyFinished(Result<Void, ApplyFailure>)
    case autoApplyChanged(Bool)
    case documentChanged(LayoutDocument)
    /// Запуск программы: оценить нынешний набор, как если бы пришёл колбэк.
    case started
    /// «Применить сейчас» по просьбе владельца (даже при выключенном автоприменении).
    case applyNowRequested
    /// Смена разрешения владельцем кончилась (стабилизатор стоял, пока она писала): сверить набор `snapshot` с раскладкой сразу,
    /// без тишины — экраны смена уже проверила по факту. `changed` — сколько экранов она поменяла (0 — не поменяла: откат, отказ):
    /// стоят как в раскладке и были перемены — «применено», как у «Применить сейчас».
    case ownerChangeFinished(DisplaySnapshot, changed: Int)
    /// Владелец не дождался итога (вышел срок, остановка, проверка записи): просьба снимается, цикл дальше идёт как обычно, то есть
    /// при выключенном автоприменении ничего не записывает. Окно уже сказало «не дождалась» — запись «потом сама» противоречила бы ему.
    case applyNowWithdrawn
}

public enum StabilizerEffect: Sendable, Equatable {
    case probe
    case probeModes([UInt32])
    case schedule(StabilizerTimer, after: Duration)
    case cancel(StabilizerTimer)
    case apply(ApplyPlan)
    case publish(DisplayPhase)
    case status(DisplayLayerStatus)
    case log(LogEvent)
}

public struct StabilizerState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case collecting
        case planningModes
        case applying
        case verifying
        case watching
        case degraded
        case suspended
    }

    public var phase: Phase = .idle
    public var document = LayoutDocument()
    public var autoApply = false
    /// Владелец нажал «Применить сейчас»: этот цикл (с повторами) применяет даже при выключенном автоприменении. Снимается
    /// в конце цикла — подтверждением или отказом; забытый флаг заставил бы потом применять сам, в обход режима тени.
    public var forceApply = false
    public var snapshot: DisplaySnapshot?
    public var epoch = 0
    public var collectingSince: Duration = .zero
    public var collectingSinceWall = Date(timeIntervalSince1970: 0)
    public var lastChangeAt: Duration = .zero
    public var lastSignature: String?
    public var wakeDriven = false
    public var unstablePublished = false
    public var disturbances = 0
    public var lastDisturbanceAt: Duration?
    public var lastVerifiedAt: Duration?
    /// Последнее подтверждение — итог нажатия владельца («Применить сейчас», смена разрешения): колбэки сразу после него — эхо наших
    /// же записей (панель DisplayLink пересоздаётся), а не помеха системы, и пауза перед записью из-за них не растёт.
    public var lastVerifiedByOwner = false
    /// Идущий цикл начат нажатием владельца.
    public var ownerCycle = false
    public var applyTimes: [Duration] = []
    public var activeProfile: DisplayProfile?
    /// Сколько раз в этом цикле применяли (0 — ещё нет; повтор — 2-я попытка).
    public var attempt = 0
    public var lastApplyChanged = 0
    public var status: DisplayLayerStatus = .idle
    /// Спрятать второй вход в этом цикле не вышло (macOS отказала на шаге повтора или приняла запись, но не спрятала): до следующего
    /// сбора набора не прячем — положения мониторов ставятся и без этого, а неудача повтора не считается «macOS вернула своё».
    public var hidesSuppressed = false

    public init() {}
}

public enum Stabilizer {
    public static func reduce(
        _ state: inout StabilizerState,
        _ event: StabilizerEvent,
        now: Duration,
        wall: Date,
        config: StabilizerConfig = StabilizerConfig()
    ) -> [StabilizerEffect] {
        var context = Context(state: state, now: now, wall: wall, config: config)
        switch event {
        case .started:
            context.beginCollecting()
        case .hint(let hint):
            context.handle(hint)
        case .probed(let snapshot):
            context.state.snapshot = snapshot
            switch context.state.phase {
            case .collecting: context.collectingStep(snapshot)
            case .verifying: context.verifyStep(snapshot)
            case .degraded: context.degradedStep(snapshot)
            default: break
            }
        case .modesProbed(let modes):
            if context.state.phase == .planningModes, let profile = context.state.activeProfile {
                context.plan(profile, modes: modes)
            }
        case .timerFired(let timer):
            context.fire(timer)
        case .applyFinished(let result):
            context.applyFinished(result)
        case .autoApplyChanged(let on):
            context.state.autoApply = on
            // Включили автовосстановление, пока экраны стоят не так, как сохранено (режим тени): применяем сразу, а не ждём нового
            // колбэка — владелец только что видел «стоят не так» и включил переключатель, чтобы это исправилось.
            if on, case .shadow = context.state.status, context.state.phase == .watching || context.state.phase == .idle,
               let snapshot = context.state.snapshot {
                context.reevaluate(snapshot)
            }
        case .documentChanged(let document):
            let before = context.state.document
            context.state.document = document
            // Файл более новой версии не пишется, а значит выключить в нём автоприменение нельзя: по чужой схеме не применяем вовсе.
            context.state.autoApply = document.autoApply && !document.isReadOnly
            switch context.state.phase {
            case .degraded, .watching, .idle:
                // Раскладку для набора сохранили, обновили или удалили: если подбор профиля изменился, оцениваем нынешний набор
                // заново, не дожидаясь нового колбэка (иначе после удаления окно так и говорило бы «всё на месте», а после сохранения
                // для неполного набора слой ещё 45 секунд ждал бы недостающий экран). Набор не менялся — снимок свежий (в «не
                // удалось» слой опрашивает его раз в 5 с), ждать тишины незачем. Снимка нет — собираем набор с начала.
                if let snapshot = context.state.snapshot {
                    if Self.matchKey(snapshot, before) != Self.matchKey(snapshot, document) { context.reevaluate(snapshot) }
                } else if context.state.phase == .degraded {
                    context.beginCollecting()
                }
            default:
                break
            }
        case .applyNowRequested:
            context.state.forceApply = true
            if context.state.phase != .applying && context.state.phase != .verifying {
                context.state.phase = .idle
                context.beginCollecting(byOwner: true)
            }
        case .applyNowWithdrawn:
            context.state.forceApply = false
        case .ownerChangeFinished(let snapshot, let changed):
            context.state.snapshot = snapshot
            context.state.phase = .idle
            context.state.ownerCycle = true
            let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: context.state.document)
            if changed > 0, let profile = candidates.complete, candidates.partial == nil,
               DisplayDiff.compare(snapshot: snapshot, profile: profile, hides: Self.pendingHides(context.state, snapshot)).isEmpty {
                context.state.activeProfile = profile
                context.state.lastApplyChanged = changed
                context.finishVerified(snapshot: snapshot, status: .applied(changed: changed), changed: changed, kind: "applied")
            } else {
                context.reevaluate(snapshot)
            }
        }
        state = context.state
        return context.effects
    }

    /// Что подбор профиля говорит о наборе: какой профиль, с какими положениями, чего не хватает. Время сохранения не входит:
    /// повторное сохранение той же раскладки подбор не меняет.
    struct MatchKey: Equatable {
        var kind: Int
        var fingerprint: String
        var layouts: [SlotLayout]
        var missing: [DisplayKey]
    }

    /// Вторые входы, которые надо спрятать в этом цикле: решение владельца «прятать», второй вход и оригинал на рабочем столе. Не вышло в
    /// этом цикле (`hidesSuppressed`) — пусто до следующего сбора.
    static func pendingHides(_ state: StabilizerState, _ snapshot: DisplaySnapshot) -> [MirrorStep] {
        guard !state.hidesSuppressed else { return [] }
        return DuplicateHides.pending(
            snapshot: snapshot, decisions: state.document.duplicates, assignments: state.document.assignments,
            overrides: state.document.overrides)
    }

    static func matchKey(_ snapshot: DisplaySnapshot, _ document: LayoutDocument) -> MatchKey {
        switch ProfileMatcher.match(snapshot: snapshot, document: document) {
        case .complete(let profile):
            MatchKey(kind: 1, fingerprint: profile.fingerprint, layouts: profile.layouts.sorted { $0.slot < $1.slot }, missing: [])
        case .partial(let partial):
            MatchKey(kind: 2, fingerprint: partial.profile.fingerprint, layouts: partial.profile.layouts.sorted { $0.slot < $1.slot }, missing: partial.missing)
        case .unknown: MatchKey(kind: 0, fingerprint: "", layouts: [], missing: [])
        }
    }

    /// Рабочая область одного шага: копия состояния и накопленные действия.
    struct Context {
        var state: StabilizerState
        let now: Duration
        let wall: Date
        let config: StabilizerConfig
        var effects: [StabilizerEffect] = []

        init(state: StabilizerState, now: Duration, wall: Date, config: StabilizerConfig) {
            self.state = state
            self.now = now
            self.wall = wall
            self.config = config
        }

        // MARK: Вспомогательное

        mutating func setStatus(_ status: DisplayLayerStatus) {
            guard status != state.status else { return }
            state.status = status
            effects.append(.status(status))
        }

        func log(_ kind: String, _ fields: [String: LogValue] = [:]) -> StabilizerEffect {
            .log(LogEvent(kind, fields, at: wall))
        }

        var quietNeeded: Duration {
            let index = min(state.disturbances, config.quietLevels.count - 1)
            let base = config.quietLevels[index]
            return state.wakeDriven ? max(base, config.quietAfterWake) : base
        }

        // MARK: Колбэки

        mutating func handle(_ hint: DisplayHint) {
            switch hint {
            case .power(.sleep), .power(.screensSleep):
                state.phase = .suspended
                // Просьба «применить сейчас» относилась к набору ДО сна: ожидающий уже получил «экраны уснули, повторите». Забытый флаг
                // после пробуждения записал бы раскладку без нового нажатия — в обход режима тени.
                state.forceApply = false
                effects += [.cancel(.poll), .cancel(.verify), .cancel(.watchEnd)]
                setStatus(.suspended)
            case .power(.wake), .power(.screensWake):
                state.wakeDriven = true
                beginCollecting()
            case .reconfigure:
                switch state.phase {
                case .applying, .verifying, .planningModes, .suspended:
                    // Колбэки от нашей же транзакции (или во сне): ничего не значат, проверка всё перечитает.
                    break
                case .collecting:
                    state.lastChangeAt = now
                default:
                    beginCollecting()
                }
            }
        }

        /// - Parameter byOwner: сбор начат нажатием владельца («Применить сейчас», смена разрешения): это не помеха системы, и пауза перед
        ///   записью из-за него не растёт — иначе владелец, пробующий разрешения одно за другим, ждал бы 3 → 6 → 12 → 30 с.
        mutating func beginCollecting(byOwner: Bool = false) {
            if state.phase == .collecting {
                state.lastChangeAt = now
                return
            }
            if let last = state.lastDisturbanceAt, now - last > .seconds(300) { state.disturbances = 0 }
            if !byOwner, !state.lastVerifiedByOwner, let verified = state.lastVerifiedAt, now - verified <= config.disturbanceWindow {
                state.disturbances += 1
                state.lastDisturbanceAt = now
            }
            state.ownerCycle = byOwner
            state.phase = .collecting
            state.collectingSince = now
            state.collectingSinceWall = wall
            state.lastChangeAt = now
            state.lastSignature = nil
            state.attempt = 0
            // Новый сбор — новая попытка спрятать второй вход: в прошлом цикле macOS могла не спрятать его (DisplayLink ещё поднимался).
            state.hidesSuppressed = false
            if !state.unstablePublished {
                effects.append(.publish(.unstable(since: wall)))
                state.unstablePublished = true
            }
            effects += [.cancel(.watchEnd), .cancel(.verify), .probe]
            effects.append(log("coordinator.collecting", ["disturbances": .int(state.disturbances), "wake": .bool(state.wakeDriven)]))
        }

        // MARK: Таймеры

        mutating func fire(_ timer: StabilizerTimer) {
            switch timer {
            case .poll:
                if state.phase == .collecting || state.phase == .degraded { effects.append(.probe) }
            case .verify:
                if state.phase == .verifying { effects.append(.probe) }
            case .watchEnd:
                if state.phase == .watching { state.phase = .idle }
            }
        }

        // MARK: Сбор набора

        /// Сколько экранов нужного профиля уже на месте и сколько нужно. Чужие экраны (телевизор, лишний выход док-станции) в счёт
        /// не идут: иначе при недостающей правой панели и лишнем телевизоре вышло бы «4 из 4».
        func presence(_ candidates: (complete: DisplayProfile?, partial: PartialMatch?), active: Int) -> (have: Int, want: Int) {
            if let partial = candidates.partial {
                let want = partial.profile.layouts.count
                return (max(0, want - partial.missing.count), want)
            }
            if let complete = candidates.complete { return (complete.layouts.count, complete.layouts.count) }
            return (active, active)
        }

        mutating func collectingStep(_ snapshot: DisplaySnapshot) {
            let signature = snapshot.signature
            if signature != state.lastSignature {
                state.lastSignature = signature
                state.lastChangeAt = now
            }
            let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: state.document)
            let (have, want) = presence(candidates, active: snapshot.active.count)
            let waited = now - state.collectingSince

            func keepWaiting(_ status: DisplayLayerStatus) {
                setStatus(status)
                effects.append(.schedule(.poll, after: config.pollInterval))
            }

            let stableFor = now - state.lastChangeAt
            guard stableFor >= quietNeeded else {
                keepWaiting(.assembling(have: have, want: want, since: state.collectingSinceWall))
                return
            }

            if let complete = candidates.complete {
                if candidates.partial != nil, waited < config.partialTimeout {
                    keepWaiting(.assembling(have: have, want: want, since: state.collectingSinceWall))
                    return
                }
                evaluate(complete, snapshot: snapshot)
            } else if candidates.partial != nil {
                if waited >= config.partialTimeout {
                    degrade("partial", status: .partial(have: have, want: want), fields: ["have": .int(have), "want": .int(want)])
                } else {
                    keepWaiting(.assembling(have: have, want: want, since: state.collectingSinceWall))
                }
            } else {
                if waited >= config.unknownSetTimeout {
                    degrade("unknown_set", status: .noProfile, fields: ["active": .int(have)])
                } else {
                    keepWaiting(.settling)
                }
            }
        }

        /// Оценка набора по уже снятому снимку, без ожидания тишины (после изменения раскладок): подходящий профиль —
        /// сверяем и при нужде применяем; нет такого — «нет раскладки» или «набор неполный».
        mutating func reevaluate(_ snapshot: DisplaySnapshot) {
            let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: state.document)
            let (have, want) = presence(candidates, active: snapshot.active.count)
            if let complete = candidates.complete {
                evaluate(complete, snapshot: snapshot)
            } else if candidates.partial != nil {
                degrade("partial", status: .partial(have: have, want: want), fields: ["have": .int(have), "want": .int(want)])
            } else {
                degrade("unknown_set", status: .noProfile, fields: ["active": .int(have)])
            }
        }

        mutating func degrade(_ reason: String, status: DisplayLayerStatus, fields: [String: LogValue] = [:]) {
            state.phase = .degraded
            state.forceApply = false
            state.ownerCycle = false
            // Цикл кончился: следующий (по новому колбэку, сохранённой раскладке, включённому переключателю) начинает с первой попытки.
            state.attempt = 0
            // Сравнивать набор «с прошлого раза» теперь надо с тем, что видели при отказе, а не с тем, что было до нашей записи: иначе
            // macOS, вернув раскладку чуть иначе (или пересоздав панель DisplayLink с новым номером), через 5 секунд начала бы новый
            // цикл записи, и слой воевал бы с системой вместо «один повтор, дальше не воюем».
            if let snapshot = state.snapshot { state.lastSignature = snapshot.signature }
            // Набор не сменился с последнего чтения; следим за ним (сам, без колбэков) медленнее.
            effects += [.cancel(.verify), .cancel(.watchEnd), .schedule(.poll, after: config.degradedPollInterval), .publish(.degraded(reason: reason))]
            state.unstablePublished = true
            setStatus(status)
            var merged = fields
            merged["reason"] = .string(reason)
            effects.append(log("coordinator.degraded", merged))
        }

        /// Пока «деградировали»: если набор сменился (колбэки молчали), начинаем заново.
        mutating func degradedStep(_ snapshot: DisplaySnapshot) {
            if snapshot.signature != state.lastSignature {
                beginCollecting()
            } else {
                effects.append(.schedule(.poll, after: config.degradedPollInterval))
            }
        }

        // MARK: Оценка и применение

        mutating func evaluate(_ profile: DisplayProfile, snapshot: DisplaySnapshot) {
            state.activeProfile = profile
            let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile, hides: Stabilizer.pendingHides(state, snapshot))
            if diff.isEmpty {
                finishVerified(snapshot: snapshot, status: .alreadyCorrect, changed: 0, kind: "already_correct")
                return
            }
            guard state.autoApply || state.forceApply else {
                // Тень сообщает и прятанье: «Вернуть» спрятало бы второй вход.
                let wouldChange = diff.entries.count + diff.hides.count
                effects.append(log("apply.shadow", [
                    "entries": .int(diff.entries.count), "missing": .int(diff.missing.count), "hides": .int(diff.hides.count),
                    "fp": .string(DisplaySetFingerprint.short(profile.fingerprint)),
                ]))
                finishVerified(snapshot: snapshot, status: .shadow(wouldChange: wouldChange), changed: wouldChange, kind: "shadow")
                return
            }
            let current = now
            let window = config.applyRateWindow
            state.applyTimes.removeAll { current - $0 > window }
            // Предохранитель — против автоматики, которая воюет с системой. Нажатие владельца (`forceApply`) им не ограничено, но его записи
            // в счёт идут: автоматика сразу после череды нажатий по-прежнему ограничена.
            if !state.forceApply, state.applyTimes.count >= config.maxAppliesPerWindow {
                degrade("rate_limited", status: .failed(.rateLimited))
                return
            }
            let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: profile)
            let needModes = bindings.compactMap { binding -> UInt32? in
                guard let display = binding.display, !binding.layout.mode.isClose(to: display.mode) else { return nil }
                return display.runtimeID
            }
            if needModes.isEmpty {
                plan(profile, modes: [:])
            } else {
                state.phase = .planningModes
                effects.append(.probeModes(needModes.sorted()))
            }
        }

        mutating func plan(_ profile: DisplayProfile, modes: [UInt32: [ModeSpec]]) {
            guard let snapshot = state.snapshot else { return }
            switch ApplyPlanner.plan(
                snapshot: snapshot, profile: profile, assignments: state.document.assignments,
                overrides: state.document.overrides, availableModes: modes, hides: Stabilizer.pendingHides(state, snapshot)
            ) {
            case .failure(let failure):
                degrade("plan_failed", status: .failed(failure), fields: ApplyFailureLog.fields(failure))
            case .success(let plan):
                guard plan.changesAnything else {
                    finishVerified(snapshot: snapshot, status: .alreadyCorrect, changed: 0, kind: "already_correct")
                    return
                }
                if !state.unstablePublished {
                    // Применение не из сбора набора (включили автовосстановление в тени, сохранили раскладку): слою окон тоже надо
                    // сказать, что экраны сейчас сдвинутся. Иначе он держит снимки открытыми, и окна едут за экранами без заморозки.
                    effects.append(.publish(.unstable(since: wall)))
                    state.unstablePublished = true
                }
                state.phase = .applying
                state.attempt += 1
                state.applyTimes.append(now)
                // Второй вход, который прячется, — тоже перемена (свой экран, не из сдвинутых и не из переключённых).
                state.lastApplyChanged = max(plan.originSteps.filter { $0.from != $0.to }.count, plan.modeSteps.count) + plan.mirrorSteps.count
                setStatus(.applying)
                // Что именно сдвигаем: места экранов (не приложения) и координаты — по журналу видно, что записано при неудаче.
                let moved = plan.originSteps.filter { $0.from != $0.to }.map {
                    "\($0.slot?.rawValue ?? "#\($0.runtimeID)") (\(Int($0.from.x)),\(Int($0.from.y)))→(\(Int($0.to.x)),\(Int($0.to.y)))"
                }
                effects.append(log("apply.start", [
                    "attempt": .int(state.attempt), "option": .string(plan.option.rawValue),
                    "moves": .int(moved.count), "modes": .int(plan.modeSteps.count), "hides": .int(plan.mirrorSteps.count),
                    "parked": .int(plan.parkedExtras.count), "plan": .string(moved.joined(separator: "; ")),
                ]))
                effects.append(.apply(plan))
            }
        }

        mutating func applyFinished(_ result: Result<Void, ApplyFailure>) {
            guard state.phase == .applying else { return }
            switch result {
            case .success:
                state.phase = .verifying
                effects.append(log("apply.committed", ["attempt": .int(state.attempt)]))
                effects.append(.schedule(.verify, after: config.verifyDelay))
            case .failure(let failure):
                var fields = ApplyFailureLog.fields(failure)
                fields["attempt"] = .int(state.attempt)
                effects.append(log("apply.failed", fields))
                if case .cg(let step, _) = failure, step.hasPrefix("mirror:") {
                    // macOS отказала на шаге повтора — первом в транзакции, поэтому не записано ничего. Неудача прятанья не должна мешать
                    // вернуть положения: до следующего сбора не прячем, попытку и запись в предохранителе не считаем, оцениваем заново.
                    var hideFields = ApplyFailureLog.fields(failure)
                    hideFields["outcome"] = .string("failed")
                    hideFields["auto"] = .bool(true)
                    effects.append(log("display.hide", hideFields))
                    state.hidesSuppressed = true
                    state.attempt = max(0, state.attempt - 1)
                    if !state.applyTimes.isEmpty { state.applyTimes.removeLast() }
                    if let profile = state.activeProfile, let snapshot = state.snapshot {
                        evaluate(profile, snapshot: snapshot)
                    } else {
                        degrade("apply_failed", status: .failed(failure))
                    }
                } else if case .cg = failure, state.attempt < 2 {
                    // Скорее всего, номер экрана успел смениться (DisplayLink пересоздал панель): перечитать и повторить. Повтор — тот же
                    // цикл: начатый владельцем остаётся его циклом.
                    state.phase = .idle
                    beginCollecting(byOwner: state.forceApply || state.ownerCycle)
                    state.attempt = 1
                } else {
                    degrade("apply_failed", status: .failed(failure))
                }
            }
        }

        mutating func verifyStep(_ snapshot: DisplaySnapshot) {
            guard let profile = state.activeProfile else {
                degrade("no_profile_to_verify", status: .failed(.mismatch("нет профиля")))
                return
            }
            let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile, hides: Stabilizer.pendingHides(state, snapshot))
            if diff.isEmpty {
                finishVerified(snapshot: snapshot, status: .applied(changed: state.lastApplyChanged), changed: state.lastApplyChanged, kind: "applied")
                return
            }
            if diff.entries.isEmpty && diff.missing.isEmpty {
                // Положения стоят как надо, а второй вход не спрятан: macOS приняла запись повтора, но не исполнила. Повтора записи нет, и
                // «macOS вернула своё» тоже нет — мониторы на местах; до следующего сбора не прячем.
                effects.append(log("display.hide", ["outcome": .string("not_applied"), "auto": .bool(true), "hides": .int(diff.hides.count)]))
                state.hidesSuppressed = true
                let changed = max(0, state.lastApplyChanged - diff.hides.count)
                if changed > 0 {
                    finishVerified(snapshot: snapshot, status: .applied(changed: changed), changed: changed, kind: "applied")
                } else {
                    finishVerified(snapshot: snapshot, status: .alreadyCorrect, changed: 0, kind: "already_correct")
                }
                return
            }
            if state.attempt < 2 {
                effects.append(log("apply.retry", ["entries": .int(diff.entries.count), "missing": .int(diff.missing.count)]))
                // Просьбу «применить сейчас» повтор не поднимает: она живёт с самого начала цикла (и снимается отзывом). Поднятая здесь,
                // она пустила бы вторую запись в обход режима тени, когда владелец за эти 1,5 секунды выключил переключатель.
                evaluate(profile, snapshot: snapshot)
            } else {
                degrade("overridden_by_macos", status: .failed(.overriddenByMacOS), fields: ["entries": .int(diff.entries.count)])
            }
        }

        mutating func finishVerified(snapshot: DisplaySnapshot, status: DisplayLayerStatus, changed: Int, kind: String) {
            state.epoch += 1
            state.phase = .watching
            state.lastVerifiedByOwner = state.forceApply || state.ownerCycle
            state.ownerCycle = false
            state.forceApply = false
            state.lastVerifiedAt = now
            state.unstablePublished = false
            state.wakeDriven = false
            state.attempt = 0
            // Второй вход с решением «прятать», который macOS снова показала, в набор не входит, пока оригинал на рабочем столе: тот же
            // отпечаток (ключ окон) и без своего места — окна возвращаются, пока PANO прячет его снова.
            let decisions = state.document.duplicates
            let excluded = DuplicateHides.excludedKeys(in: snapshot, decisions: decisions)
            let resolutions = IdentityResolver.resolve(snapshot: snapshot, assignments: state.document.assignments, overrides: state.document.overrides)
            var slots: [SlotID: DisplayGeometry] = [:]
            for resolution in resolutions where !excluded.contains(resolution.key) {
                guard let slot = resolution.slot, let display = snapshot.active.first(where: { $0.runtimeID == resolution.runtimeID }) else { continue }
                slots[slot] = DisplayGeometry(runtimeID: display.runtimeID, bounds: display.bounds)
            }
            let epoch = DisplayEpoch(
                number: state.epoch, fingerprint: DisplaySetFingerprint.make(for: snapshot.displays, excluding: excluded), isComplete: true,
                slots: slots)
            effects += [.publish(.verified(epoch)), .schedule(.watchEnd, after: config.watchWindow), .cancel(.poll)]
            setStatus(status)
            effects.append(log("coordinator.verified", [
                "kind": .string(kind), "epoch": .int(state.epoch), "changed": .int(changed),
                "hides": .int(DuplicateHides.hiddenCount(in: snapshot, decisions: decisions)),
                "fp": .string(DisplaySetFingerprint.short(epoch.fingerprint)),
            ]))
        }
    }
}
