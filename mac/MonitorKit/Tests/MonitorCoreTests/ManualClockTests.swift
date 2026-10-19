import Foundation
import Synchronization
import Testing
@testable import MonitorCore

private final class Journal: @unchecked Sendable {
    private let items = Mutex<[String]>([])
    func add(_ item: String) { items.withLock { $0.append(item) } }
    var all: [String] { items.withLock { $0 } }
}

/// Ждёт (настоящим временем), пока на ручных часах уснёт нужное число задач: иначе `advance` мог бы
/// опередить задачу, которая ещё не успела лечь спать.
private func waitForSleepers(_ clock: ManualClock, _ count: Int) async {
    for _ in 0..<2_000 {
        if clock.sleeperCount >= count { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@Suite("Часы для тестов")
struct ManualClockTests {
    @Test("Спящий просыпается только когда время дошло до срока")
    func wakesAtDeadline() async {
        let clock = ManualClock()
        let journal = Journal()
        let task = Task {
            try? await clock.sleep(for: .seconds(5))
            journal.add("проснулся")
        }
        await waitForSleepers(clock, 1)
        await clock.advance(by: .seconds(4))
        #expect(journal.all.isEmpty)
        await clock.advance(by: .seconds(1))
        #expect(journal.all == ["проснулся"])
        await task.value
    }

    @Test("Срок уже прошёл — сон не начинается")
    func pastDeadlineReturnsImmediately() async throws {
        let clock = ManualClock()
        await clock.advance(by: .seconds(10))
        try await clock.sleep(for: .seconds(-1))
        #expect(clock.sleeperCount == 0)
    }

    @Test("Просыпаются по порядку сроков, а задача, уснувшая снова, доспит в том же advance")
    func orderAndChaining() async {
        let clock = ManualClock()
        let journal = Journal()
        let first = Task {
            try? await clock.sleep(for: .seconds(3))
            journal.add("a1")
            try? await clock.sleep(for: .seconds(3))
            journal.add("a2")
        }
        let second = Task {
            try? await clock.sleep(for: .seconds(4))
            journal.add("b")
        }
        await waitForSleepers(clock, 2)
        await clock.advance(by: .seconds(10))
        #expect(journal.all == ["a1", "b", "a2"])
        await first.value
        await second.value
    }

    @Test("Отмена задачи будит сон ошибкой и снимает его с часов")
    func cancellation() async {
        let clock = ManualClock()
        let task = Task { () -> String in
            do {
                try await clock.sleep(for: .seconds(10))
                return "проснулся"
            } catch {
                return "отменён"
            }
        }
        await waitForSleepers(clock, 1)
        task.cancel()
        #expect(await task.value == "отменён")
        #expect(clock.sleeperCount == 0)
    }
}
