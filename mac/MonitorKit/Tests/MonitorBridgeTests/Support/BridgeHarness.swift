import CoreGraphics
import Foundation
import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Synchronization

/// Подставная система: экраны, режимы, применение. Всё, что у настоящей системы делают CoreGraphics и WindowServer.
final class BridgeWorld: DisplayProbe, ModeCatalog, LayoutApplier, @unchecked Sendable {
    private struct Inner {
        var displays: [ObservedDisplay]
        var main: UInt32?
        var commits: [ApplyPlan] = []
    }

    private let state: Mutex<Inner>

    init(displays: [ObservedDisplay], main: UInt32? = 1) {
        state = Mutex(Inner(displays: displays, main: main))
    }

    func snapshot() async -> DisplaySnapshot {
        state.withLock { Screens.snapshot($0.displays, main: $0.main) }
    }

    func modes(for runtimeID: UInt32) async -> [ModeSpec] { [] }

    func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure> {
        state.withLock { inner in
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
    private let stateLog = Locked<[DisplayLayerState]>([])
    private let collector = Locked<Task<Void, Never>?>(nil)

    init(displays: [ObservedDisplay] = Screens.good(), layoutsFile: String? = nil) {
        world = BridgeWorld(displays: displays)
        let url = dir.file("layouts.json")
        if let layoutsFile { try? Data(layoutsFile.utf8).write(to: url) }
        store = LayoutStore(url: url, sink: log, now: { Date(timeIntervalSince1970: 1_760_000_000) })
        coordinator = DisplayCoordinator(
            probe: world, modes: world, applier: world, store: store, sink: log, clock: clock,
            wallTime: { Date(timeIntervalSince1970: 1_760_000_000) })
        let calls = autoApplyCalls
        adapter = DisplayControlAdapter(
            coordinator: coordinator, store: store, probe: world, sink: log,
            wall: { Date(timeIntervalSince1970: 1_760_000_000) },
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

    /// Запускает действие параллельно с ходом часов; когда оно вернулось, часы останавливаются.
    func call<T: Sendable>(_ body: @escaping @Sendable () async -> T) async -> T {
        let done = Locked(false)
        let task = Task { () -> T in
            let value = await body()
            done.withLock { $0 = true }
            return value
        }
        for _ in 0..<600 {
            if done.withLock({ $0 }) { break }
            await settle()
            await clock.advance(by: .milliseconds(500))
        }
        return await task.value
    }
}
