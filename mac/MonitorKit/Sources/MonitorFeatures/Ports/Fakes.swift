import Foundation
import MonitorCore
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Подставные службы: ими управляют тесты и листы состояний. Всё в памяти, ни экрана, ни окон, ни системы.
// Каждая запоминает вызовы (`calls`) — по ним тесты проверяют, что нажатие дошло до нужной службы и ровно один раз.
// ═══════════════════════════════════════════════════════════════════════════════

/// Ворота: пока закрыты, служба «думает». Тесты видят состояние «идёт действие» и проверяют, что второе
/// нажатие в это время ничего не запускает.
public actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func open() {
        isOpen = true
        let all = waiters
        waiters.removeAll()
        for waiter in all { waiter.resume() }
    }
}

// MARK: - Экраны

public final class FakeDisplayControl: DisplayControlling, @unchecked Sendable {
    public enum Call: Sendable, Equatable {
        case saveCurrentLayout
        case previewDiff
        case applyNow
        case setAutoApply(Bool)
        case setTuning(RestoreTuning)
        case deleteProfile(String)
        case checkWrite(WriteCheck)
    }

    private struct Config {
        var monitors: MonitorsCanvasModel
        var profiles: [DisplayProfileSummary]
        var diff: LayoutDiff?
        var saveResult: ActionResult = .done(count: 4)
        var applyResult: ActionResult = .done()
        var deleteResult: ActionResult = .done()
        var checkResult: ActionResult = .done(message: "Запись раскладки работает")
        var checkGate: Gate?
        var applyGate: Gate?
        var calls: [Call] = []
    }

    private let broadcast: StateBroadcast<DisplayLayerState>
    private let config: Mutex<Config>

    public init(
        state: DisplayLayerState = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
        monitors: MonitorsCanvasModel = MonitorFixtures.completeSet,
        profiles: [DisplayProfileSummary] = MonitorFixtures.profiles()
    ) {
        broadcast = StateBroadcast(state)
        config = Mutex(Config(monitors: monitors, profiles: profiles, diff: MonitorFixtures.swappedDiff))
    }

    // Управление из тестов.
    public var state: DisplayLayerState { broadcast.current }
    public func emit(_ state: DisplayLayerState) { broadcast.emit(state) }

    public var monitors: MonitorsCanvasModel {
        get { config.withLock { $0.monitors } }
        set { config.withLock { $0.monitors = newValue } }
    }

    public var profileList: [DisplayProfileSummary] {
        get { config.withLock { $0.profiles } }
        set { config.withLock { $0.profiles = newValue } }
    }

    public var diff: LayoutDiff? {
        get { config.withLock { $0.diff } }
        set { config.withLock { $0.diff = newValue } }
    }

    public var saveResult: ActionResult {
        get { config.withLock { $0.saveResult } }
        set { config.withLock { $0.saveResult = newValue } }
    }

    public var applyResult: ActionResult {
        get { config.withLock { $0.applyResult } }
        set { config.withLock { $0.applyResult = newValue } }
    }

    public var deleteResult: ActionResult {
        get { config.withLock { $0.deleteResult } }
        set { config.withLock { $0.deleteResult = newValue } }
    }

    public var checkResult: ActionResult {
        get { config.withLock { $0.checkResult } }
        set { config.withLock { $0.checkResult = newValue } }
    }

    /// «Проверка записи» ждёт, пока ворота не откроют.
    public var checkGate: Gate? {
        get { config.withLock { $0.checkGate } }
        set { config.withLock { $0.checkGate = newValue } }
    }

    /// «Применить сейчас» ждёт, пока ворота не откроют.
    public var applyGate: Gate? {
        get { config.withLock { $0.applyGate } }
        set { config.withLock { $0.applyGate = newValue } }
    }

    public var calls: [Call] { config.withLock { $0.calls } }

    private func record(_ call: Call) { config.withLock { $0.calls.append(call) } }

    // DisplayControlling
    public func stateUpdates() -> AsyncStream<DisplayLayerState> { broadcast.stream() }
    public func currentMonitors() async -> MonitorsCanvasModel { monitors }
    public func profiles() async -> [DisplayProfileSummary] { profileList }

    public func saveCurrentLayout() async -> ActionResult {
        record(.saveCurrentLayout)
        return saveResult
    }

    public func previewDiff() async -> LayoutDiff? {
        record(.previewDiff)
        return diff
    }

