import Foundation
import Synchronization

/// Запускает асинхронную работу из обычной (синхронной) самопроверки и ждёт её, КРУТЯ главный цикл событий:
/// без этого заход на главный поток (имена мониторов из `NSScreen`) никогда не выполнился бы — главный поток был бы занят ожиданием.
enum DisplaysRunLoopBridge {
    private final class Box: @unchecked Sendable {
        private let state = Mutex<Int32?>(nil)
        func set(_ value: Int32) { state.withLock { $0 = value } }
        var value: Int32? { state.withLock { $0 } }
    }

    static func runBlocking(_ work: @escaping @Sendable () async -> Int32) -> Int32 {
        let box = Box()
        Task { box.set(await work()) }
        while box.value == nil {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        return box.value ?? 1
    }
}
