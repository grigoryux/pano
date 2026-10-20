import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Ритм снимков. Раз в 2 секунды берётся дешёвая сводка оконного сервера (границы окон, без заголовков и без
// Accessibility). Полный опрос через Accessibility — только когда сводка не менялась 5 секунд и мышью никто не
// тащит окно. Так приложения не дёргаются без нужды, а положение окна снимается уже после того, как его отпустили.
// ═══════════════════════════════════════════════════════════════════════════════

struct CaptureCadence: Sendable, Equatable {
    struct Policy: Sendable, Equatable {
        /// Как часто брать дешёвую сводку.
        var pollInterval: Duration = .seconds(2)
        /// Сколько сводка должна оставаться прежней до полного опроса.
        var quietBeforeScan: Duration = .seconds(5)
        /// Столько секунд после последнего перетаскивания считается, что перетаскивание ещё идёт.
        var dragQuietSeconds: Double = 2
    }

    var policy: Policy
    private var currentDigest: UInt64?
    private var changedAt: Duration?
    private var scannedDigest: UInt64?

    init(policy: Policy = Policy()) {
        self.policy = policy
    }

    /// Запоминает сводку; первая сводка считается «изменением», чтобы после запуска снять исходное положение.
    mutating func observe(digest: UInt64, at now: Duration) {
        if currentDigest != digest || changedAt == nil {
            changedAt = now
        }
        currentDigest = digest
    }

    func shouldScan(at now: Duration, secondsSinceLastDrag: Double) -> Bool {
        guard let currentDigest, let changedAt else { return false }
        guard now - changedAt >= policy.quietBeforeScan else { return false }
        guard secondsSinceLastDrag >= policy.dragQuietSeconds else { return false }
        return scannedDigest != currentDigest
    }

    /// Полный опрос выполнен для текущей сводки.
    mutating func didScan() {
        scannedDigest = currentDigest
    }

    /// Прежние опросы недействительны (условия снимка закрывались): при следующей возможности опросить заново,
    /// даже если окна не двигались.
    mutating func invalidate() {
        scannedDigest = nil
    }
}

/// «Признак схлопывания»: за один шаг ≥ 3 окон с ≥ 2 разных экранов оказались на ОДНОМ. Так выглядит момент, когда
/// macOS сгребает окна на оставшийся экран, а слой экранов ещё не успел об этом сказать. Шаг — один дешёвый снимок.
struct CollapseDetector: Sendable, Equatable {
    struct Signature: Sendable, Equatable {
        var target: SlotID
        var windows: Int
        var sourceDisplays: Int
    }

    var minimumWindows = 3
    var minimumSourceDisplays = 2
    private var previous: [Int: SlotID] = [:]

    init(minimumWindows: Int = 3, minimumSourceDisplays: Int = 2) {
        self.minimumWindows = minimumWindows
        self.minimumSourceDisplays = minimumSourceDisplays
    }

    /// Сбросить память: границы экранов изменились, сравнивать с прежним шагом нельзя.
    mutating func reset() {
        previous = [:]
    }

    /// Новый шаг. Возвращает признак, если он найден на этом шаге.
    mutating func step(_ snapshot: CGWindowSnapshot, slotBounds: [SlotID: CGRect]) -> Signature? {
        var current: [Int: SlotID] = [:]
        for entry in snapshot.entries {
            if let slot = SlotLookup.slot(containingCenterOf: entry.bounds, in: slotBounds) {
                current[entry.number] = slot
            }
        }
        defer { previous = current }

        var arrivals: [SlotID: [SlotID]] = [:]  // экран-цель → откуда пришли окна
        for (number, slot) in current {
            guard let before = previous[number], before != slot else { continue }
            arrivals[slot, default: []].append(before)
        }
        var best: Signature?
        for (target, sources) in arrivals.sorted(by: { $0.key < $1.key }) {
            let distinct = Set(sources).count
            guard sources.count >= minimumWindows, distinct >= minimumSourceDisplays else { continue }
            if best == nil || sources.count > best!.windows {
                best = Signature(target: target, windows: sources.count, sourceDisplays: distinct)
            }
        }
        return best
    }
}