    public func applyNow() async -> ActionResult {
        record(.applyNow)
        if let gate = applyGate { await gate.wait() }
        return applyResult
    }

    public func setAutoApply(_ on: Bool) async { record(.setAutoApply(on)) }
    public func setTuning(_ tuning: RestoreTuning) async { record(.setTuning(tuning)) }

    public func checkWrite(_ check: WriteCheck) async -> ActionResult {
        record(.checkWrite(check))
        if let gate = checkGate { await gate.wait() }
        return checkResult
    }

    public func deleteProfile(_ id: String) async -> ActionResult {
        record(.deleteProfile(id))
        let result = deleteResult
        if result.isSuccess { config.withLock { $0.profiles.removeAll { $0.id == id } } }
        return result
    }
}

// MARK: - Окна

public final class FakeWindowControl: WindowControlling, @unchecked Sendable {
    public enum Call: Sendable, Equatable {
        case saveWindows(pinned: Bool)
        case restoreNow(dryRun: Bool)
        case undo
        case moveGhost(String, GhostPlacement)
        case deleteWindows(String)
    }

    private struct Config {
        var ghosts: [WindowGhost]
        var desks: DesksSnapshot = MonitorFixtures.desks()
        var info: [WindowProfileInfo]
        var saveResult: ActionResult = .done(count: 9)
        var undoResult: ActionResult = .done(count: 9)
        var moveResult: ActionResult = .done()
        var deleteResult: ActionResult = .done()
        var dryRunReport = WindowRestoreReport(dryRun: true, planned: 9, moved: 0)
        var restoreReport = WindowRestoreReport(dryRun: false, planned: 9, moved: 9)
        var calls: [Call] = []
        var watchChanges: [Bool] = []
    }

    private let broadcast: StateBroadcast<WindowLayerState>
    private let config: Mutex<Config>

    public init(
        state: WindowLayerState = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false),
        ghosts: [WindowGhost] = MonitorFixtures.windowGhosts(),
        info: [WindowProfileInfo] = MonitorFixtures.windowProfiles()
    ) {
        broadcast = StateBroadcast(state)
        config = Mutex(Config(ghosts: ghosts, info: info))
    }

    public var state: WindowLayerState { broadcast.current }
    public func emit(_ state: WindowLayerState) { broadcast.emit(state) }

    public var ghostList: [WindowGhost] {
        get { config.withLock { $0.ghosts } }
        set { config.withLock { $0.ghosts = newValue } }
    }

    public var desksSnapshot: DesksSnapshot {
        get { config.withLock { $0.desks } }
        set { config.withLock { $0.desks = newValue } }
    }

    public var infoList: [WindowProfileInfo] {
        get { config.withLock { $0.info } }
        set { config.withLock { $0.info = newValue } }
    }

    public var saveResult: ActionResult {
        get { config.withLock { $0.saveResult } }
        set { config.withLock { $0.saveResult = newValue } }
    }

    public var undoResult: ActionResult {
        get { config.withLock { $0.undoResult } }
        set { config.withLock { $0.undoResult = newValue } }
    }

    public var moveResult: ActionResult {
        get { config.withLock { $0.moveResult } }
        set { config.withLock { $0.moveResult = newValue } }
    }

    public var deleteResult: ActionResult {
        get { config.withLock { $0.deleteResult } }
        set { config.withLock { $0.deleteResult = newValue } }
    }

    public var dryRunReport: WindowRestoreReport {
        get { config.withLock { $0.dryRunReport } }
        set { config.withLock { $0.dryRunReport = newValue } }
    }

    public var restoreReport: WindowRestoreReport {
        get { config.withLock { $0.restoreReport } }
        set { config.withLock { $0.restoreReport = newValue } }
    }

    public var calls: [Call] { config.withLock { $0.calls } }

    private func record(_ call: Call) { config.withLock { $0.calls.append(call) } }

    // WindowControlling
    public func stateUpdates() -> AsyncStream<WindowLayerState> { broadcast.stream() }
    public func ghosts() async -> [WindowGhost] { ghostList }
    public func desks() async -> DesksSnapshot { desksSnapshot }
    /// Окно программы сказало «открыто/закрыто» (отдельно от `calls`: это не действие владельца).
    public var desksWatchChanges: [Bool] { config.withLock { $0.watchChanges } }
    public func setDesksWatched(_ watched: Bool) async { config.withLock { $0.watchChanges.append(watched) } }
    public func profileInfo() async -> [WindowProfileInfo] { infoList }

    public func saveWindows(pinned: Bool) async -> ActionResult {
        record(.saveWindows(pinned: pinned))
        return saveResult
    }

    public func restoreNow(dryRun: Bool) async -> WindowRestoreReport {
        record(.restoreNow(dryRun: dryRun))
        return dryRun ? dryRunReport : restoreReport
    }

    public func undo() async -> ActionResult {
        record(.undo)
        return undoResult
    }

    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult {
        record(.moveGhost(id, placement))
        let result = moveResult
        if result.isSuccess {
            config.withLock { config in
                guard let index = config.ghosts.firstIndex(where: { $0.id == id }) else { return }
                config.ghosts[index].slot = placement.slot
                config.ghosts[index].fraction = placement.fraction
                config.ghosts[index].state = .willMove
            }
        }
        return result
    }

    public func deleteWindows(setID: String) async -> ActionResult {
        record(.deleteWindows(setID))
        let result = deleteResult
        if result.isSuccess { config.withLock { $0.info.removeAll { $0.setID == setID } } }
        return result
    }
}

