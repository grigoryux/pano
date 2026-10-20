import CoreGraphics
import Foundation
import MonitorWindows

/// Сколько секунд прошло с последнего перетаскивания мышью. Пока левая кнопка зажата — 0 (окно ещё тащат, даже если
/// мышь на миг замерла). Только считывает счётчики сессии: событий не создаёт и не отправляет, права на мониторинг ввода
/// не требует.
public struct CGDragProbe: DragProbe {
    public init() {}

    public func secondsSinceLastDrag() -> Double {
        let state = CGEventSourceStateID.combinedSessionState
        if CGEventSource.buttonState(state, button: .left) { return 0 }
        let seconds = CGEventSource.secondsSinceLastEventType(state, eventType: .leftMouseDragged)
        return seconds.isFinite && seconds >= 0 ? seconds : 0
    }
}
