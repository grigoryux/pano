import AppKit
import Foundation
import MonitorWindows
import Synchronization

/// События рабочей среды для слоя окон: смена рабочего стола, запуск приложения, сон и пробуждение. Только слушает
/// `NSWorkspace`, ничего не делает с окнами и не выходит на передний план. Поток закрывается, когда объект уничтожен.
public final class WorkspaceTriggers: Sendable {
    public let stream: AsyncStream<WindowTrigger>
    private let observers: Mutex<[any NSObjectProtocol]>

    public init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        let (stream, continuation) = AsyncStream<WindowTrigger>.makeStream(of: WindowTrigger.self, bufferingPolicy: .unbounded)
        self.stream = stream
        var tokens: [any NSObjectProtocol] = []
        tokens.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: nil) { _ in
            continuation.yield(.activeSpaceChanged)
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let bundleID = app?.bundleIdentifier { continuation.yield(.appLaunched(bundleID: bundleID)) }
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            continuation.yield(.wake)
        })
        tokens.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in
            continuation.yield(.willSleep)
        })
        self.observers = Mutex(tokens)
        self.center = center
        self.continuation = continuation
    }

    private let center: NotificationCenter
    private let continuation: AsyncStream<WindowTrigger>.Continuation

    deinit {
        for token in observers.withLock({ $0 }) { center.removeObserver(token) }
        continuation.finish()
    }
}
