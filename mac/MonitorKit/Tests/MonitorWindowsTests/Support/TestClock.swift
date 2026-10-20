import Foundation
import Synchronization

/// Ручные часы для тестов слоя окон: то же устройство, что у `ManualClock` из MonitorCore, но без гонки
/// «потерянного пробуждения».
///
/// В `ManualClock.advance` последняя проверка «спящих нет» и итоговая установка времени (`now = target`) — два отдельных
/// захвата замка. Сон, который встал между ними и со сроком внутри `(now, target]`, остаётся в списке и больше никогда не
/// просыпается: `advance` уже вернулся, а `sleep` увидел ещё старое «сейчас». Таймеры координатора окон встают в сон
/// из фоновых задач, то есть иногда ровно в этот промежуток, и тест, который ждёт такую задачу, зависает навсегда,
/// держа общий замок гейта. Здесь проверка и установка времени происходят в одном захвате замка.
///
/// (Просьба к владельцу MonitorCore: перенести это исправление в `ManualClock`, тогда эти часы можно убрать.)
final class TestClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol, Sendable, Hashable {
        var offset: Duration

        init(offset: Duration = .zero) {
            self.offset = offset
        }

        func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Instant, rhs: Instant) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: UInt64
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant()
        var sleepers: [Sleeper] = []
        var nextID: UInt64 = 0
    }

    private enum Outcome { case resumeNow, cancelNow, registered }

    private let state = Mutex(State())

    init() {}

    var minimumResolution: Duration { .zero }

    var now: Instant {
        state.withLock { $0.now }
    }

    func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        try Task.checkCancellation()
        let id = state.withLock { state -> UInt64 in
            state.nextID += 1
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome: Outcome = state.withLock { state in
                    if deadline <= state.now { return .resumeNow }
                    if Task.isCancelled { return .cancelNow }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .registered
                }
                switch outcome {
                case .resumeNow: continuation.resume()
                case .cancelNow: continuation.resume(throwing: CancellationError())
                case .registered: break
                }
            }
        } onCancel: {
            let sleeper = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return state.sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Двигает время вперёд, будя спящих по порядку сроков. Когда спящих со сроком до цели не осталось, время
    /// переставляется на цель В ТОМ ЖЕ захвате замка: поздний сон увидит новое «сейчас» и не уснёт.
    func advance(by duration: Duration) async {
        let target = state.withLock { $0.now.advanced(by: duration) }
        while true {
            let next: Sleeper? = state.withLock { state in
                guard let index = state.sleepers.indices.min(by: { state.sleepers[$0].deadline < state.sleepers[$1].deadline }),
                      state.sleepers[index].deadline <= target else {
                    if state.now < target { state.now = target }
                    return nil
                }
                let sleeper = state.sleepers.remove(at: index)
                if sleeper.deadline > state.now { state.now = sleeper.deadline }
                return sleeper
            }
            guard let sleeper = next else { break }
            sleeper.continuation.resume()
            await Self.settle()
        }
        await Self.settle()
    }

    /// Сколько задач сейчас спит на этих часах.
    var sleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    private static func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }
}
