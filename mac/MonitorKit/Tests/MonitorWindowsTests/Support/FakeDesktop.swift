import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorWindows

/// Шлагбаум для тестов: пока закрыт, `pass()` стоит; можно дождаться, что кто-то у него встал. Ожидание «кто-то дошёл» — со сроком
/// настоящего времени: код, пошедший мимо шлагбаума, даёт красный тест, а не вешает прогон (ожидание продолжения не прерывает и
/// `.timeLimit`, а прогон держит общий замок гейта).
actor Latch {
    private var isOpen = true
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var holdNext = 0

    func close() { isOpen = false }

    /// Задержать только СЛЕДУЮЩИЙ вызов (до `open()`); остальные проходят.
    func holdNextPass() { holdNext += 1 }

    func open() {
        isOpen = true
        let released = waiters
        waiters = []
        for waiter in released { waiter.resume() }
    }

    func pass() async {
        if holdNext > 0 {
            holdNext -= 1
        } else if isOpen {
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Возвращается, как только кто-то стоит у шлагбаума; не дождались за `timeout` — провал теста, и ожидание кончается.
    func waitForArrival(timeout: Duration = .seconds(30), sourceLocation: SourceLocation = #_sourceLocation) async {
        if await held(within: timeout) { return }
        Issue.record("у шлагбаума никто не встал за \(timeout): код пошёл мимо него", sourceLocation: sourceLocation)
    }

    /// Стоит ли кто-нибудь у шлагбаума прямо сейчас (задержан); ждёт до `timeout` настоящего времени. Прошедших раньше не считает:
    /// «задержан ли нужный вызов», а не «был ли вызов вообще». Иначе тест идёт дальше, не дождавшись, и задержанным оказывается
    /// его собственный следующий вызов, который уже никто не отпустит, — так висел прогон 20.10.2026.
    func held(within timeout: Duration) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while waiters.isEmpty {
            guard clock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }
}

/// Поддельный рабочий стол: окна с рамками, опись, перемещение и право. Настоящих окон не трогает.
/// Двигает окна так, как это сделало бы приложение: может не дать уменьшить окно ниже минимума или отказать.
final class FakeDesktop: WindowSource, WindowMover, PermissionProbe, DragProbe, DisplayAreaProvider, @unchecked Sendable {
    private struct State {
        var windows: [UInt64: LiveWindow] = [:]
        var running: Set<String> = []
        var deadPIDs: Set<Int32> = []
        var cgOnly: [CGOnlyWindow] = []
        var unresponsive: Set<String> = []
        var refusing: Set<UInt64> = []
        var minimumSizes: [String: CGSize] = [:]
        var moveCalls: [MoveRequest] = []
        /// Сколько перемещений дошло до конца (после шлагбаума), и сколько из них застали отмену своей задачи.
        var finishedMoves = 0
        var cancelledMoves = 0
        /// Как настоящий перемещатель: застигнутое отменой перемещение ничего не пишет.
        var stopsWhenCancelled = false
        /// Вызывается в начале каждого перемещения (до шлагбаума): тест может заглянуть в координатор, пока проход идёт.
        var onMove: (@Sendable (MoveRequest) async -> Void)?
        /// Вызывается посреди каждого опроса окон с его номером по счёту: тест может «сменить стол» во время опроса.
        var onScan: (@Sendable (Int) -> Void)?
        /// Ждущие, пока закончится столько-то перемещений.
        var finishWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
        var scanCount = 0
        var snapshotCount = 0
        var inventoryCount = 0
        /// Полная опись оконного сервера, если тест задал её сам; иначе она строится из окон и окон «только сервера».
        var inventory: [CGWindowEntry]?
        var trusted = true
        var dragIdle = 1_000.0
    }

    private let state = Mutex(State())
    let moveLatch = Latch()
    let scanLatch = Latch()
    /// Шлагбаум на пробу права: тест может остановить её посреди ожидания, пока меняется всё остальное.
    let permissionLatch = Latch()
    /// Шлагбаум на полную опись оконного сервера: пересчёт столов можно остановить посреди описи.
    let inventoryLatch = Latch()

    init(windows: [LiveWindow] = []) {
        state.withLock { state in
            for window in windows {
                state.windows[window.handle.token] = window
                state.running.insert(window.bundleID)
            }
        }
    }

    // MARK: Что видят тесты

    var moveCalls: [MoveRequest] { state.withLock { $0.moveCalls } }
    var scanCount: Int { state.withLock { $0.scanCount } }
    var snapshotCount: Int { state.withLock { $0.snapshotCount } }
    var inventoryCount: Int { state.withLock { $0.inventoryCount } }
    var finishedMoves: Int { state.withLock { $0.finishedMoves } }
    var cancelledMoves: Int { state.withLock { $0.cancelledMoves } }

    func frame(_ token: UInt64) -> CGRect? {
        state.withLock { $0.windows[token]?.frame }
    }

    func window(_ token: UInt64) -> LiveWindow? {
        state.withLock { $0.windows[token] }
    }

    // MARK: Что делают тесты с «миром»

    func setFrame(_ token: UInt64, _ frame: CGRect) {
        state.withLock { $0.windows[token]?.frame = frame }
    }

    func add(_ window: LiveWindow) {
        state.withLock { state in
            state.windows[window.handle.token] = window
            state.running.insert(window.bundleID)
            state.cgOnly.removeAll { $0.number == Int(window.handle.token) }
        }
    }

    func remove(_ token: UInt64) {
        state.withLock { $0.windows[token] = nil }
    }

    /// Процесс завершился: его окон в описи больше нет, и в списке запущенных процессов его тоже нет.
    func killProcess(_ pid: Int32) {
        state.withLock { state in
            state.deadPIDs.insert(pid)
            for (token, window) in state.windows where window.handle.pid == pid { state.windows[token] = nil }
        }
    }

    func setRunning(_ bundleID: String, _ running: Bool) {
        state.withLock { state in
            if running { state.running.insert(bundleID) } else { state.running.remove(bundleID) }
        }
    }

    func setUnresponsive(_ bundleID: String, _ unresponsive: Bool) {
        state.withLock { state in
            if unresponsive { state.unresponsive.insert(bundleID) } else { state.unresponsive.remove(bundleID) }
        }
    }

    func setCGOnly(_ windows: [CGOnlyWindow]) {
        state.withLock { $0.cgOnly = windows }
    }

    /// Полная опись оконного сервера (окна всех столов) — как её отдал бы оконный сервер; `nil` — строить из окон.
    func setInventory(_ entries: [CGWindowEntry]?) {
        state.withLock { $0.inventory = entries }
    }

    func setTrusted(_ trusted: Bool) {
        state.withLock { $0.trusted = trusted }
    }

    func setDragIdle(_ seconds: Double) {
        state.withLock { $0.dragIdle = seconds }
    }

    func setRefusing(_ token: UInt64, _ refusing: Bool) {
        state.withLock { state in
            if refusing { state.refusing.insert(token) } else { state.refusing.remove(token) }
        }
    }

    func setMinimumSize(_ bundleID: String, _ size: CGSize) {
        state.withLock { $0.minimumSizes[bundleID] = size }
    }

    func setStopsWhenCancelled(_ stops: Bool) {
        state.withLock { $0.stopsWhenCancelled = stops }
    }

    func setOnScan(_ hook: (@Sendable (Int) -> Void)?) {
        state.withLock { $0.onScan = hook }
    }

    func setOnMove(_ hook: (@Sendable (MoveRequest) async -> Void)?) {
        state.withLock { $0.onMove = hook }
    }

    /// Ждёт, пока не закончатся `count` перемещений (в том числе брошенные по потолку времени и дожившие до конца).
    /// Без опроса и без часов: перемещение само будит ждущих, когда дописало результат.
    func waitForFinishedMoves(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready = state.withLock { state -> Bool in
                if state.finishedMoves >= count { return true }
                state.finishWaiters.append((count, continuation))
                return false
            }
            if ready { continuation.resume() }
        }
    }

    // MARK: WindowSource

    func cgSnapshot() async -> CGWindowSnapshot {
        state.withLock { state in
            state.snapshotCount += 1
            let entries = state.windows.values.sorted { $0.handle.token < $1.handle.token }.map {
                CGWindowEntry(number: Int($0.handle.token), pid: $0.handle.pid, bounds: $0.frame)
            }
            return CGWindowSnapshot(entries: entries)
        }
    }

    /// Полная опись: заданная тестом, иначе окна Accessibility (на экране, если не свёрнуты) и окна «только сервера» (не на экране,
    /// кроме «на экране, но Accessibility не отдаёт»).
    func inventory() async -> [CGWindowEntry] {
        state.withLock { $0.inventoryCount += 1 }
        await inventoryLatch.pass()
        return state.withLock { state in
            if let inventory = state.inventory { return inventory }
            let visible = state.windows.values.sorted { $0.handle.token < $1.handle.token }.map {
                CGWindowEntry(number: Int($0.handle.token), pid: $0.handle.pid, bounds: $0.frame, bundleID: $0.bundleID, isOnScreen: !$0.isMinimized)
            }
            let serverOnly = state.cgOnly.map {
                CGWindowEntry(number: $0.number, pid: $0.pid, bounds: $0.bounds, bundleID: $0.bundleID, isOnScreen: $0.classification == .notExposed)
            }
            return visible + serverOnly
        }
    }

    func scan() async -> WindowScan {
        let (hook, count) = state.withLock { state -> ((@Sendable (Int) -> Void)?, Int) in
            state.scanCount += 1
            return (state.onScan, state.scanCount)
        }
        await scanLatch.pass()
        hook?(count)
        return state.withLock { state in
            // Как у настоящей склейки описи: окно Accessibility несёт номер своего окна сервера (здесь — номер окна стенда), и
            // не свёрнутые окна — на экране.
            let windows = state.windows.values
                .filter { !state.unresponsive.contains($0.bundleID) }
                .sorted { $0.handle.token < $1.handle.token }
                .map { window -> LiveWindow in
                    var numbered = window
                    numbered.windowNumber = numbered.windowNumber ?? Int(window.handle.token)
                    return numbered
                }
            let onScreen = Set(windows.filter { !$0.isMinimized }.compactMap(\.windowNumber))
                .union(state.cgOnly.filter { $0.classification == .notExposed }.map(\.number))
            return WindowScan(
                windows: windows,
                cgOnly: state.cgOnly,
                runningBundleIDs: state.running,
                // Как у настоящего опроса: запущены все приложения, в том числе те, чьи окна сейчас только на других столах.
                runningPIDs: Set(state.windows.values.map(\.handle.pid)).union(state.cgOnly.map(\.pid)).subtracting(state.deadPIDs),
                unresponsiveBundleIDs: state.unresponsive,
                appsScanned: state.running.count,
                windowServerCount: state.windows.count + state.cgOnly.count,
                onScreenNumbers: onScreen
            )
        }
    }

    // MARK: WindowMover

    func move(_ request: MoveRequest) async -> MoveResult {
        let hook = state.withLock { state -> (@Sendable (MoveRequest) async -> Void)? in
            state.moveCalls.append(request)
            return state.onMove
        }
        await hook?(request)
        await moveLatch.pass()
        let cancelled = Task.isCancelled
        // Запись положения и счётчик — под одним замком: ждущий, проснувшись, видит уже дописанное.
        let (result, due) = state.withLock { state -> (MoveResult, [CheckedContinuation<Void, Never>]) in
            let result = Self.apply(request, cancelled: cancelled, to: &state)
            state.finishedMoves += 1
            if cancelled { state.cancelledMoves += 1 }
            let due = state.finishWaiters.filter { $0.count <= state.finishedMoves }.map(\.continuation)
            state.finishWaiters.removeAll { $0.count <= state.finishedMoves }
            return (result, due)
        }
        for continuation in due { continuation.resume() }
        return result
    }

    private static func apply(_ request: MoveRequest, cancelled: Bool, to state: inout State) -> MoveResult {
        if cancelled, state.stopsWhenCancelled { return MoveResult(outcome: .refused) }
        guard var window = state.windows[request.handle.token] else { return MoveResult(outcome: .refused) }
        if state.unresponsive.contains(window.bundleID) { return MoveResult(outcome: .appUnresponsive) }
        if state.refusing.contains(request.handle.token) { return MoveResult(outcome: .refused, finalFrame: window.frame) }
        var target = request.target
        if let minimum = state.minimumSizes[window.bundleID] {
            target.size = CGSize(width: max(target.width, minimum.width), height: max(target.height, minimum.height))
        }
        window.frame = target
        state.windows[request.handle.token] = window
        let exact = FrameTolerance.standard.isWithin(target, of: request.target)
        return MoveResult(outcome: exact ? .moved : .clamped, finalFrame: target)
    }

    // MARK: Остальные порты

    func isTrusted() async -> Bool {
        await permissionLatch.pass()
        return state.withLock { $0.trusted }
    }

    func secondsSinceLastDrag() -> Double {
        state.withLock { $0.dragIdle }
    }

    func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea] {
        epoch.slots.mapValues { geometry in
            let bounds = geometry.bounds
            let visible = CGRect(x: bounds.minX, y: bounds.minY + Fixture.menuBar, width: bounds.width, height: bounds.height - Fixture.menuBar)
            return DisplayArea(bounds: bounds, visibleFrame: visible)
        }
    }
}

