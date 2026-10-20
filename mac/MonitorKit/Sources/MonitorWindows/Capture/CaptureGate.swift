import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// CaptureGate — когда «последнее хорошее» можно обновлять. Главный риск слоя окон — «отравленный» снимок: сразу после
// пробуждения набор экранов уже полон, а окна ещё свалены на один экран; снять их в профиль значит испортить
// расстановку. Поэтому снимок разрешён, только когда выполнено ВСЁ:
//
//   • право Accessibility есть;
//   • слой экранов подтвердил набор (не `.unstable`, не `.degraded`) и набор полон не меньше 20 с;
//   • после окончания последнего восстановления прошло не меньше 10 с (и оно не идёт);
//   • система бодрствует не меньше 30 с;
//   • нет «признака схлопывания»: ≥ 3 окон с ≥ 2 экранов оказались на ОДНОМ за один шаг → запрет на 120 с.
//
// Чистая структура: время подаётся снаружи как `Duration` от произвольного начала (монотонное), часов внутри нет.
// ═══════════════════════════════════════════════════════════════════════════════

/// Что мешает снимку сейчас (причин может быть несколько сразу). Попадает в статус для окна программы.
public enum CaptureBlock: String, Sendable, Equatable, CaseIterable {
    case noPermission
    /// Слой экранов ещё ничего не подтвердил.
    case displaysUnknown
    case displaysUnstable
    case displaysDegraded
    case displaysIncomplete
    /// Набор полон, но меньше 20 с.
    case displaysSettling
    case restoring
    case restoreCooldown
    case asleep
    case awakeSettling
    case collapseLocked
}

struct CaptureGate: Sendable, Equatable {
    struct Policy: Sendable, Equatable {
        var completeSetMinimum: Duration = .seconds(20)
        var restoreCooldown: Duration = .seconds(10)
        var awakeMinimum: Duration = .seconds(30)
        var collapseLock: Duration = .seconds(120)
    }

    typealias Block = CaptureBlock

    enum Status: Sendable, Equatable {
        case open
        case closed([Block])

        var isOpen: Bool {
            if case .open = self { return true }
            return false
        }

        var blocks: [Block] {
            if case .closed(let blocks) = self { return blocks }
            return []
        }
    }

    private enum Display: Sendable, Equatable {
        case unknown
        case unstable
        case degraded
        case verified(epoch: Int, complete: Bool, since: Duration)
    }

    var policy: Policy
    private var permission = false
    private var display: Display = .unknown
    private var restoring = false
    private var restoreFinishedAt: Duration?
    /// `nil` — система спит (или ещё не известно, что она бодрствует).
    private var awakeSince: Duration?
    private var lockedUntil: Duration?

    init(policy: Policy = Policy()) {
        self.policy = policy
    }

    // MARK: События

    mutating func setPermission(_ trusted: Bool) {
        permission = trusted
    }

    /// Слой экранов сообщил `.unstable`: снимки замораживаются немедленно.
    mutating func displaysUnstable() {
        display = .unstable
    }

    mutating func displaysDegraded() {
        display = .degraded
    }

    /// Раскладка подтверждена. Отсчёт «набор полон 20 с» начинается заново при каждой новой эпохе.
    mutating func displaysVerified(epoch: Int, complete: Bool, at now: Duration) {
        if case .verified(let current, let wasComplete, _) = display, current == epoch, wasComplete == complete {
            return  // повтор той же эпохи не сбрасывает отсчёт
        }
        display = .verified(epoch: epoch, complete: complete, since: now)
    }

    mutating func restoreStarted() {
        restoring = true
    }

    mutating func restoreFinished(at now: Duration) {
        restoring = false
        restoreFinishedAt = now
    }

    mutating func systemWillSleep() {
        awakeSince = nil
    }

    /// Система проснулась (или программа только что запущена — тогда бодрствует «с начала»).
    mutating func systemAwake(since now: Duration) {
        awakeSince = now
    }

    /// Найден признак схлопывания: снимки запрещены на `collapseLock`.
    mutating func collapseDetected(at now: Duration) {
        lockedUntil = now + policy.collapseLock
    }

    // MARK: Состояние

    func status(at now: Duration) -> Status {
        var blocks: [Block] = []
        if !permission { blocks.append(.noPermission) }
        switch display {
        case .unknown: blocks.append(.displaysUnknown)
        case .unstable: blocks.append(.displaysUnstable)
        case .degraded: blocks.append(.displaysDegraded)
        case .verified(_, let complete, let since):
            if !complete {
                blocks.append(.displaysIncomplete)
            } else if now - since < policy.completeSetMinimum {
                blocks.append(.displaysSettling)
            }
        }
        if restoring {
            blocks.append(.restoring)
        } else if let finished = restoreFinishedAt, now - finished < policy.restoreCooldown {
            blocks.append(.restoreCooldown)
        }
        if let awake = awakeSince {
            if now - awake < policy.awakeMinimum { blocks.append(.awakeSettling) }
        } else {
            blocks.append(.asleep)
        }
        if let locked = lockedUntil, now < locked { blocks.append(.collapseLocked) }
        return blocks.isEmpty ? .open : .closed(blocks)
    }

    func isOpen(at now: Duration) -> Bool {
        status(at: now).isOpen
    }
}
