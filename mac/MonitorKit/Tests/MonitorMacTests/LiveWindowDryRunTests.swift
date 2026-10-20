import CoreGraphics
import Foundation
import Testing
import MonitorCore
import MonitorWindows
@testable import MonitorMac

private struct FakeSource: WindowSource {
    var scanResult: WindowScan

    func cgSnapshot() async -> CGWindowSnapshot { CGWindowSnapshot() }
    func scan() async -> WindowScan { scanResult }
}

private struct FakePermission: PermissionProbe {
    var trusted: Bool
    func isTrusted() async -> Bool { trusted }
}

/// Перемещатель, которого сухой прогон звать не вправе.
private struct ForbiddenMover: WindowMover {
    func move(_ request: MoveRequest) async -> MoveResult {
        Issue.record("сухой прогон не должен ничего двигать")
        return MoveResult(outcome: .refused)
    }
}

private struct StillDrag: DragProbe {
    func secondsSinceLastDrag() -> Double { 1_000 }
}

/// Области экранов со строкой меню сверху: как у `ScreenAreaProvider` на настоящем экране.
private struct MenuBarAreas: DisplayAreaProvider {
    func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea] {
        epoch.slots.mapValues { geometry in
            let bounds = geometry.bounds
            let visible = CGRect(x: bounds.minX, y: bounds.minY + ScreenFixture.menuBar, width: bounds.width, height: bounds.height - ScreenFixture.menuBar)
            return DisplayArea(bounds: bounds, visibleFrame: visible)
        }
    }
}

@Suite("Сухой прогон окон: области экранов те же, что у живого слоя", .timeLimit(.minutes(1)))
struct LiveWindowDryRunTests {
    private let app = "com.example.notes"
    private let epoch = ScreenFixture.epoch()
    private let handle = WindowHandle(pid: 501, token: 1)
    /// Запись просит окно у самого верха экрана — туда, где у настоящего экрана строка меню; окно сейчас стоит ниже.
    private let wanted = CGRect(x: 100, y: 0, width: 400, height: 300)
    private let current = CGRect(x: 300, y: 300, width: 400, height: 300)

    private func makeStore(_ dir: URL) throws -> WindowsStore {
        let record = WindowRecord(
            bundleID: app, title: "Один", ordinal: 0,
            placement: Placement(frame: wanted, slot: ScreenFixture.slot, displayBounds: ScreenFixture.bounds),
            lastSeen: Date(timeIntervalSince1970: 1_760_000_000)
        )
        var document = WindowsDocument()
        document.withProfile(for: epoch.fingerprint) { $0.updateLastGood([record], at: Date(timeIntervalSince1970: 1_760_000_000)) }
        let store = WindowsStore(url: dir.appending(path: "windows.json"))
        try store.save(document)
        return store
    }

    private func makeScan() -> WindowScan {
        let window = LiveWindow(handle: handle, bundleID: app, title: "Один", frame: current, ordinal: 0)
        return WindowScan(windows: [window], runningBundleIDs: [app], runningPIDs: [501], appsScanned: 1, windowServerCount: 1)
    }

    private func withTempDir<T>(_ body: (URL) async throws -> T) async throws -> T {
        let dir = FileManager.default.temporaryDirectory.appending(path: "monitor-mac-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try await body(dir)
    }

    @Test("План сухого прогона следует областям экранов: со строкой меню окно опускается под неё, с целыми границами — нет")
    func planFollowsTheVisibleAreas() async throws {
        try await withTempDir { dir in
            let store = try makeStore(dir)
            let source = FakeSource(scanResult: makeScan())
            let withMenuBar = await LiveWindowDryRun.run(store: store, epoch: epoch, areas: MenuBarAreas(), source: source, permission: FakePermission(trusted: true))
            guard case .plan(let plan) = withMenuBar, let move = plan.moves.first else {
                Issue.record("план не построен: \(withMenuBar)")
                return
            }
            #expect(plan.wouldMove == 1)
            #expect(move.to.minY == ScreenFixture.menuBar && move.wasClamped, "окно опущено под строку меню")

            // Так считал прежний сухой прогон: целые границы экрана, окно «у верхнего края» и никакой строки меню.
            let withBounds = await LiveWindowDryRun.run(store: store, epoch: epoch, areas: BoundsDisplayAreas(), source: source, permission: FakePermission(trusted: true))
            guard case .plan(let oldPlan) = withBounds, let oldMove = oldPlan.moves.first else {
                Issue.record("план не построен: \(withBounds)")
                return
            }
            #expect(oldMove.to.minY == 0 && !oldMove.wasClamped, "с целыми границами цель другая — «сдвинула бы» расходилось с живым планом")
        }
    }

    @Test("Сухой прогон и настоящий слой окон строят один и тот же план по одним и тем же областям; перемещатель не зовётся")
    func dryRunMatchesTheLiveLayersPlan() async throws {
        try await withTempDir { dir in
            let store = try makeStore(dir)
            let source = FakeSource(scanResult: makeScan())
            let dryRun = await LiveWindowDryRun.run(store: store, epoch: epoch, areas: MenuBarAreas(), source: source, permission: FakePermission(trusted: true))
            guard case .plan(let dryPlan) = dryRun else {
                Issue.record("план не построен: \(dryRun)")
                return
            }

            let coordinator = WindowCoordinator(
                source: source, mover: ForbiddenMover(), permission: FakePermission(trusted: true), drag: StillDrag(),
                areas: MenuBarAreas(), store: store, clock: ManualClock(), mode: .shadow
            )
            let (phases, phaseSink) = AsyncStream<DisplayPhase>.makeStream()
            let (triggers, triggerSink) = AsyncStream<WindowTrigger>.makeStream()
            let runner = Task { await coordinator.run(phases: phases, triggers: triggers) }
            phaseSink.yield(.verified(epoch))
            for await status in coordinator.statuses where status.epoch == epoch.number { break }
            let report = await coordinator.restoreNow(dryRun: true)
            phaseSink.finish()
            triggerSink.finish()
            await runner.value

            #expect(report.outcome == .dryRun)
            #expect(report.plan == dryPlan, "число и цели окон сухого прогона совпадают с планом живого слоя")
        }
    }

    @Test("Настоящий сухой прогон берёт области экранов у живого слоя, а не целые границы экранов")
    func theRealDryRunUsesTheLiveLayersAreas() {
        #expect(LiveWindowDryRun.liveAreas() is ScreenAreaProvider)
    }

    @Test("Нет профиля набора и нет права — сухой прогон говорит об этом, а не строит план")
    func refusalsAreReported() async throws {
        try await withTempDir { dir in
            let store = try makeStore(dir)
            let source = FakeSource(scanResult: makeScan())
            let unknownSet = DisplayEpoch(number: 1, fingerprint: "другой набор", isComplete: true, slots: epoch.slots)
            let noProfile = await LiveWindowDryRun.run(store: store, epoch: unknownSet, areas: MenuBarAreas(), source: source, permission: FakePermission(trusted: true))
            #expect(noProfile == .noProfile)
            let noPermission = await LiveWindowDryRun.run(store: store, epoch: epoch, areas: MenuBarAreas(), source: source, permission: FakePermission(trusted: false))
            #expect(noPermission == .noPermission)
        }
    }
}
