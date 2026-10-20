import Foundation
import MonitorWindows

/// ЕДИНСТВЕННАЯ настоящая реализация записи в окна чужих программ. Её вызывает только координатор слоя окон в
/// активном режиме или по явной кнопке владельца; тесты и гейт используют подделку. Всё общение с приложением идёт в
/// его собственном акторе (`AppAX`): положение, размер, положение; чтение результата через 120 мс; повторы; отчёт
/// «встало / ограничено / отказ / не отвечает».
public final class AXWindowMover: WindowMover {
    private let registry: AXRegistry

    init(registry: AXRegistry) {
        self.registry = registry
    }

    public func move(_ request: MoveRequest) async -> MoveResult {
        // Окно, которого не было в описи (или приложения уже нет), двигать нечем.
        guard let entry = registry.existingEntry(for: request.handle.pid) else { return MoveResult(outcome: .refused) }
        let acquired = entry.inFlight.withLock { busy -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard acquired else { return MoveResult(outcome: .appUnresponsive) }  // прошлое обращение ещё висит
        defer { entry.inFlight.withLock { $0 = false } }
        return await entry.ax.move(token: request.handle.token, to: request.target)
    }
}
