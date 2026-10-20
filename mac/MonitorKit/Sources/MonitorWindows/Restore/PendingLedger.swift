import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Отложенные записи. Запись, для которой не нашлось живого окна, не пропадает: она «отложена» с причиной и
// повторяется, когда окно могло появиться: сменился рабочий стол (+400 мс), запущено приложение (+1,5 с),
// система проснулась. Повторы склеиваются (серия событий — один повтор после затишья).
// ═══════════════════════════════════════════════════════════════════════════════

/// Почему запись не удалось вернуть сейчас.
public enum PendingReason: String, Sendable, Codable, Equatable, CaseIterable {
    /// Приложение не запущено; запускать его программа не будет.
    case appNotRunning
    /// Окно известно оконному серверу, но Accessibility его не видит: другой стол, свёрнуто, приложение скрыто.
    case windowNotVisible
    /// Окно записи — на неоткрытом рабочем столе, известном точному источнику (`PendingRecord.desktop`): встанет на место, когда
    /// этот стол откроют.
    case otherDesktop
    /// Приложение запущено, видимых окон нет или ни одно не похоже на запись.
    case noMatch
    /// Приложение не отвечает.
    case appUnresponsive
    /// Экрана записи сейчас нет в наборе.
    case displayMissing
}

public struct PendingRecord: Sendable, Equatable {
    public var recordID: UUID
    public var bundleID: String
    public var reason: PendingReason
    /// Для `.otherDesktop`: на каком столе ждёт окно.
    public var desktop: PendingDesktop?

    public init(recordID: UUID, bundleID: String, reason: PendingReason, desktop: PendingDesktop? = nil) {
        self.recordID = recordID
        self.bundleID = bundleID
        self.reason = reason
        self.desktop = desktop
    }
}

/// Неоткрытый рабочий стол, на котором ждёт окно записи: место экрана, которому стол принадлежит СЕЙЧАС, номер обычного стола на
/// этом экране (считается по раскладке опроса) и ключ стола (только память).
public struct PendingDesktop: Sendable, Equatable, Hashable {
    public var slot: SlotID
    public var number: Int
    public var id: String

    public init(slot: SlotID, number: Int, id: String) {
        self.slot = slot
        self.number = number
        self.id = id
    }
}

struct PendingLedger: Sendable, Equatable {
    struct Policy: Sendable, Equatable {
        var spaceChangeDelay: Duration = .milliseconds(400)
        var appLaunchDelay: Duration = .milliseconds(1_500)
        var wakeDelay: Duration = .seconds(3)
        /// Серия событий не откладывает повтор дольше этого срока от первого события серии.
        var maximumDebounce: Duration = .seconds(5)
        /// Не отвечающее приложение обычно оживает само: повтор по таймеру, а не только по событию. Позже паузы, на которую
        /// чтение окон оставляет молчащее приложение в покое (`AppReading.unresponsivePause`): повтор внутри паузы получил бы
        /// прежний отказ, и первый из трёх повторов пропал бы впустую.
        var unresponsiveDelay: Duration = AppReading.unresponsivePause + .seconds(5)
        var maximumUnresponsiveRetries = 3
    }

    var policy: Policy
    private(set) var entries: [UUID: PendingRecord] = [:]
    private(set) var retryAt: Duration?
    private var seriesStartedAt: Duration?
    private var unresponsiveRetries = 0

    init(policy: Policy = Policy()) {
        self.policy = policy
    }

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    /// Итог очередного плана: отложенными остаются ровно эти записи.
    mutating func replace(with pending: [PendingRecord]) {
        entries = Dictionary(pending.map { ($0.recordID, $0) }, uniquingKeysWith: { _, last in last })
        if entries.isEmpty { cancelRetry() }
    }

    /// Итог плана, охватывавшего только часть записей (повтор отложенных): для охваченных очередь обновляется,
    /// остальные не трогаются. `nil` — план охватывал всё.
    mutating func update(covering ids: Set<UUID>?, with pending: [PendingRecord]) {
        guard let ids else {
            replace(with: pending)
            return
        }
        for id in ids { entries[id] = nil }
        for record in pending { entries[record.recordID] = record }
        if entries.isEmpty { cancelRetry() }
    }

    /// Записи, которые перестали быть отложенными (вернули или отказались от них).
    mutating func resolve(_ ids: some Sequence<UUID>) {
        for id in ids { entries[id] = nil }
        if entries.isEmpty { cancelRetry() }
    }

    mutating func clear() {
        entries = [:]
        unresponsiveRetries = 0
        cancelRetry()
    }

    /// Событие снаружи. Возвращает `true`, если назначен (или сдвинут) повтор.
    @discardableResult
    mutating func trigger(_ trigger: WindowTrigger, at now: Duration) -> Bool {
        let delay: Duration
        switch trigger {
        case .willSleep:
            cancelRetry()
            return false
        case .activeSpaceChanged:
            // Окна нового стола стали видны Accessibility: повторяем то, что можно было не увидеть.
            guard entries.values.contains(where: { $0.reason != .appNotRunning && $0.reason != .displayMissing }) else { return false }
            delay = policy.spaceChangeDelay
        case .appLaunched(let bundleID):
            guard entries.values.contains(where: { $0.bundleID == bundleID }) else { return false }
            delay = policy.appLaunchDelay
        case .wake:
            guard entries.values.contains(where: { $0.reason != .displayMissing }) else { return false }
            delay = policy.wakeDelay
        }
        let started = seriesStartedAt ?? now
        seriesStartedAt = started
        // Серия сдвигает повтор за собой, но НЕ приближает уже назначенный: окна, ради которых он назначен
        // (запуск приложения), могут появиться позже, чем успеет смена стола.
        let candidate = min(now + delay, started + policy.maximumDebounce)
        retryAt = max(retryAt ?? candidate, candidate)
        return true
    }

    /// Если среди отложенных есть записи не отвечающих приложений — назначает повтор по таймеру (не больше трёх раз
    /// на набор экранов). Уже назначенный повтор не трогает.
    @discardableResult
    mutating func scheduleUnresponsiveRetry(at now: Duration) -> Bool {
        guard entries.values.contains(where: { $0.reason == .appUnresponsive }),
              unresponsiveRetries < policy.maximumUnresponsiveRetries else { return false }
        unresponsiveRetries += 1
        retryAt = retryAt ?? (now + policy.unresponsiveDelay)
        return true
    }

    func isDue(at now: Duration) -> Bool {
        guard let retryAt else { return false }
        return now >= retryAt && !entries.isEmpty
    }

    /// Забирает повтор, если подошёл срок: возвращает отложенные записи на момент повтора.
    mutating func takeDue(at now: Duration) -> [PendingRecord]? {
        guard isDue(at: now) else { return nil }
        cancelRetry()
        return entries.values.sorted { $0.recordID.uuidString < $1.recordID.uuidString }
    }

    private mutating func cancelRetry() {
        retryAt = nil
        seriesStartedAt = nil
    }
}
