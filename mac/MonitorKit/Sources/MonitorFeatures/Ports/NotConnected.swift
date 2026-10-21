import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// «Слой не подключён»: службы-заглушки для настоящей программы, пока слои экранов и окон не подключены адаптерами.
// Они ничего не делают и честно говорят об этом: общее состояние — «ошибка: слой не подключён», кнопки выключены.
// Живого поведения не изобретают.
// ═══════════════════════════════════════════════════════════════════════════════

public enum NotConnected {
    public static let reason = "слой не подключён"
}

public struct NotConnectedDisplays: DisplayControlling {
    public init() {}

    public func stateUpdates() -> AsyncStream<DisplayLayerState> {
        AsyncStream { continuation in
            continuation.yield(.unavailable(NotConnected.reason))
        }
    }

    public func currentMonitors() async -> MonitorsCanvasModel { .empty }
    public func profiles() async -> [DisplayProfileSummary] { [] }
    public func saveCurrentLayout() async -> ActionResult { .failed(NotConnected.reason) }
    public func previewDiff() async -> LayoutDiff? { nil }
    public func applyNow() async -> ActionResult { .failed(NotConnected.reason) }
    public func setAutoApply(_ on: Bool) async {}
    public func setTuning(_ tuning: RestoreTuning) async {}
    public func deleteProfile(_ id: String) async -> ActionResult { .failed(NotConnected.reason) }
    public func checkWrite(_ check: WriteCheck) async -> ActionResult { .failed(NotConnected.reason) }
    public func modeOptions(for slot: SlotID) async -> [DisplayModeOption] { [] }
    public func setMode(_ optionID: String, for slot: SlotID) async -> ActionResult { .failed(NotConnected.reason) }
    public func startDisplayLink() async -> ActionResult { .failed(NotConnected.reason) }
}

public struct NotConnectedWindows: WindowControlling {
    public init() {}

    public func stateUpdates() -> AsyncStream<WindowLayerState> {
        AsyncStream { continuation in
            continuation.yield(.unavailable(NotConnected.reason))
        }
    }

    public func ghosts() async -> [WindowGhost] { [] }
    public func desks() async -> DesksSnapshot { .empty }
    public func setDesksWatched(_ watched: Bool) async {}
    public func saveWindows(pinned: Bool) async -> ActionResult { .failed(NotConnected.reason) }
    public func restoreNow(dryRun: Bool) async -> WindowRestoreReport { WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0) }
    public func undo() async -> ActionResult { .failed(NotConnected.reason) }
    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult { .failed(NotConnected.reason) }
    public func profileInfo() async -> [WindowProfileInfo] { [] }
    public func deleteWindows(setID: String) async -> ActionResult { .failed(NotConnected.reason) }
    public func saveNewArrangement(named name: String) async -> ActionResult { .failed(NotConnected.reason) }
    public func selectArrangement(_ id: String) async -> ActionResult { .failed(NotConnected.reason) }
    public func renameArrangement(_ id: String, to name: String) async -> ActionResult { .failed(NotConnected.reason) }
    public func deleteArrangement(_ id: String) async -> ActionResult { .failed(NotConnected.reason) }
}

/// Проверка права, пока настоящей пробы нет: «не проверено», системный запрос не показывается.
/// Открытие настроек работает по-настоящему (это просто ссылка).
public struct NotConnectedPermissions: PermissionChecking {
    public init() {}

    public func probe() async -> PermissionState { .unknown }
    @MainActor public func requestFromOwnerAction() {}
}