/// Типовая расстановка владельца: три окна на трёх панелях и те же окна, сгребённые на ноутбук.
enum Scenario {
    static let app = "com.example.notes"

    /// Где окна стоят «как надо» (по одному на левую, среднюю, правую панели).
    static func arranged() -> [LiveWindow] {
        [
            Fixture.live(1, app, title: "Один", frame: Fixture.frame(on: Fixture.left, x: 100, y: 100, width: 800, height: 600), pid: 501, ordinal: 0),
            Fixture.live(2, app, title: "Два", frame: Fixture.frame(on: Fixture.middle, x: 200, y: 150, width: 900, height: 700), pid: 501, ordinal: 1),
            Fixture.live(3, app, title: "Три", frame: Fixture.frame(on: Fixture.right, x: 300, y: 200, width: 1000, height: 800), pid: 501, ordinal: 2),
        ]
    }

    /// Те же окна после схлопывания на ноутбук.
    static func dumped() -> [LiveWindow] {
        arranged().enumerated().map { index, window in
            var moved = window
            moved.frame = CGRect(x: 40 + CGFloat(index) * 30, y: 60 + CGFloat(index) * 30, width: window.frame.width, height: window.frame.height)
            return moved
        }
    }

    /// Записи профиля, соответствующие `arranged()`.
    static func records() -> [WindowRecord] {
        arranged().map { window in
            let slot = SlotLookup.slot(containingCenterOf: window.frame, in: Fixture.slotBounds())!
            return WindowRecord(
                bundleID: window.bundleID, title: window.title, ordinal: window.ordinal,
                placement: Placement(frame: window.frame, slot: slot, displayBounds: Fixture.bounds[slot]!),
                lastSeen: Harness.startDate
            )
        }
    }

