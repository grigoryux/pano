import Foundation
import Synchronization

/// Часы для тестов: время идёт только когда тест вызывает `advance(by:)`. Задачи, спящие на этих часах,
/// просыпаются по порядку сроков; задача, которая после пробуждения снова засыпает, успевает доспать в том же `advance`.
public final class ManualClock: Clock, @unchecked Sendable {
    public struct Instant: InstantProtocol, Sendable, Hashable {
        public var offset: Duration

        public init(offset: Duration = .zero) {
            self.offset = offset
        }

        public func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        public func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        public static func < (lhs: Instant, rhs: Instant) -> Bool {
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

    private let state = Mutex(State())

    public init() {}

    public var minimumResolution: Duration { .zero }

    public var now: Instant {
        state.withLock { $0.now }
    }

    public func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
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

    private enum Outcome { case resumeNow, cancelNow, registered }

    /// Двигает время вперёд. Будит спящих по порядку сроков и каждый раз даёт разбуженной задаче доехать
    /// до следующего сна, прежде чем идти дальше.
    ///
    /// Когда спящих со сроком до цели не осталось, время переставляется на цель В ТОМ ЖЕ захвате замка, в котором это
    /// проверено: иначе сон, вставший между проверкой и перестановкой со сроком внутри `(now, target]`, остался бы в списке
    /// спящих и не проснулся бы до следующего `advance` (находка исполнителя окон: тест, ждущий такую задачу, зависал).
    public func advance(by duration: Duration) async {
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

    /// Сколько задач сейчас спит на этих часах (для проверок в тестах).
    public var sleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    /// Много раз уступает очередь: разбуженные задачи на других исполнителях успевают отработать.
    private static func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }
}
