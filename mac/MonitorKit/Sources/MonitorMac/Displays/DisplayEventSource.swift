import AppKit
import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays

/// Куда C-колбэк CoreGraphics кладёт «намёки». Колбэк ничего не делает сам: только кладёт намёк в поток,
/// состояние потом перечитывается пробой. Колбэки НЕ обрамляют транзакцию (нет «конца»), могут приходить пачками
/// и из разных потоков.
private final class DisplayHintSink: Sendable {
    let continuation: AsyncStream<DisplayHint>.Continuation

    init(_ continuation: AsyncStream<DisplayHint>.Continuation) {
        self.continuation = continuation
    }
}

/// C-колбэк без захвата: контекст — указатель на `DisplayHintSink`.
private let displayReconfigurationCallback: CGDisplayReconfigurationCallBack = { displayID, flags, context in
    guard let context else { return }
    let sink = Unmanaged<DisplayHintSink>.fromOpaque(context).takeUnretainedValue()
    sink.continuation.yield(.reconfigure(flags: flags.rawValue, displayID: displayID))
}

/// Источник «намёков» для записи событий: колбэк перенастройки экранов и уведомления системы о сне и пробуждении.
/// Ничего не меняет в системе. `stop()` снимает колбэк и наблюдателей.
@MainActor
public final class DisplayEventSource {
    private let receivers: [any DisplayHintReceiver]
    private let onStart: @Sendable () async -> Void
    private var sink: DisplayHintSink?
    private var observers: [any NSObjectProtocol] = []
    private var consumer: Task<Void, Never>?

    /// - Parameters:
    ///   - receivers: кому раздавать намёки (журнал событий, координатор).
    ///   - onStart: что сделать при запуске до первого намёка (первый снимок журнала, загрузка раскладок).
    public init(receivers: [any DisplayHintReceiver], onStart: @escaping @Sendable () async -> Void = {}) {
        self.receivers = receivers
        self.onStart = onStart
    }

    public func start() {
        guard sink == nil else { return }
        let (stream, continuation) = AsyncStream<DisplayHint>.makeStream(bufferingPolicy: .unbounded)
        let sink = DisplayHintSink(continuation)
        self.sink = sink
        CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, Unmanaged.passUnretained(sink).toOpaque())

        let center = NSWorkspace.shared.notificationCenter
        let pairs: [(Notification.Name, PowerEvent)] = [
            (NSWorkspace.willSleepNotification, .sleep),
            (NSWorkspace.didWakeNotification, .wake),
            (NSWorkspace.screensDidSleepNotification, .screensSleep),
            (NSWorkspace.screensDidWakeNotification, .screensWake),
        ]
        for (name, event) in pairs {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { _ in
                continuation.yield(.power(event))
            })
        }

        let receivers = self.receivers
        let onStart = self.onStart
        consumer = Task.detached {
            await onStart()
            for await hint in stream {
                for receiver in receivers { await receiver.ingest(hint) }
            }
        }
    }

    public func stop() {
        if let sink {
            CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, Unmanaged.passUnretained(sink).toOpaque())
            sink.continuation.finish()
        }
        sink = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        consumer?.cancel()
        consumer = nil
    }
}