    static func document(fingerprint: String = "set-A", lastGood: [WindowRecord] = records(), pinned: [WindowRecord]? = nil) -> WindowsDocument {
        var document = WindowsDocument()
        document.withProfile(for: fingerprint) { profile in
            profile.updateLastGood(lastGood, at: Harness.startDate)
            if let pinned { profile.pin(pinned, at: Harness.startDate) }
        }
        return document
    }
}

/// Всё для сценариев координатора: поддельный стол, ручные часы, журнал в памяти, файл профилей во временной папке.
struct Harness {
    static let startDate = Date(timeIntervalSince1970: 1_760_000_000)

    let desktop: FakeDesktop
    let clock: TestClock
    let events: MemoryEventLog
    let dir: TempDir
    let storeURL: URL
    let coordinator: WindowCoordinator

    init(
        mode: WindowMode = .shadow,
        document: WindowsDocument? = Scenario.document(),
        windows: [LiveWindow] = Scenario.dumped(),
        settings: WindowSettings = Harness.settings(),
        rawStoreContents: String? = nil,
        desktops: (any DesktopSource)? = nil,
        screenSlots: (any ScreenSlotsSource)? = nil
    ) throws {
        dir = TempDir()
        storeURL = dir.file("windows.json")
        if let rawStoreContents {
            try Data(rawStoreContents.utf8).write(to: storeURL)
        } else if let document {
            try WindowsStore(url: storeURL).save(document)
        }
        desktop = FakeDesktop(windows: windows)
        clock = TestClock()
        events = MemoryEventLog()
        coordinator = WindowCoordinator(
            source: desktop, mover: desktop, permission: desktop, drag: desktop, areas: desktop, desktops: desktops ?? NoDesktops(),
            screenSlots: screenSlots ?? NoScreenSlots(),
            store: WindowsStore(url: storeURL), events: events, clock: clock,
            mode: mode, settings: settings, startDate: Self.startDate
        )
    }

