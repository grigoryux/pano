import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: решения по рабочим столам", .timeLimit(.minutes(1)))
struct CoordinatorDesktopDecisionsTests {
    private typealias D = DesksFixture
    private let chat = "com.example.chat"
    /// Где запись хочет окно чата: левый верхний угол правой панели.
    private let target = Fixture.frame(on: Fixture.right, x: 50, y: 100, width: 1280, height: 785)
    /// Где стоит двойник: та же панель, другое место.
    private let elsewhere = Fixture.frame(on: Fixture.right, x: 1000, y: 600, width: 1280, height: 785)

    private func record(desktop: String?, frame: CGRect? = nil, title: String = "Чат") -> WindowRecord {
        var record = Fixture.record(chat, title: title, volatile: true, slot: Fixture.right, frame: frame ?? target)
        record.desktopID = desktop
        return record
    }

    private func chatWindow(_ token: UInt64, _ frame: CGRect) -> LiveWindow {
        Fixture.live(token, chat, title: "Чат", frame: frame, pid: 300)
    }

    /// Окно, которое знает только оконный сервер. Его стол даёт ответ источника (`FakeDesktops.setAnswers`).
    private func serverWindow(_ number: Int, frame: CGRect? = nil) -> CGOnlyWindow {
        CGOnlyWindow(number: number, pid: 300, bundleID: chat, bounds: frame ?? target, classification: .otherSpace)
    }

    /// Возврат после подтверждения набора сам не стартует: окна опрашивает только то, что заказал тест.
    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    private func pinned(_ records: [WindowRecord]) -> WindowsDocument {
        Scenario.document(lastGood: [], pinned: records)
    }

    /// Окно записи — на втором столе правой (его знает только сервер); на открытом первом столе — двойник не на месте.
    private func twinWorld(mode: WindowMode, desktops: FakeDesktops = FakeDesktops()) throws -> (Harness, WindowRecord) {
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: mode, document: pinned([onSecond]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        return (h, onSecond)
    }

    // MARK: Двойник на другом столе

    @Test("В активном режиме двойник с открытого стола не едет на место окна второго стола; после перехода на второй стол нужное окно встаёт через 0,4 с")
    func activeModeLeavesTheTwinAndRestoresAfterTheSwitch() async throws {
        let desktops = FakeDesktops()
        let (h, onSecond) = try twinWorld(mode: .active, desktops: desktops)
        await h.verify()
        #expect(h.desktop.moveCalls.isEmpty, "двойник не тронут")
        #expect(await h.coordinator.status().pendingCount == 1)
        #expect(await h.coordinator.status().lastRestore?.pendingDesktops == [PendingDesktop(slot: Fixture.right, number: 2, id: D.right2): 1])

        // Владелец открыл второй стол правой: окно записи на экране (не на месте), двойник ушёл со стола вместе с первым столом.
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        h.desktop.remove(1)
        h.desktop.setCGOnly([serverWindow(1, frame: elsewhere)])
        h.desktop.add(chatWindow(50, Fixture.frame(on: Fixture.right, x: 600, y: 400, width: 1280, height: 785)))
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        await h.advance(.milliseconds(399))
        #expect(h.desktop.moveCalls.isEmpty)
        await h.advance(.milliseconds(1))
        #expect(h.desktop.moveCalls.map(\.handle.token) == [50], "встало окно второго стола, а не двойник")
        #expect(near(try #require(h.desktop.frame(50)), target))
        #expect(await h.coordinator.status().pendingCount == 0)
        _ = onSecond
    }

    @Test("«На столе N» повторяется при смене стола: владелец открыл другой стол — запись снова ждёт тот же стол 2 правой")
    func otherDesktopRepeatsOnSpaceChange() async throws {
        let desktops = FakeDesktops()
        let (h, _) = try twinWorld(mode: .active, desktops: desktops)
        await h.verify()
        desktops.set(D.reading(currents: [Fixture.left: D.left2]))  // открыт второй стол ЛЕВОЙ — на правой ничего не изменилось
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        await h.advance(.milliseconds(400))
        let retries = h.events(of: "window.restore").filter { $0.fields["origin"] == .string("pending") }
        #expect(retries.count == 1, "повтор отложенных прошёл")
        #expect(await h.coordinator.status().lastRestore?.pendingDesktops == [PendingDesktop(slot: Fixture.right, number: 2, id: D.right2): 1])
        #expect(h.desktop.moveCalls.isEmpty)
    }

    @Test("Возврат с переподключения: окно, которое мы поставили на правую (на её открытый стол, не на стол записи), остаётся в паре на проверке через 3 с")
    func restoredWindowStaysPairedOnVerification() async throws {
        let desktops = FakeDesktops()
        let onSecond = record(desktop: D.right2)
        // macOS сгребла окно на ноутбук.
        let h = try Harness(
            mode: .active, document: pinned([onSecond]), windows: [chatWindow(1, Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 1280, height: 785))],
            desktops: desktops)
        desktops.setAnswers([1: [D.laptop1]])
        await h.verify()
        #expect(h.desktop.moveCalls.count == 1, "окно с ноутбука вернулось на правую: экраны разные, запрета нет")
        await h.advance(.seconds(3))  // проверка: окно уже на правой, на её ОТКРЫТОМ столе 1, а запись — стола 2
        #expect(h.desktop.moveCalls.count == 1, "на месте — повторного сдвига нет")
        #expect(await h.coordinator.status().pendingCount == 0, "пара не разорвана")
        #expect(await h.coordinator.ghosts().first?.state == .inPlace)
    }

