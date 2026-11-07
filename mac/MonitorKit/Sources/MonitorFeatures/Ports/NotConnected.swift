import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Службы-заглушки на случай, когда слои экранов и окон не подключены адаптерами. Они ничего не делают и честно говорят об этом
// словами для человека: «Не получилось начать следить за мониторами — перезапустите PANO», кнопки выключены. Живого поведения
// не изобретают.
// ═══════════════════════════════════════════════════════════════════════════════

public enum NotConnected {
    /// Причина у слоя экранов (с маленькой буквы: окно ставит заглавную само).
    public static let displaysReason = "не получилось начать следить за мониторами — перезапустите PANO"
    /// Причина у слоя окон.
    public static let windowsReason = "не получилось начать следить за окнами — перезапустите PANO"
}

public struct NotConnectedDisplays: DisplayControlling {
    public init() {}

    public func stateUpdates() -> AsyncStream<DisplayLayerState> {
        AsyncStream { continuation in
            continuation.yield(.unavailable(NotConnected.displaysReason))
        }
    }

    public func currentMonitors() async -> MonitorsCanvasModel { .empty }
    public func profiles() async -> [DisplayProfileSummary] { [] }
    public func saveCurrentLayout() async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func previewDiff() async -> LayoutDiff? { nil }
    public func applyNow() async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func setAutoApply(_ on: Bool) async {}
    public func setTuning(_ tuning: RestoreTuning) async {}
    public func deleteProfile(_ id: String) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func checkWrite(_ check: WriteCheck) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func modeOptions(for slot: SlotID) async -> [DisplayModeOption] { [] }
    public func setMode(_ optionID: String, for slot: SlotID) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func startDisplayLink() async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func installDisplayLink(progress: @escaping @Sendable (Double) -> Void) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func hideDuplicate(_ slot: SlotID) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func notDuplicate(_ slot: SlotID) async -> ActionResult { .failed(NotConnected.displaysReason) }
    public func showDuplicate(_ originalSlot: SlotID) async -> ActionResult { .failed(NotConnected.displaysReason) }
}

public struct NotConnectedWindows: WindowControlling {
    public init() {}

    public func stateUpdates() -> AsyncStream<WindowLayerState> {
        AsyncStream { continuation in
            continuation.yield(.unavailable(NotConnected.windowsReason))
        }
    }

    public func ghosts() async -> [WindowGhost] { [] }
    public func desks() async -> DesksSnapshot { .empty }
    public func setDesksWatched(_ watched: Bool) async {}
    public func saveWindows(pinned: Bool) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func restoreNow(dryRun: Bool) async -> WindowRestoreReport { WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0) }
    public func undo() async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func profileInfo() async -> [WindowProfileInfo] { [] }
    public func deleteWindows(setID: String) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func saveNewArrangement(named name: String) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func selectArrangement(_ id: String) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func renameArrangement(_ id: String, to name: String) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func deleteArrangement(_ id: String) async -> ActionResult { .failed(NotConnected.windowsReason) }
    public func adoptArrangements(from setID: String, selecting arrangementID: String?) async -> ActionResult { .failed(NotConnected.windowsReason) }
}

/// Проверка права, пока настоящей пробы нет: «не проверено», системный запрос не показывается.
/// Открытие настроек работает по-настоящему (это просто ссылка).
public struct NotConnectedPermissions: PermissionChecking {
    public init() {}

    public func probe() async -> PermissionState { .unknown }
    @MainActor public func requestFromOwnerAction() {}
}
