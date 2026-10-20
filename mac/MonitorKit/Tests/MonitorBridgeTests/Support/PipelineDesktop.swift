import CoreGraphics
import Foundation
import MonitorWindows
import Synchronization

/// Подставной рабочий стол для сквозного сценария: окна с рамками, опись, перемещение, право. Настоящих окон не трогает.
final class PipelineDesktop: WindowSource, WindowMover, PermissionProbe, DragProbe, @unchecked Sendable {
    static let app = "com.example.notes"
    static let pid: Int32 = 501

    private struct State {
        var windows: [UInt64: LiveWindow]
        var moves: [MoveRequest] = []
    }

    private let state: Mutex<State>

    init(windows: [LiveWindow]) {
        state = Mutex(State(windows: Dictionary(uniqueKeysWithValues: windows.map { ($0.handle.token, $0) })))
    }

    /// Окно приложения заметок с рамкой `frame`.
    static func window(_ token: UInt64, _ frame: CGRect) -> LiveWindow {
        LiveWindow(
            handle: WindowHandle(pid: pid, token: token), bundleID: app, title: "Заметка \(token)", frame: frame, ordinal: Int(token) - 1)
    }

    func frame(_ token: UInt64) -> CGRect? { state.withLock { $0.windows[token]?.frame } }
    func setFrame(_ token: UInt64, _ frame: CGRect) { state.withLock { $0.windows[token]?.frame = frame } }
    var moves: [MoveRequest] { state.withLock { $0.moves } }

    // MARK: WindowSource

    func cgSnapshot() async -> CGWindowSnapshot {
        state.withLock { state in
            CGWindowSnapshot(entries: state.windows.values.sorted { $0.handle.token < $1.handle.token }.map {
                CGWindowEntry(number: Int($0.handle.token), pid: $0.handle.pid, bounds: $0.frame)
            })
        }
    }

    func scan() async -> WindowScan {
        state.withLock { state in
            WindowScan(
                windows: state.windows.values.sorted { $0.handle.token < $1.handle.token },
                runningBundleIDs: [Self.app], runningPIDs: [Self.pid], appsScanned: 1, windowServerCount: state.windows.count)
        }
    }

    // MARK: WindowMover

    func move(_ request: MoveRequest) async -> MoveResult {
        state.withLock { state in
            state.moves.append(request)
            guard var window = state.windows[request.handle.token] else { return MoveResult(outcome: .refused) }
            window.frame = request.target
            state.windows[request.handle.token] = window
            return MoveResult(outcome: .moved, finalFrame: request.target)
        }
    }

    // MARK: Остальные порты

    func isTrusted() async -> Bool { true }
    func secondsSinceLastDrag() -> Double { 1_000 }
}