    // MARK: «Запомнить»

    @Test("«Запомнить» на столе 1 сохраняет стол 2: запись второго стола остаётся закреплённой, открытый стол — по снимку; в журнале числа")
    func saveOnTheFirstDesktopKeepsTheSecond() async throws {
        let desktops = FakeDesktops()
        let onFirst = record(desktop: D.right1, frame: elsewhere, title: "прежнее место")
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .shadow, document: pinned([onFirst, onSecond]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.verify()

        let saved = await h.coordinator.saveNow(pinned: true)
        #expect(saved.outcome == .saved && saved.records == 2, "\(saved)")
        let records = try #require(h.savedDocument().profile(for: "set-A")?.pinned)
        #expect(records.contains { $0.id == onSecond.id && $0.desktopID == D.right2 }, "стол 2 не стёрт")
        #expect(!records.contains { $0.id == onFirst.id }, "открытый стол заменён снимком")
        #expect(records.contains { $0.desktopID == D.right1 && $0.id != onFirst.id })
        #expect(h.events(of: "window.save").last?.fields["carried"] == .int(1) && h.events(of: "window.save").last?.fields["filled"] == .int(0))
    }

    @Test("Без точного источника «Запомнить» — как раньше: закрепляется только то, что видно")
    func saveWithoutExactSourceIsTheOldSnapshot() async throws {
        let desktops = FakeDesktops(D.reading(source: .file))
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .shadow, document: pinned([onSecond]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.verify()
        let saved = await h.coordinator.saveNow(pinned: true)
        #expect(saved.records == 1)
        let records = try #require(h.savedDocument().profile(for: "set-A")?.pinned)
        #expect(records.count == 1 && records.allSatisfy { $0.desktopID == nil }, "по файлу столов в записи не пишутся")
    }

    @Test("Открытый стол сменился во время опроса: «Запомнить» отказывает с объяснением, закреплённое не тронуто, в журнале — отказ")
    func saveRefusesWhenTheDesktopChangedDuringTheScan() async throws {
        let desktops = FakeDesktops()
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .shadow, document: pinned([onSecond]), windows: [chatWindow(1, elsewhere)], settings: slowStart(), desktops: desktops)
        await h.verify()
        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNow(pinned: true) }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)), "«Запомнить» дошло до опроса")
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))  // владелец перешёл на второй стол посреди опроса
        await h.desktop.scanLatch.open()
        let saved = await saving.value
        #expect(saved.outcome == .aborted && saved.desktopChanged, "\(saved)")
        #expect(h.savedDocument().profile(for: "set-A")?.pinned == [onSecond])
        #expect(h.events(of: "window.save_aborted").map(\.fields) == [["why": "desktop_changed"]])
    }

    @Test("Столы записей переживают запись и чтение файла окон")
    func desktopsSurviveTheFile() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: nil, windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        _ = await h.coordinator.saveNow(pinned: true)
        let reread = WindowsStore(url: h.storeURL).load().document
        #expect(reread.profile(for: "set-A")?.pinned?.map(\.desktopID) == [D.right1])
    }

    // MARK: Призраки

    @Test("Призрак несёт стол записи; перенос призрака на другой экран стол очищает, по тому же экрану — оставляет")
    func ghostDesktopAndMovePlacement() async throws {
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .shadow, document: pinned([onSecond]), windows: [], desktops: FakeDesktops())
        await h.verify()
        #expect(await h.coordinator.ghosts().map(\.desktopID) == [D.right2])
        _ = await h.coordinator.movePlacement(recordID: onSecond.id, slot: Fixture.right, frac: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3))
        #expect(await h.coordinator.ghosts().map(\.desktopID) == [D.right2], "тот же экран — стол прежний")
        _ = await h.coordinator.movePlacement(recordID: onSecond.id, slot: Fixture.left, frac: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3))
        #expect(await h.coordinator.ghosts().map(\.desktopID) == [nil], "другой экран — стол той панели ему не годится")
    }

    // MARK: Оранжевые рамки

    @Test("Рамка «не на месте»: окно, которое владелец сдвинул, — с рамкой его записи; после «Вернуть» рамка уходит")
    func movedWindowGetsAFrameUntilRestored() async throws {
        let desktops = FakeDesktops()
        let pinnedRecord = record(desktop: D.right1)
        let h = try Harness(mode: .shadow, document: pinned([pinnedRecord]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()  // режим тени: план сухой, ничего не двигается, но он знает, что окно не на месте
        await h.coordinator.setDesksWatched(true)
        let framed = await h.coordinator.desks().windows.first { $0.number == 1 }
        #expect(framed?.misplacedGhostID == pinnedRecord.id.uuidString)
        #expect(h.desktop.moveCalls.isEmpty)

        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.moved == 1)
        #expect(await h.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil }, "окно на месте — рамки нет, сразу")
    }

    @Test("Рамки нет: окно на месте в пределах допуска; двойник с открытого стола, чья запись — на другом столе; без точного источника")
    func noFalseFrames() async throws {
        // На месте (на 1 пт в пределах допуска).
        let near = try Harness(
            mode: .shadow, document: pinned([record(desktop: D.right1)]), windows: [chatWindow(1, target.offsetBy(dx: 1, dy: 1))],
            desktops: FakeDesktops())
        await near.verify()
        await near.coordinator.setDesksWatched(true)
        #expect(await near.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil })

        // Двойник: запись второго стола, видимое окно первого стола.
        let (twins, _) = try twinWorld(mode: .shadow)
        await twins.verify()
        await twins.coordinator.setDesksWatched(true)
        #expect(await twins.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil }, "пары нет — и рамки нет")

        // Без точного источника рамок нет вовсе, хотя окно не на месте.
        let blind = try Harness(
            mode: .shadow, document: pinned([record(desktop: nil)]), windows: [chatWindow(1, elsewhere)], desktops: FakeDesktops(D.reading(source: .file)))
        await blind.verify()
        await blind.coordinator.setDesksWatched(true)
        #expect(!(await blind.coordinator.desks().windows.isEmpty))
        #expect(await blind.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil })
    }

    @Test("Рамка устарела: окно сдвинулось после плана — рамки нет, пока новый план не скажет своё")
    func staleFrameIsDropped() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: pinned([record(desktop: D.right1)]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        await h.coordinator.setDesksWatched(true)
        #expect(await h.coordinator.desks().windows.first?.misplacedGhostID != nil)
        h.desktop.setFrame(1, elsewhere.offsetBy(dx: 300, dy: 0))  // владелец тащит окно дальше
        await h.tickAfter()
        #expect(await h.coordinator.desks().windows.first?.misplacedGhostID == nil, "план видел окно в другом месте")
    }
}
