import Foundation
import Synchronization

/// Текущее значение и подписчики: каждый новый подписчик первым получает текущее, дальше — каждое изменение по порядку.
/// Подписка держит одно (последнее) значение: медленный подписчик пропускает промежуточные, но последнее не теряет.
/// Так службы отдают окну потоки состояний (`DisplayControlling.stateUpdates()` и такой же у окон).
public final class StateBroadcast<Element: Sendable>: Sendable {
    private struct Storage {
        var current: Element
        var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
    }

    private let storage: Mutex<Storage>

    public init(_ initial: Element) {
        storage = Mutex(Storage(current: initial))
    }

    public var current: Element { storage.withLock { $0.current } }

    public func emit(_ value: Element) {
        storage.withLock { storage in
            storage.current = value
            for continuation in storage.continuations.values { continuation.yield(value) }
        }
    }

    public func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        storage.withLock { storage in
            storage.continuations[id] = continuation
            continuation.yield(storage.current)
        }
        continuation.onTermination = { [weak self] _ in
            self?.storage.withLock { _ = $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }
}