// MARK: - Право

public final class FakePermissionChecker: PermissionChecking, @unchecked Sendable {
    private struct Storage {
        var state: PermissionState
        var probeStarts = 0
        var probes = 0
        var requests = 0
        var settingsOpened = 0
        var probeGate: Gate?
    }

    private let storage: Mutex<Storage>

    public init(_ state: PermissionState = .granted) {
        storage = Mutex(Storage(state: state))
    }

    /// Что вернёт следующая проба. Тест «выдаёт право» этой строкой, как владелец в системных настройках.
    public var state: PermissionState {
        get { storage.withLock { $0.state } }
        set { storage.withLock { $0.state = newValue } }
    }

    /// Проба ждёт, пока ворота не откроют (видно «идёт проба»).
    public var probeGate: Gate? {
        get { storage.withLock { $0.probeGate } }
        set { storage.withLock { $0.probeGate = newValue } }
    }

    /// Сколько проб начато (в том числе ещё не закончившихся: ждущих ворота).
    public var probeStartCount: Int { storage.withLock { $0.probeStarts } }
    /// Сколько раз проверяли (проба тихая).
    public var probeCount: Int { storage.withLock { $0.probes } }
    /// Сколько раз показывали системный запрос — только по нажатию владельца.
    public var requestCount: Int { storage.withLock { $0.requests } }
    public var settingsOpenCount: Int { storage.withLock { $0.settingsOpened } }

    public func probe() async -> PermissionState {
        let gate = storage.withLock { storage -> Gate? in
            storage.probeStarts += 1
            return storage.probeGate
        }
        if let gate { await gate.wait() }
        return storage.withLock {
            $0.probes += 1
            return $0.state
        }
    }

    @MainActor public func requestFromOwnerAction() {
        storage.withLock { $0.requests += 1 }
    }

    @MainActor public func openAccessibilitySettings() {
        storage.withLock { $0.settingsOpened += 1 }
    }
}

// MARK: - Вход при загрузке

@MainActor
public final class FakeLoginItem: LoginItemControlling {
    public private(set) var state: LoginItemState
    public private(set) var setCalls: [Bool] = []
    public private(set) var refreshCount = 0
    /// Если задано, `set` не получается и показывает этот текст.
    public var failure: String?

    public init(enabled: Bool = false) {
        state = LoginItemState(enabled: enabled)
    }

    public func set(_ on: Bool) {
        setCalls.append(on)
        if let failure {
            state = LoginItemState(enabled: state.enabled, problem: failure)
        } else {
            state = LoginItemState(enabled: on)
        }
    }

    public func refresh() {
        refreshCount += 1
    }
}

// MARK: - Журнал

public final class FakeJournal: EventJournal, @unchecked Sendable {
    private struct Storage {
        var events: [LogEvent]
        var reads = 0
    }

    private let storage: Mutex<Storage>

    public init(_ events: [LogEvent] = []) {
        storage = Mutex(Storage(events: events))
    }

    public var events: [LogEvent] {
        get { storage.withLock { $0.events } }
        set { storage.withLock { $0.events = newValue } }
    }

    public var readCount: Int { storage.withLock { $0.reads } }

    public func append(_ event: LogEvent) { storage.withLock { $0.events.append(event) } }

    public func recent(limit: Int) async -> [LogEvent] {
        storage.withLock {
            $0.reads += 1
            return Array($0.events.suffix(max(0, limit)))
        }
    }
}
