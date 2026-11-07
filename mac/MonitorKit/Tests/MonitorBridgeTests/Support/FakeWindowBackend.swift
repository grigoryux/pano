import CoreGraphics
import Foundation
import MonitorCore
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
        var ghostRecords: [GhostRecord] = []
        var desksReport = DesksReport.empty
        var watched: [Bool] = []
        var movePlacementResult = true
        var deleteResult = false
        var newArrangement = SaveReport(outcome: .saved, records: 5)
        var arrangementOutcome = ArrangementOutcome.done
        var adopt = AdoptReport(outcome: .adopted, arrangements: 2, selectedID: "copy-1")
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

    func ghosts() async -> [GhostRecord] { state.withLock { $0.ghostRecords } }

    func desks() async -> DesksReport { state.withLock { $0.desksReport } }

    func setDesksWatched(_ watched: Bool) async { state.withLock { $0.watched.append(watched) } }

    func movePlacement(recordID: UUID, slot: SlotID, frac: CGRect) async -> Bool {
        state.withLock {
            $0.calls.append("movePlacement(\(recordID.uuidString), \(slot.rawValue), \(frac.minX),\(frac.minY),\(frac.width),\(frac.height))")
            return $0.movePlacementResult
        }
    }

    func deleteProfile(fingerprint: String) async -> Bool {
        state.withLock {
            $0.calls.append("deleteProfile(\(fingerprint))")
            return $0.deleteResult
        }
    }

    func saveNewArrangement(named name: String) async -> SaveReport {
        state.withLock {
            $0.calls.append("saveNewArrangement")  // имя — текст владельца: в журнал вызовов стенда не пишется
            return $0.newArrangement
        }
    }

    func selectArrangement(_ id: String) async -> ArrangementOutcome {
        state.withLock {
            $0.calls.append("selectArrangement(\(id))")
            return $0.arrangementOutcome
        }
    }

    func renameArrangement(_ id: String, to name: String) async -> ArrangementOutcome {
        state.withLock {
            $0.calls.append("renameArrangement(\(id))")
            return $0.arrangementOutcome
        }
    }

    func deleteArrangement(_ id: String) async -> ArrangementOutcome {
        state.withLock {
            $0.calls.append("deleteArrangement(\(id))")
            return $0.arrangementOutcome
        }
    }

    func adoptArrangements(from source: String, selecting arrangementID: String?) async -> AdoptReport {
        state.withLock {
            $0.calls.append("adoptArrangements(\(source), \(arrangementID ?? "nil"))")
            return $0.adopt
        }
    }

    // Управление из тестов.
    func set(adopt report: AdoptReport) { state.withLock { $0.adopt = report } }
    func set(newArrangement report: SaveReport) { state.withLock { $0.newArrangement = report } }
    func set(arrangementOutcome outcome: ArrangementOutcome) { state.withLock { $0.arrangementOutcome = outcome } }
    func set(save report: SaveReport) { state.withLock { $0.save = report } }
    func set(restore report: RestoreReport) { state.withLock { $0.restore = report } }
    func set(undo report: UndoReport) { state.withLock { $0.undo = report } }
    func set(ghosts records: [GhostRecord]) { state.withLock { $0.ghostRecords = records } }
    func set(desks report: DesksReport) { state.withLock { $0.desksReport = report } }
    func set(movePlacementResult result: Bool) { state.withLock { $0.movePlacementResult = result } }
    func set(deleteResult result: Bool) { state.withLock { $0.deleteResult = result } }
    var calls: [String] { state.withLock { $0.calls } }
    var modes: [WindowMode] { state.withLock { $0.modes } }
    /// Что окно программы говорило слою: открыто (`true`) или закрыто (отдельно от `calls`: это не действие владельца).
    var watched: [Bool] { state.withLock { $0.watched } }
}
