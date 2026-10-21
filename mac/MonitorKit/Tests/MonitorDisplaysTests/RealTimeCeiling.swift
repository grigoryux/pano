import Foundation
import MonitorCore
import Testing

// Потолок НАСТОЯЩЕГО времени для сценариев на ручных часах. Ожидание итога (`await task.value`) после конечного прогона часов при
// поломке висело бы вечно — под общим замком гейта, и `.timeLimit` его не прерывает (ловушка CLAUDE.md): здесь тест падает по сроку
// (`Issue.record`), работа отменяется, а сценарий получает запасной итог и идёт дальше.

extension Harness {
    /// Ведёт ручные часы, пока `body` не вернётся, но не дольше `seconds` настоящего времени.
    func run<T: Sendable>(
        _ what: String, within seconds: Double = 30, step: Duration = .milliseconds(500), fallback: T,
        _ body: @escaping @Sendable () async -> T
    ) async -> T {
        await finish(Task { await body() }, what, within: seconds, step: step, fallback: fallback)
    }

    /// Ответ, который обязан прийти СРАЗУ (отказ посреди другого действия): ждём, не двигая часы, но не дольше `seconds` настоящего
    /// времени — сломанный отказ (пошёл ждать часов) даёт провал по сроку, а не зависание.
    func answer<T: Sendable>(_ what: String, within seconds: Double = 5, fallback: T, _ body: @escaping @Sendable () async -> T) async -> T {
        let task = Task { await body() }
        let result = Locked<T?>(nil)
        let watcher = Task { let value = await task.value; result.withLock { $0 = value } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if let value = result.withLock({ $0 }) { return value }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if let value = result.withLock({ $0 }) { return value }
        task.cancel()
        watcher.cancel()
        Issue.record("не ответило сразу (за \(Int(seconds)) с настоящего времени): \(what)")
        return fallback
    }

    /// То же для уже запущенной задачи.
    func finish<T: Sendable>(
        _ task: Task<T, Never>, _ what: String, within seconds: Double = 30, step: Duration = .milliseconds(500), fallback: T
    ) async -> T {
        let result = Locked<T?>(nil)
        let watcher = Task { let value = await task.value; result.withLock { $0 = value } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if let value = result.withLock({ $0 }) { return value }
            await settle()
            await clock.advance(by: step)
        }
        if let value = result.withLock({ $0 }) { return value }
        task.cancel()
        watcher.cancel()
        Issue.record("не дождались за \(Int(seconds)) с настоящего времени: \(what)")
        return fallback
    }
}
