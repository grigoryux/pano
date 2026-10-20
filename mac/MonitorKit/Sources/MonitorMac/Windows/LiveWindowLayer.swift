import Foundation
import MonitorCore
import MonitorWindows

/// Настоящие порты слоя окон одним набором. Опись и перемещатель делят одну таблицу приложений: перемещатель находит
/// окна, которые увидела опись.
public struct LiveWindowPorts: Sendable {
    public let source: AXWindowSource
    public let mover: AXWindowMover
    public let permission: AXPermissionProbe
    public let drag: CGDragProbe
    public let areas: ScreenAreaProvider

    public init() {
        let registry = AXRegistry()
        source = AXWindowSource(registry: registry)
        mover = AXWindowMover(registry: registry)
        permission = AXPermissionProbe()
        drag = CGDragProbe()
        areas = ScreenAreaProvider()
    }
}

/// Сборка слоя окон для оболочки приложения (этап M4): настоящие порты, файл `windows.json` и журнал.
/// Режим тени по умолчанию — окна не двигаются, пока владелец не включит автовосстановление.
///
///     let layer = LiveWindowLayer.make(paths: .live(), events: log)
///     Task { await layer.coordinator.run(phases: displayPhases, triggers: layer.triggers.stream) }
public struct LiveWindowLayer: Sendable {
    public let coordinator: WindowCoordinator
    public let triggers: WorkspaceTriggers

    public static func make(
        paths: MonitorPaths,
        events: any EventSink,
        mode: WindowMode = .shadow,
        settings: WindowSettings = WindowSettings()
    ) -> LiveWindowLayer {
        let ports = LiveWindowPorts()
        let coordinator = WindowCoordinator(
            source: ports.source,
            mover: ports.mover,
            permission: ports.permission,
            drag: ports.drag,
            areas: ports.areas,
            store: WindowsStore(url: paths.windowsFile),
            events: events,
            clock: ContinuousClock(),
            mode: mode,
            settings: settings
        )
        return LiveWindowLayer(coordinator: coordinator, triggers: WorkspaceTriggers())
    }
}
