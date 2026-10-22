import CoreGraphics
import Foundation
import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Synchronization
import Testing

/// Подставная система: экраны, режимы, применение. Всё, что у настоящей системы делают CoreGraphics и WindowServer.
final class BridgeWorld: DisplayProbe, ModeCatalog, LayoutApplier, @unchecked Sendable {
    private struct Inner {
        var displays: [ObservedDisplay]
        var main: UInt32?
        var commits: [ApplyPlan] = []
        var failNext = 0
        /// Каталоги режимов с пометками системы (по номерам экранов); нет — режимов нет.
        var catalogs: [UInt32: [CatalogMode]] = [:]
    }

    private let state: Mutex<Inner>

    init(displays: [ObservedDisplay], main: UInt32? = 1) {
        state = Mutex(Inner(displays: displays, main: main))
    }

    func snapshot() async -> DisplaySnapshot {
        state.withLock { Screens.snapshot($0.displays, main: $0.main) }
    }

    func modes(for runtimeID: UInt32) async -> [ModeSpec] {
        state.withLock { ($0.catalogs[runtimeID] ?? []).map(\.spec) }
    }

    func catalog(for runtimeID: UInt32) async -> [CatalogMode] {
        state.withLock { $0.catalogs[runtimeID] ?? [] }
    }

    func setCatalog(_ catalog: [CatalogMode], for id: UInt32) { state.withLock { $0.catalogs[id] = catalog } }

    func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure> {
        state.withLock { inner in
            if inner.failNext > 0 {
                inner.failNext -= 1
                return .failure(.cg(step: "origin:левая", code: 1001))
            }
            for step in plan.modeSteps {
                if let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) {
                    inner.displays[index].mode = step.to
                    inner.displays[index].bounds.size = CGSize(width: step.to.width, height: step.to.height)
                }
            }
            for step in plan.originSteps {
                if let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) {
                    inner.displays[index].bounds.origin = step.to
                }
            }
            inner.commits.append(plan)
            inner.main = inner.displays.first { $0.bounds.origin == .zero }?.runtimeID
            return .success(())
        }
    }

    func set(_ displays: [ObservedDisplay], main: UInt32? = 1) {
        state.withLock {
            $0.displays = displays
            $0.main = main
        }
    }

    /// Система откажет на следующих `count` записях.
    func failNextCommits(_ count: Int) { state.withLock { $0.failNext = count } }

    var current: [ObservedDisplay] { state.withLock { $0.displays } }
    var commits: [ApplyPlan] { state.withLock { $0.commits } }

    func origin(of name: String) -> CGPoint? {
        current.first { $0.evidence.name == name }?.bounds.origin
    }
}

/// Стенд: ручные часы, подставной мир, настоящие хранилище, координатор и переводчик во временной папке.
final class BridgeHarness: @unchecked Sendable {
    let clock = ManualClock()
    let world: BridgeWorld
    let log = MemoryEventLog()
    let dir = TempDir()
    let store: LayoutStore
    let coordinator: DisplayCoordinator<ManualClock>
    let adapter: DisplayControlAdapter<ManualClock>
    let autoApplyCalls = Locked<[Bool]>([])
    /// «Стенные» часы переводчика (время в статусах); по умолчанию стоят на месте, тест может их подвинуть.
    let wallClock = Locked(Date(timeIntervalSince1970: 1_760_000_000))
    private let stateLog = Locked<[DisplayLayerState]>([])
    private let collector = Locked<Task<Void, Never>?>(nil)

