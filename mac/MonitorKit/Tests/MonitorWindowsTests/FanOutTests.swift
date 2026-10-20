import Foundation
import Testing
@testable import MonitorWindows

/// Ждёт (настоящим временем), пока на ручных часах уснёт нужное число задач: иначе `advance` мог бы опередить таймер.
private func waitForSleepers(_ clock: TestClock, _ count: Int) async {
    for _ in 0..<2_000 {
        if clock.sleeperCount >= count { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

private actor Counter {
    private(set) var current = 0
    private(set) var maximum = 0

    func enter() {
        current += 1
        maximum = max(maximum, current)
    }

    func leave() {
        current -= 1
    }
}

@Suite("Параллельный опрос приложений с дедлайном", .timeLimit(.minutes(1)))
struct BoundedFanOutTests {
    @Test("Зависшее приложение не задерживает остальные: по дедлайну возвращается всё, что успело")
    func hungAppDoesNotBlockTheOthers() async {
        let clock = TestClock()
        let hang = Latch()
        await hang.close()
        let run = Task {
            await BoundedFanOut.run(Array(1...8), maxConcurrent: 6, deadline: .seconds(12), clock: clock) { key -> Int in
                if key == 3 { await hang.pass() }  // это приложение никогда не отвечает
                return key * 10
            }
        }
        await waitForSleepers(clock, 1)  // таймер дедлайна уснул
        await clock.advance(by: .seconds(11))
        #expect(clock.sleeperCount == 1, "на 11-й секунде дедлайн ещё не наступил")
        await clock.advance(by: .seconds(1))
        let result = await run.value
        #expect(result.completed.map(\.key) == [1, 2, 4, 5, 6, 7, 8])
        #expect(result.completed.map(\.value) == [10, 20, 40, 50, 60, 70, 80])
        #expect(result.timedOut == [3])
        await hang.open()
    }

    @Test("Без зависших приложений прогон возвращается сразу, не дожидаясь дедлайна")
    func finishesBeforeTheDeadline() async {
        let clock = TestClock()
        let result = await BoundedFanOut.run(Array(1...5), clock: clock) { key in key + 1 }
        #expect(result.completed.map(\.value) == [2, 3, 4, 5, 6])
        #expect(result.timedOut.isEmpty)
        for _ in 0..<20 { await Task.yield() }
        #expect(clock.sleeperCount == 0, "таймер дедлайна снят")
    }

    @Test("Одновременно работает не больше шести приложений")
    func concurrencyIsBounded() async {
        let counter = Counter()
        let clock = TestClock()
        let result = await BoundedFanOut.run(Array(1...30), maxConcurrent: 6, deadline: .seconds(12), clock: clock) { key -> Int in
            await counter.enter()
            for _ in 0..<5 { await Task.yield() }
            await counter.leave()
            return key
        }
        #expect(result.completed.count == 30 && result.timedOut.isEmpty)
        #expect(await counter.maximum <= 6)
    }

    @Test("Если зависших больше, чем мест, не начатые ключи тоже уходят в «не успели»")
    func moreHungThanSlots() async {
        let clock = TestClock()
        let hang = Latch()
        await hang.close()
        let run = Task {
            await BoundedFanOut.run(Array(1...7), maxConcurrent: 6, deadline: .seconds(12), clock: clock) { key -> Int in
                await hang.pass()
                return key
            }
        }
        await waitForSleepers(clock, 1)
        await clock.advance(by: .seconds(12))
        let result = await run.value
        #expect(result.completed.isEmpty)
        #expect(result.timedOut == Array(1...7))
        await hang.open()
    }

    @Test("Поздний результат отбрасывается: он не попадает ни в этот прогон, ни в следующий")
    func lateResultIsDropped() async {
        let clock = TestClock()
        let hang = Latch()
        await hang.close()
        let first = Task {
            await BoundedFanOut.run([1, 2], maxConcurrent: 6, deadline: .seconds(12), clock: clock) { key -> String in
                if key == 2 { await hang.pass() }
                return "прогон-1-\(key)"
            }
        }
        await waitForSleepers(clock, 1)
        await clock.advance(by: .seconds(12))
        let firstResult = await first.value
        #expect(firstResult.completed.map(\.value) == ["прогон-1-1"] && firstResult.timedOut == [2])

        await hang.open()  // зависшее приложение вдруг ответило — уже после дедлайна
        for _ in 0..<20 { await Task.yield() }
        let second = await BoundedFanOut.run([1, 2], clock: clock) { key in "прогон-2-\(key)" }
        #expect(second.completed.map(\.value) == ["прогон-2-1", "прогон-2-2"])
        #expect(second.timedOut.isEmpty)
    }

    @Test("Отмена вызывающего закрывает прогон сразу, не дожидаясь дедлайна")
    func cancellationClosesTheRun() async {
        let clock = TestClock()
        let hang = Latch()
        await hang.close()
        let run = Task {
            await BoundedFanOut.run([1, 2], maxConcurrent: 6, deadline: .seconds(12), clock: clock) { key -> Int in
                if key == 2 { await hang.pass() }
                return key
            }
        }
        await waitForSleepers(clock, 1)
        run.cancel()
        let result = await run.value
        #expect(result.completed.map(\.key) == [1] && result.timedOut == [2])
        await hang.open()
    }

    @Test("Пустой список ключей — пустой результат, часы не трогаются")
    func emptyKeys() async {
        let clock = TestClock()
        let result = await BoundedFanOut.run([Int](), clock: clock) { $0 }
        #expect(result.completed.isEmpty && result.timedOut.isEmpty)
        #expect(clock.sleeperCount == 0)
    }
}