    /// Настройки для тестов: восстановление стартует сразу после подтверждения набора.
    static func settings() -> WindowSettings {
        var settings = WindowSettings()
        settings.restoreSettleDelay = .zero
        return settings
    }

    /// Двигает часы и даёт выполниться всему, чей срок наступил.
    func advance(_ duration: Duration) async {
        await clock.advance(by: duration)
        await coordinator.drain()
    }

    /// Подтверждает набор экранов (эпоха `number`) и дожидается автоматического прохода.
    func verify(_ number: Int = 1, fingerprint: String = "set-A", complete: Bool = true) async {
        await coordinator.handle(phase: .verified(Fixture.epoch(number, fingerprint: fingerprint, complete: complete)))
        await coordinator.drain()
    }

    /// Двигает часы и берёт один такт координатора (дешёвая сводка, при открытых условиях — опрос).
    func tickAfter(_ duration: Duration = .seconds(2)) async {
        await clock.advance(by: duration)
        await coordinator.tick()
        await coordinator.drain()
    }

    func events(of kind: String) -> [LogEvent] {
        events.events.filter { $0.kind == kind }
    }

    func savedDocument() -> WindowsDocument {
        WindowsStore(url: storeURL).load().document
    }
}

/// Выполняет `body` с потолком настоящего времени; `false` — не уложилось (задача брошена и отменена). Для проверок «не ждёт чужого»:
/// зависшее ожидание продолжения не прерывают ни `.timeLimit`, ни отмена, а гонка с таймером — прерывает.
func finishes(within seconds: Double, _ body: @escaping @Sendable () async -> Void) async -> Bool {
    let done = Mutex(false)
    let task = Task {
        await body()
        done.withLock { $0 = true }
    }
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if done.withLock({ $0 }) { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    task.cancel()
    return done.withLock { $0 }
}