    init(
        displays: [ObservedDisplay] = Screens.good(), layoutsFile: String? = nil, connections: (any DisplayConnectionProbing)? = nil,
        installer: (any DisplayLinkInstalling)? = nil
    ) {
        world = BridgeWorld(displays: displays)
        let url = dir.file("layouts.json")
        if let layoutsFile { try? Data(layoutsFile.utf8).write(to: url) }
        store = LayoutStore(url: url, sink: log, now: { Date(timeIntervalSince1970: 1_760_000_000) })
        coordinator = DisplayCoordinator(
            probe: world, modes: world, applier: world, store: store, sink: log, clock: clock,
            wallTime: { Date(timeIntervalSince1970: 1_760_000_000) })
        let calls = autoApplyCalls
        let wallClock = self.wallClock
        adapter = DisplayControlAdapter(
            coordinator: coordinator, store: store, probe: world, sink: log,
            wall: { wallClock.withLock { $0 } }, connections: connections, installer: installer,
            autoApplyChanged: { on in calls.withLock { $0.append(on) } })
        let stream = adapter.stateUpdates()
        let task = Task { [stateLog] in
            for await state in stream { stateLog.withLock { $0.append(state) } }
        }
        collector.withLock { $0 = task }
    }

    deinit {
        collector.withLock { $0?.cancel() }
        adapter.stop()
    }

    func advanceWall(by seconds: TimeInterval) { wallClock.withLock { $0 = $0.addingTimeInterval(seconds) } }

    var states: [DisplayLayerState] { stateLog.withLock { $0 } }
    var last: DisplayLayerState? { states.last }

    func start() async {
        adapter.start()
        await coordinator.start()
        await settle()
    }

    func settle() async {
        for _ in 0..<30 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(2))
    }

    /// Двигает часы шагами, давая задачам успеть между шагами.
    func drive(_ seconds: Double, step: Duration = .milliseconds(250)) async {
        let total = Duration.seconds(seconds)
        var elapsed = Duration.zero
        while elapsed < total {
            await settle()
            await clock.advance(by: step)
            elapsed += step
        }
        await settle()
    }

    func reconfigure(_ id: UInt32 = 1) async {
        await coordinator.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: id))
        await settle()
    }

    /// Запускает действие параллельно с ходом часов; когда оно вернулось, часы останавливаются. Не вернулось за `within` секунд
    /// НАСТОЯЩЕГО времени — тест падает по сроку (`Issue.record`), действие отменяется, итог — «не дождались», а не вечное ожидание
    /// под общим замком гейта (`.timeLimit` такое ожидание не прерывает).
    func call(within seconds: Double = 30, _ body: @escaping @Sendable () async -> ActionResult) async -> ActionResult {
        await finish(Task { await body() }, within: seconds, fallback: .failed("тест не дождался действия"))
    }

    /// Действие, которое обязано ответить СРАЗУ (отказ посреди другого действия): ждём ответа, не двигая часы, но не дольше `within`
    /// секунд настоящего времени — сломанный отказ (действие пошло ждать часов) даёт провал по сроку, а не зависание.
    func answer(within seconds: Double = 5, _ body: @escaping @Sendable () async -> ActionResult) async -> ActionResult {
        let task = Task { await body() }
        let result = Locked<ActionResult?>(nil)
        let watcher = Task { let value = await task.value; result.withLock { $0 = value } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if let value = result.withLock({ $0 }) { return value }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if let value = result.withLock({ $0 }) { return value }
        task.cancel()
        watcher.cancel()
        Issue.record("не ответило сразу (за \(Int(seconds)) с настоящего времени): ждёт часов, а должно было отказать")
        return .failed("тест не дождался ответа")
    }

    /// Дождаться уже запущенной задачи, ведя часы, — с тем же потолком настоящего времени.
    func finish<T: Sendable>(_ task: Task<T, Never>, within seconds: Double = 30, fallback: T) async -> T {
        let result = Locked<T?>(nil)
        let watcher = Task { let value = await task.value; result.withLock { $0 = value } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if let value = result.withLock({ $0 }) { return value }
            await settle()
            await clock.advance(by: .milliseconds(500))
        }
        if let value = result.withLock({ $0 }) { return value }
        task.cancel()
        watcher.cancel()
        Issue.record("не дождались за \(Int(seconds)) с настоящего времени")
        return fallback
    }
}
