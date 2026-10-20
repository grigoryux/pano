import CoreFoundation
import CoreGraphics
import Foundation
import Synchronization
import Testing
import MonitorCore
import MonitorWindows
@testable import MonitorMac

/// Опись оконного сервера без экрана: окна всех столов как их отдал бы оконный сервер.
private struct InventorySource: WindowSource {
    var entries: [CGWindowEntry]

    func cgSnapshot() async -> CGWindowSnapshot { CGWindowSnapshot(entries: entries.filter(\.isOnScreen)) }
    func scan() async -> WindowScan {
        Issue.record("столам Accessibility не нужен")
        return WindowScan()
    }
    func inventory() async -> [CGWindowEntry] { entries }
}

/// Столы без системы: раскладка и ответы о столах окон заданы.
private struct ScriptedDesktops: DesktopSource {
    var layout: DesktopReading
    var answers: [Int: [String]]

    func reading() async -> DesktopReading { layout }
    func desktops(of windows: [Int]) async -> [Int: [String]] { answers.filter { windows.contains($0.key) } }
}

private struct Trusted: PermissionProbe {
    func isTrusted() async -> Bool { true }
}

private struct StillDrag: DragProbe {
    func secondsSinceLastDrag() -> Double { 1_000 }
}

private struct NoMoves: WindowMover {
    func move(_ request: MoveRequest) async -> MoveResult {
        Issue.record("столы окна не двигают")
        return MoveResult(outcome: .refused)
    }
}

@Suite("Источники столов: значения системы → дерево для разбора, без падения на незнакомом виде")
struct PropertyListTreeTests {
    @Test("Массивы, словари, строки, целые и дробные числа, флаги — как есть; вложенность сохраняется")
    func knownKinds() {
        let value: NSDictionary = [
            "Monitors": [["Display Identifier": "Main", "Spaces": [["ManagedSpaceID": 6, "uuid": "", "type": 0]]]],
            "Age": 64423.63,
            "spans": true,
        ]
        let tree = PropertyListTree.tree(value)
        #expect(tree["Age"] == .real(64423.63))
        #expect(tree["spans"] == .bool(true))
        let space = tree["Monitors"]?.arrayValue?.first?["Spaces"]?.arrayValue?.first
        #expect(space == .dictionary(["ManagedSpaceID": .integer(6), "uuid": .string(""), "type": .integer(0)]))
        #expect(tree["Monitors"]?.arrayValue?.first?["Display Identifier"] == .string("Main"))
    }

    @Test("Незнакомый вид (данные, дата) — «другое»; словарь с нестроковым ключом — «другое» целиком; разбор такой ответ не берёт")
    func unknownKindsAreOther() {
        #expect(PropertyListTree.tree(Data([1, 2, 3]) as NSData) == .other)
        #expect(PropertyListTree.tree(Date() as NSDate) == .other)
        let numberKeys: NSDictionary = [1: "a"]
        #expect(PropertyListTree.tree(numberKeys) == .other)
        let answer: NSArray = [["Display Identifier": "Main", "Spaces": [Data([0])]]]
        #expect(SpacesConfigParser.monitors(PropertyListTree.tree(answer)) == nil, "стол — данные вместо словаря: «нет данных»")
    }

    @Test("Слишком глубокое дерево обрезается, а не роняет программу")
    func depthIsLimited() {
        var value: AnyObject = "лист" as NSString
        for _ in 0..<40 { value = [value] as NSArray }
        var tree = PropertyListTree.tree(value)
        var depth = 0
        while case .array(let items) = tree, let first = items.first {
            tree = first
            depth += 1
        }
        #expect(depth < 40 && tree == .other)
    }
}

@Suite("Столы в сухом прогоне — те же, что у живого слоя окон", .timeLimit(.minutes(1)))
struct DryRunDesksTests {
    private static let slots: [SlotID: DisplayGeometry] = [
        "левая": DisplayGeometry(runtimeID: 2, bounds: CGRect(x: -2048, y: -1280, width: 2048, height: 1280)),
        "средняя": DisplayGeometry(runtimeID: 4, bounds: CGRect(x: 0, y: -1280, width: 2048, height: 1280)),
    ]
    private let epoch = DisplayEpoch(number: 1, fingerprint: "набор", isComplete: true, slots: Self.slots)

