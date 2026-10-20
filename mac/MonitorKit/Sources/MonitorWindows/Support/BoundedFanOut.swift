import Foundation
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Параллельный опрос приложений с потолком и дедлайном. Опрос Accessibility ходит в чужие процессы, и любой из них
// может зависнуть; зависшее приложение не должно задерживать остальные. Поэтому:
//
//   • одновременно работает не больше `maxConcurrent` приложений (по умолчанию 6);
//   • общий дедлайн (по умолчанию 12 с): что успело — возвращается, остальное — «не успело»;
//   • поздний результат отбрасывается: каждый прогон имеет свой сборщик, и после закрытия он ничего не принимает
//     (поколение = сам прогон);
//   • отмена вызывающего закрывает прогон немедленно.
//
// Ждать зависшую работу невозможно (`await` на чужом процессе не отменяется), поэтому прогон не ждёт её, а
// возвращается по дедлайну; сама работа дойдёт до конца в фоне и результат уйдёт в закрытый сборщик.
// ═══════════════════════════════════════════════════════════════════════════════

public struct FanOutResult<Key: Sendable, Value: Sendable>: Sendable {
    /// Завершённые работы в порядке исходных ключей.
    public var completed: [(key: Key, value: Value)]
    /// Ключи, которые не успели до дедлайна (не начаты или зависли).
    public var timedOut: [Key]
}

public enum BoundedFanOut {
    public static let defaultConcurrency = 6
    public static let defaultDeadline: Duration = .seconds(12)

    public static func run<Key: Sendable, Value: Sendable>(
        _ keys: [Key],
        maxConcurrent: Int = defaultConcurrency,
        deadline: Duration = defaultDeadline,
        clock: some Clock<Duration>,
        work: @escaping @Sendable (Key) async -> Value
    ) async -> FanOutResult<Key, Value> {
        guard !keys.isEmpty else { return FanOutResult(completed: [], timedOut: []) }
        let collector = Collector<Value>(total: keys.count, limit: max(1, maxConcurrent))

        // Запуск работ: не больше `limit` одновременно; освободившееся место занимает следующий ключ.
        @Sendable func launchAvailable() {
            while let index = collector.claimNext() {
                let key = keys[index]
                Task.detached {
                    let value = await work(key)
                    collector.finish(index, value)
                    launchAvailable()
                }
            }
        }
        launchAvailable()

        let timer = Task {
            do { try await clock.sleep(for: deadline) } catch { return }
            collector.close()
        }
        // Отмена вызывающего закрывает прогон сразу: проход, у которого сменилась фаза экранов, не ждёт зависшее приложение
        // до дедлайна, а возвращает то, что успело.
        await withTaskCancellationHandler {
            await collector.waitUntilFinished()
        } onCancel: {
            collector.close()
        }
        timer.cancel()

        let snapshot = collector.snapshot()
        var completed: [(key: Key, value: Value)] = []
        var timedOut: [Key] = []
        for (index, key) in keys.enumerated() {
            if let value = snapshot[index] {
                completed.append((key: key, value: value))
            } else {
                timedOut.append(key)
            }
        }
        return FanOutResult(completed: completed, timedOut: timedOut)
    }

    /// Сборщик одного прогона. После `close()` или завершения всех работ ничего больше не принимает.
    private final class Collector<Value: Sendable>: @unchecked Sendable {
        private struct State {
            var results: [Int: Value] = [:]
            var nextIndex = 0
            var running = 0
            var finished = 0
            var closed = false
            var waiter: CheckedContinuation<Void, Never>?
        }

        private let state = Mutex(State())
        private let total: Int
        private let limit: Int

        init(total: Int, limit: Int) {
            self.total = total
            self.limit = limit
        }

        /// Номер следующей работы, если есть свободное место; иначе `nil`.
        func claimNext() -> Int? {
            state.withLock { state in
                guard !state.closed, state.running < limit, state.nextIndex < total else { return nil }
                defer {
                    state.nextIndex += 1
                    state.running += 1
                }
                return state.nextIndex
            }
        }

        func finish(_ index: Int, _ value: Value) {
            let waiter: CheckedContinuation<Void, Never>? = state.withLock { state in
                state.running -= 1
                guard !state.closed else { return nil }  // поздний результат: прогон уже закрыт
                state.results[index] = value
                state.finished += 1
                guard state.finished == total, let waiter = state.waiter else { return nil }
                state.closed = true
                state.waiter = nil
                return waiter
            }
            waiter?.resume()
        }

        func close() {
            let waiter: CheckedContinuation<Void, Never>? = state.withLock { state in
                state.closed = true
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume()
        }

        func waitUntilFinished() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let immediate: Bool = state.withLock { state in
                    if state.closed || state.finished == total { return true }
                    state.waiter = continuation
                    return false
                }
                if immediate { continuation.resume() }
            }
        }

        func snapshot() -> [Int: Value] {
            state.withLock { state in
                state.closed = true
                return state.results
            }
        }
    }
}
