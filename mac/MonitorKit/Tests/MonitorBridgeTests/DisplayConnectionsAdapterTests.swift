import CoreGraphics
import Foundation
@testable import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Synchronization
import Testing

/// Подставное чтение подключений: видеовыходы Mac владельца (левая и средняя — напрямую) и драйвер DisplayLink.
final class FakeConnectionProbe: DisplayConnectionProbing, @unchecked Sendable {
    private struct Inner {
        var outputs: [NativeOutput]?
        var driver: DriverStatus
        var startWorks = true
        var starts = 0
    }

    static let owner = [NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3), NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3)]
    static let running = DriverStatus(installed: true, running: true, adapterConnected: true)
    static let off = DriverStatus(installed: true, running: false, adapterConnected: true)

    private let state: Mutex<Inner>

    init(outputs: [NativeOutput]? = FakeConnectionProbe.owner, driver: DriverStatus = FakeConnectionProbe.running) {
        state = Mutex(Inner(outputs: outputs, driver: driver))
    }

    func nativeOutputs() async -> [NativeOutput]? { state.withLock { $0.outputs } }
    func driverStatus() async -> DriverStatus { state.withLock { $0.driver } }

    func startDriver() async -> Bool {
        state.withLock { inner in
            inner.starts += 1
            if inner.startWorks { inner.driver.running = true }
            return inner.startWorks
        }
    }

    func setDriver(_ driver: DriverStatus) { state.withLock { $0.driver = driver } }
    func failStarts() { state.withLock { $0.startWorks = false } }
    var starts: Int { state.withLock { $0.starts } }
}

@Suite("Подключение мониторов сквозь мост: напрямую или через DisplayLink", .timeLimit(.minutes(1)))
struct DisplayConnectionsAdapterTests {
    private func links(_ canvas: MonitorsCanvasModel) -> [String: MonitorLink] {
        Dictionary(uniqueKeysWithValues: canvas.monitors.map { ($0.name, $0.link) })
    }

    @Test("Холст: встроенный, левая и средняя — напрямую, правая — через DisplayLink; состояние драйвера — в холсте")
    func linksOnCanvas() async {
        let h = BridgeHarness(connections: FakeConnectionProbe())
        let canvas = await h.adapter.currentMonitors()
        #expect(links(canvas) == ["Экран ноутбука": .direct, "TriFold-L": .direct, "TriFold-M": .direct, "TriFold-R": .displayLink], "\(links(canvas))")
        #expect(canvas.displayLink == DisplayLinkState(installed: true, running: true, adapterConnected: true))
    }