    private let entries = [
        CGWindowEntry(number: 1, pid: 501, bounds: CGRect(x: -1900, y: -1200, width: 800, height: 600), bundleID: "com.example.notes", isOnScreen: true),
        CGWindowEntry(number: 2, pid: 501, bounds: CGRect(x: -1500, y: -1000, width: 800, height: 600), bundleID: "com.example.notes", isOnScreen: false),
        CGWindowEntry(number: 3, pid: 600, bounds: CGRect(x: 300, y: -1000, width: 700, height: 500), bundleID: "com.example.mail", isOnScreen: true),
        CGWindowEntry(number: 4, pid: 600, bounds: CGRect(x: 400, y: -900, width: 700, height: 500), bundleID: "com.example.mail", isOnScreen: false),
        CGWindowEntry(number: 5, pid: 700, bounds: CGRect(x: 100, y: -1100, width: 700, height: 500), bundleID: "com.example.chat", isOnScreen: false),
    ]
    private let desktops = ScriptedDesktops(
        layout: DesktopReading(source: .exact, monitors: [
            MonitorDesktops(display: DisplayRef(runtimeID: 2), spaces: [SpaceEntry(uuid: "l1"), SpaceEntry(uuid: "l2")], current: "l1"),
            MonitorDesktops(display: DisplayRef(runtimeID: 4), spaces: [SpaceEntry(uuid: "m1"), SpaceEntry(uuid: "m2")], current: "m1"),
        ]),
        answers: [1: ["l1"], 2: ["l2"], 3: ["m1"], 4: ["m2"], 5: []])

    @Test("Одна разметка и одна сборка: сухой прогон и координатор окон (окно программы открыто) дают одни и те же столы, приложения и окна")
    func dryRunMatchesTheCoordinator() async throws {
        let source = InventorySource(entries: entries)
        let dry = await LiveWindowDryRun.desks(epoch: epoch, source: source, desktops: desktops)
        #expect(dry.report.source == .exact && dry.report.windows.count == 4, "закрытое живое окно не считается: \(dry.report.windows.map(\.number))")

        let dir = FileManager.default.temporaryDirectory.appending(path: "monitor-mac-desks-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let coordinator = WindowCoordinator(
            source: source, mover: NoMoves(), permission: Trusted(), drag: StillDrag(), desktops: desktops,
            store: WindowsStore(url: dir.appending(path: "windows.json")), clock: ManualClock(), mode: .shadow)
        let (phases, phaseSink) = AsyncStream<DisplayPhase>.makeStream()
        let (triggers, triggerSink) = AsyncStream<WindowTrigger>.makeStream()
        let runner = Task { await coordinator.run(phases: phases, triggers: triggers) }
        phaseSink.yield(.verified(epoch))
        for await status in coordinator.statuses where status.epoch == epoch.number { break }
        await coordinator.setDesksWatched(true)
        let live = await coordinator.desks()
        phaseSink.finish()
        triggerSink.finish()
        await runner.value

        #expect(live == dry.report, "сухой прогон разошёлся с живым слоем")
    }

    @Test("Сухой прогон столов спрашивает об окнах только источник столов, Accessibility ему не нужен")
    func dryRunNeedsNoAccessibility() async {
        let pass = await LiveWindowDryRun.desks(epoch: epoch, source: InventorySource(entries: entries), desktops: desktops)
        #expect(pass.answers.count == 5)
        #expect(pass.desktops[5] == WindowDesktop.none)
        let tally = pass.report.tally
        #expect(tally.screensWithDesktops == 2 && tally.screensWithOpenDesktop == 2 && tally.desktops == 4)
        #expect(tally.onOpen == 2 && tally.elsewhere == 2 && tally.everywhere == 0 && tally.unknown == 0, "\(tally)")
    }
}

