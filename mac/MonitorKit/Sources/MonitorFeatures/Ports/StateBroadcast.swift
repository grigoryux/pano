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
    /// Очередь рассылки: значения уходят подписчикам в порядке `emit`, но не под `storage`. `yield` будит ждущего подписчика под
    /// замком его задачи, а отмена подписчика под тем же замком зовёт `onTermination`, которому нужен `storage`: рассылка под
    /// `storage` и отмена ждали бы друг друга вечно (поймано зависшим прогоном гейта 21.10.2026). Этот замок отмена не берёт.
    private let delivery = Mutex(())

    public init(_ initial: Element) {
        storage = Mutex(Storage(current: initial))
    }

    public var current: Element { storage.withLock { $0.current } }

    public func emit(_ value: Element) {
        delivery.withLock { _ in
            let subscribers = storage.withLock { storage in
                storage.current = value
                return Array(storage.continuations.values)
            }
            for continuation in subscribers { continuation.yield(value) }
        }
    }

    public func stream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        storage.withLock { storage in
            storage.continuations[id] = continuation
            // Под замком можно: поток только что создан, его никто не ждёт, будить некого. Зато текущее не обгонит новое из `emit`.
            continuation.yield(storage.current)
        }
        continuation.onTermination = { [weak self] _ in
            self?.storage.withLock { _ = $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }
}