    @Test("Вышли из DisplayLink Manager — правая пропала: на холсте она пунктиром и по-прежнему «через DisplayLink», драйвер выключен")
    func rememberedWhenGone() async throws {
        let probe = FakeConnectionProbe()
        let h = BridgeHarness(connections: probe)
        await h.start()
        await h.drive(12)
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done, "\(saved)")
        _ = await h.adapter.currentMonitors()  // правую видели через DisplayLink
        probe.setDriver(FakeConnectionProbe.off)
        h.world.set([Screens.builtin(), Screens.left(), Screens.middle()])
        let canvas = await h.adapter.currentMonitors()
        let right = try #require(canvas.monitors.first { $0.name == "TriFold-R" })
        #expect(right.isGhost && right.link == .displayLink, "\(right)")
        #expect(canvas.displayLink?.isOff == true)
    }

    @Test("Пропавший монитор, которого в этом запуске не видели (программу открыли без него), — подключение неизвестно: не выдумываем")
    func unknownGhostWithoutMemory() async throws {
        let first = BridgeHarness(connections: FakeConnectionProbe())
        await first.start()
        await first.drive(12)
        let saved = await first.call { await first.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done, "\(saved)")
        let layouts = try String(contentsOf: first.dir.file("layouts.json"), encoding: .utf8)
        // Тот же файл раскладок, но программа запущена уже без правой: её ни разу не видели.
        let second = BridgeHarness(displays: [Screens.builtin(), Screens.left(), Screens.middle()], layoutsFile: layouts, connections: FakeConnectionProbe())
        let canvas = await second.adapter.currentMonitors()
        let right = try #require(canvas.monitors.first { $0.name == "TriFold-R" })
        #expect(right.isGhost && right.link == .unknown, "\(right)")
    }

    @Test("Новый тройной сквозь мост: холст, места для столов и «Запомнить» — прежние места по одному чтению подключений; второй вход, решённый «другим монитором», — «средняя 2»")
    func newTripleSharedPlacesThroughBridge() async throws {
        // Файл владельца до 07.11.2026: раскладка ноутбука и прежних панелей.
        let first = BridgeHarness()
        await first.start()
        await first.drive(12)
        let saved = await first.call { await first.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done, "\(saved)")
        let layouts = try String(contentsOf: first.dir.file("layouts.json"), encoding: .utf8)

        let probe = FakeConnectionProbe(outputs: Screens.newTripleOutputs)
        let h = BridgeHarness(displays: Screens.newTriple(), layoutsFile: layouts, connections: probe)
        let canvas = await h.adapter.currentMonitors()
        let tiles = Dictionary(uniqueKeysWithValues: canvas.monitors.map { ($0.slot, $0.link) })
        #expect(Set(tiles.keys) == ["ноутбук", "левая", "средняя", "правая", "средняя 2"], "\(tiles)")
        #expect(tiles["средняя"] == .direct && tiles["средняя 2"] == .displayLink && tiles["правая"] == .displayLink, "\(tiles)")
        #expect(canvas.monitors.allSatisfy { $0.presence == .active }, "призраков прежних панелей нет")
        let desks = await ScreenSlotsAdapter(probe: h.world, store: h.store, connections: probe).connectedSlots()
        #expect(Set(desks.keys) == Set(tiles.keys), "столы — на тех же плитках, что холст")

        await h.start()
        await h.drive(12)
        #expect(h.last?.status == .noProfile, "новый набор — «не запомнено», а не ожидание прежних панелей: \(h.last as Any)")
        // Этап 3: пока владелец не решил про второй вход, «Запомнить» отказывает; «Это другой монитор» — и набор запоминается с ним.
        #expect(await h.call { await h.adapter.saveCurrentLayout() }.kind == .refused)
        #expect(await h.call { await h.adapter.notDuplicate("средняя 2") } == .done())
        let remembered = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(remembered.kind == .done, "\(remembered)")
        let document = await h.store.current()
        #expect(document.assignments.first { $0.key == Screens.newMiddle().key }?.slot == "средняя")
        #expect(document.assignments.first { $0.key == Screens.phantom().key }?.slot == "средняя 2")
        #expect(document.profiles.count == 2, "прежняя раскладка осталась")
    }

    @Test("Видеовыходы не прочитаны — у внешних подключение неизвестно, «DisplayLink» не пишем; встроенный — напрямую")
    func unknownWithoutOutputs() async {
        let h = BridgeHarness(connections: FakeConnectionProbe(outputs: nil))
        let canvas = await h.adapter.currentMonitors()
        #expect(links(canvas) == ["Экран ноутбука": .direct, "TriFold-L": .unknown, "TriFold-M": .unknown, "TriFold-R": .unknown])
    }

    @Test("Экран без своего видеовыхода при НЕзапущенном DisplayLink Manager — это не DisplayLink (AirPlay, Sidecar)")
    func otherDriver() async {
        let h = BridgeHarness(connections: FakeConnectionProbe(driver: DriverStatus(installed: true, running: false, adapterConnected: false)))
        let canvas = await h.adapter.currentMonitors()
        #expect(links(canvas)["TriFold-R"] == .otherDriver)
    }

    @Test("DisplayLink на этом Mac нет (не установлен, адаптера нет) — в холсте состояния драйвера нет; без чтения подключений — тоже")
    func noDriver() async {
        let none = BridgeHarness(connections: FakeConnectionProbe(driver: .absent))
        #expect(await none.adapter.currentMonitors().displayLink == nil)
        let plain = BridgeHarness()
        let canvas = await plain.adapter.currentMonitors()
        #expect(canvas.displayLink == nil && canvas.monitors.allSatisfy { $0.link == .unknown })
    }

    @Test("«Включить DisplayLink»: выключенный — запускает; уже работает — «менять нечего»; не установлен или не запустился — отказ словами")
    func startDisplayLink() async {
        let probe = FakeConnectionProbe(driver: FakeConnectionProbe.off)
        let h = BridgeHarness(connections: probe)
        #expect(await h.adapter.startDisplayLink() == .done())
        #expect(probe.starts == 1)
        #expect(await h.adapter.startDisplayLink() == .nothingToDo, "уже запущен")
        #expect(probe.starts == 1)
        probe.setDriver(.absent)
        #expect(await h.adapter.startDisplayLink() == .failed("DisplayLink Manager не установлен"))
        probe.setDriver(FakeConnectionProbe.off)
        probe.failStarts()
        #expect(await h.adapter.startDisplayLink().message?.contains("не запустился") == true)
        #expect(h.log.events.filter { $0.kind == "displaylink.start" }.count == 2, "в журнал — без имён и полей")
        #expect(await BridgeHarness().adapter.startDisplayLink().kind == .failed, "без чтения подключений — отказ, а не тишина")
    }
}
