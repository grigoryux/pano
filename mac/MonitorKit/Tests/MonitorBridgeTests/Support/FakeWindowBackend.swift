import Foundation
import MonitorBridge
import MonitorWindows

/// Подставной слой окон: тест выдаёт ему состояния и итоги, а он запоминает, что у него просили.
final class FakeWindowBackend: WindowLayerBackend, @unchecked Sendable {
    struct State {
        var status = MonitorWindows.WindowStatus()
        var save = SaveReport(outcome: .saved, records: 7)
        var restore = RestoreReport(outcome: .applied)
        var undo = UndoReport(outcome: .undone)
        var modes: [WindowMode] = []
        var calls: [String] = []
    }

    let statuses: AsyncStream<MonitorWindows.WindowStatus>
    private let continuation: AsyncStream<MonitorWindows.WindowStatus>.Continuation
    private let state = Locked(State())

    init() {
        (statuses, continuation) = AsyncStream.makeStream(of: MonitorWindows.WindowStatus.self, bufferingPolicy: .unbounded)
    }

    func emit(_ status: MonitorWindows.WindowStatus) {
        state.withLock { $0.status = status }
        continuation.yield(status)
    }

    func status() async -> MonitorWindows.WindowStatus { state.withLock { $0.status } }

    func saveNow(pinned: Bool) async -> SaveReport {
        state.withLock {
            $0.calls.append("save(pinned: \(pinned))")
            return $0.save
        }
    }

    func restoreNow(dryRun: Bool) async -> RestoreReport {
        state.withLock {
            $0.calls.append("restore(dryRun: \(dryRun))")
            return $0.restore
        }
    }

    func undoLastRestore() async -> UndoReport {
        state.withLock {
            $0.calls.append("undo")
            return $0.undo
        }
    }

    func setMode(_ mode: WindowMode) async {
        state.withLock {
            $0.modes.append(mode)
            $0.calls.append("mode(\(mode.rawValue))")
        }
    }

    // Управление из тестов.
    func set(save report: SaveReport) { state.withLock { $0.save = report } }
    func set(restore report: RestoreReport) { state.withLock { $0.restore = report } }
    func set(undo report: UndoReport) { state.withLock { $0.undo = report } }
    var calls: [String] { state.withLock { $0.calls } }
    var modes: [WindowMode] { state.withLock { $0.modes } }
}
