import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorFeatures

// «Установить DisplayLink Manager» в порту слоя экранов: каким его видят окно в тестах и листы (подставной слой) и что говорит заглушка,
// когда слой не подключён.

/// Доли скачанного, которые дошли до окна.
private final class SeenProgress: @unchecked Sendable {
    private let values = Mutex<[Double]>([])
    func append(_ value: Double) { values.withLock { $0.append(value) } }
    var all: [Double] { values.withLock { $0 } }
}

@Suite("«Установить DisplayLink Manager»: подставной слой экранов и заглушка", .timeLimit(.minutes(1)))
struct InstallDisplayLinkPortTests {
    private let adapterOnly = DisplayLinkState(installed: false, running: false, adapterConnected: true)

    @Test("Подставной слой: вызов записан, доли 0,5 и 1, итог — заданный; удача драйвер установленным не делает — это отмечает тест")
    func fake() async {
        let fake = FakeDisplayControl(monitors: MonitorsCanvasModel(displayLink: adapterOnly))
        let seen = SeenProgress()
        #expect(await fake.installDisplayLink(progress: { seen.append($0) }) == .done())
        #expect(fake.calls == [.installDisplayLink])
        #expect(seen.all == [0.5, 1])
        #expect(!fake.displayLinkInstalled && fake.monitors.displayLink == adapterOnly, "установщик открыт — ещё не установлен")

        fake.displayLinkInstalled = true
        #expect(fake.monitors.displayLink == DisplayLinkState(installed: true, running: false, adapterConnected: true))

        fake.installDisplayLinkResult = .refused("не получилось скачать — открыла страницу DisplayLink, скачайте оттуда")
        #expect(await fake.installDisplayLink(progress: { _ in }).kind == .refused)
        #expect(fake.calls == [.installDisplayLink, .installDisplayLink])
    }

    @Test("Состояния драйвера на холсте не было — отметка «установлен» его заводит; «не установлен» — оставляет как было")
    func markWithoutDriverState() {
        let fake = FakeDisplayControl(monitors: MonitorsCanvasModel())
        fake.displayLinkInstalled = false
        #expect(fake.monitors.displayLink == nil)
        fake.displayLinkInstalled = true
        #expect(fake.monitors.displayLink == DisplayLinkState(installed: true, running: false, adapterConnected: false))
    }

    @Test("Ворота: пока закрыты — скачано наполовину, итога нет; открыли — 1 и итог")
    func gate() async {
        let fake = FakeDisplayControl(monitors: MonitorsCanvasModel(displayLink: adapterOnly))
        let gate = Gate()
        fake.installDisplayLinkGate = gate
        let seen = SeenProgress()
        let task = Task { await fake.installDisplayLink(progress: { seen.append($0) }) }
        for _ in 0..<2_000 where seen.all.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(seen.all == [0.5])
        await gate.open()
        #expect(await task.value == .done())
        #expect(seen.all == [0.5, 1])
    }

    @Test("Слой экранов не подключён — отказ словами, как у остальных действий")
    func notConnected() async {
        #expect(await NotConnectedDisplays().installDisplayLink(progress: { _ in }) == .failed(NotConnected.displaysReason))
    }
}