/// Окна для решений по столам без экрана: двойник на открытом столе (его видит Accessibility) и окно второго стола (его знает только
/// сервер).
private struct TwinSource: WindowSource {
    static let chat = "com.example.chat"
    static let elsewhere = CGRect(x: 3000, y: -900, width: 1280, height: 785)
    static let target = CGRect(x: 2106, y: -1321, width: 1280, height: 785)

    func cgSnapshot() async -> CGWindowSnapshot { CGWindowSnapshot() }
    func scan() async -> WindowScan {
        let twin = LiveWindow(handle: WindowHandle(pid: 300, token: 1), bundleID: Self.chat, title: "Чат", frame: Self.elsewhere, windowNumber: 1)
        let second = CGOnlyWindow(number: 50, pid: 300, bundleID: Self.chat, bounds: Self.target, classification: .otherSpace)
        return WindowScan(
            windows: [twin], cgOnly: [second], runningBundleIDs: [Self.chat], runningPIDs: [300], appsScanned: 1, windowServerCount: 2,
            onScreenNumbers: [1])
    }
}

@Suite("Сухой прогон решает по рабочим столам так же, как живой слой", .timeLimit(.minutes(1)))
struct DryRunDesktopDecisionsTests {
    private let epoch = DisplayEpoch(number: 1, fingerprint: "набор", isComplete: true, slots: [
        "правая": DisplayGeometry(runtimeID: 10, bounds: CGRect(x: 2056, y: -1421, width: 2560, height: 1600)),
    ])
    private let desktops = ScriptedDesktops(
        layout: DesktopReading(source: .exact, monitors: [
            MonitorDesktops(display: DisplayRef(runtimeID: 10), spaces: [SpaceEntry(uuid: "r1"), SpaceEntry(uuid: "r2")], current: "r1"),
        ]),
        answers: [1: ["r1"], 50: ["r2"]])

    @Test("Двойник с открытого стола не сдвинут ни в сухом прогоне, ни в живом плане; запись ждёт стол 2 правой — планы совпадают")
    func dryRunAndLivePlanAgreeOnDesktops() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "monitor-mac-desk-plan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var record = WindowRecord(
            bundleID: TwinSource.chat, title: "Чат", titleVolatile: true, ordinal: 0,
            placement: Placement(frame: TwinSource.target, slot: "правая", displayBounds: CGRect(x: 2056, y: -1421, width: 2560, height: 1600)),
            lastSeen: Date(timeIntervalSince1970: 1_760_000_000))
        record.desktopID = "r2"
        var document = WindowsDocument()
        document.withProfile(for: epoch.fingerprint) { $0.pin([record], at: Date(timeIntervalSince1970: 1_760_000_000)) }
        let store = WindowsStore(url: dir.appending(path: "windows.json"))
        try store.save(document)

        let dry = await LiveWindowDryRun.run(
            store: store, epoch: epoch, areas: BoundsDisplayAreas(), source: TwinSource(), permission: Trusted(), desktops: desktops)
        guard case .plan(let dryPlan) = dry else {
            Issue.record("план не построен: \(dry)")
            return
        }
        #expect(dryPlan.moves.isEmpty, "двойник не едет")
        #expect(dryPlan.pending.map(\.reason) == [.otherDesktop])
        #expect(dryPlan.pending.first?.desktop == PendingDesktop(slot: "правая", number: 2, id: "r2"))

        let coordinator = WindowCoordinator(
            source: TwinSource(), mover: NoMoves(), permission: Trusted(), drag: StillDrag(), areas: BoundsDisplayAreas(), desktops: desktops,
            store: store, clock: ManualClock(), mode: .shadow)
        let (phases, phaseSink) = AsyncStream<DisplayPhase>.makeStream()
        let (triggers, triggerSink) = AsyncStream<WindowTrigger>.makeStream()
        let runner = Task { await coordinator.run(phases: phases, triggers: triggers) }
        phaseSink.yield(.verified(epoch))
        for await status in coordinator.statuses where status.epoch == epoch.number { break }
        let live = await coordinator.restoreNow(dryRun: true)
        phaseSink.finish()
        triggerSink.finish()
        await runner.value
        #expect(live.plan == dryPlan, "сухой прогон разошёлся с живым планом")
    }
}

