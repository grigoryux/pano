import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: решения по рабочим столам", .timeLimit(.hangGuard))
struct CoordinatorDesktopDecisionsTests {
    private typealias D = DesksFixture
    private let chat = "com.example.chat"
    /// Где запись хочет окно чата: левый верхний угол правой панели.
    private let target = Fixture.frame(on: Fixture.right, x: 50, y: 100, width: 1280, height: 785)
    /// Где стоит двойник: та же панель, другое место.
    private let elsewhere = Fixture.frame(on: Fixture.right, x: 1000, y: 600, width: 1280, height: 785)
    /// Куда владелец отодвинул окно после возврата (не туда, где оно стояло до нас).
    private let aside = Fixture.frame(on: Fixture.right, x: 700, y: 300, width: 1280, height: 785)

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
        #expect(await h.coordinator.pairedWindowNumber(for: onSecond.id) == 50, "перенесённая запись помнит своё окно оконного сервера")
        let snapshotRecord = try #require(records.first { $0.desktopID == D.right1 })
        #expect(await h.coordinator.pairedWindowNumber(for: snapshotRecord.id) == 1, "запись снимка — своё окно на открытом столе")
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

    @Test("Окно программы закрыто: окон для холста нет, но сколько не на месте, слой знает; открыли — рамки на самих окнах; вернула — сразу ноль")
    func closedWindowKnowsHowManyAreMisplaced() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: pinned([record(desktop: D.right1)]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        await h.coordinator.refreshDesks()  // раскладку столов читает и такт при закрытом окне
        let closed = await h.coordinator.desks()
        #expect(closed.windows.isEmpty && closed.unseenMisplaced == 1)
        await h.coordinator.setDesksWatched(true)
        let open = await h.coordinator.desks()
        #expect(open.unseenMisplaced == nil && open.windows.filter { $0.misplacedGhostID != nil }.count == 1)
        await h.coordinator.setDesksWatched(false)
        #expect(await h.coordinator.desks().unseenMisplaced == 1)
        let revision = await h.coordinator.status().desksRevision
        #expect(await h.coordinator.restoreNow(dryRun: false).moved == 1)
        #expect(await h.coordinator.desks().unseenMisplaced == 0)
        #expect(await h.coordinator.status().desksRevision > revision, "модель перечитает столы и до открытия окна")
    }

    @Test("«Вернуть» поставило окно: на холсте оно сразу там, где встало, — без новой описи и такта; «Отменить» — сразу там, где стояло")
    func movedWindowIsShownWhereItLandedAtOnce() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(
            mode: .shadow, document: pinned([record(desktop: D.right1)]), windows: [chatWindow(1, elsewhere)], settings: slowStart(), desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        await h.coordinator.setDesksWatched(true)
        #expect(await h.coordinator.desks().windows.map(\.frame) == [elsewhere])
        let inventories = h.desktop.inventoryCount
        let revision = await h.coordinator.status().desksRevision

        #expect(await h.coordinator.restoreNow(dryRun: false).moved == 1)
        #expect(await h.coordinator.desks().windows.map(\.frame) == [target])
        #expect(await h.coordinator.status().desksRevision > revision, "окно программы перечитает столы по ревизии")

        #expect(await h.coordinator.undoLastRestore().restored == 1)
        #expect(await h.coordinator.desks().windows.map(\.frame) == [elsewhere])
        #expect(h.desktop.inventoryCount == inventories, "новой описи для этого не понадобилось")
    }

    @Test("Пересчёт столов, начатый до перемещения и закончивший после, прежних мест на холст не возвращает; следующий такт — как обычно")
    func aRefreshStartedBeforeTheMoveDoesNotPutTheWindowBack() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(
            mode: .shadow, document: pinned([record(desktop: D.right1)]), windows: [chatWindow(1, elsewhere)], settings: slowStart(), desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        await h.coordinator.setDesksWatched(true)
        // Опись с окном на прежнем месте: пересчёт взял её до перемещения, а записать собрался после.
        h.desktop.setInventory([CGWindowEntry(number: 1, pid: 300, bounds: elsewhere, bundleID: chat, isOnScreen: true)])
        await h.desktop.inventoryLatch.holdNextPass()
        let late = Task { await h.coordinator.refreshDesks() }
        #expect(await h.desktop.inventoryLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.restoreNow(dryRun: false).moved == 1)
        await h.desktop.inventoryLatch.open()
        await late.value
        #expect(await h.coordinator.desks().windows.map(\.frame) == [target], "опоздавший пересчёт описал прежние места — выброшен")

        h.desktop.setInventory(nil)
        await h.coordinator.refreshDesks()
        #expect(await h.coordinator.desks().windows.map(\.frame) == [target])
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

    @Test("Рамка «не на месте» — по тому, что сделал бы «Вернуть»: окно, которое владелец отодвинул после возврата, с рамкой, хотя само программа его больше не тронет")
    func ownerMovedWindowAfterRestoreKeepsAFrame() async throws {
        let desktops = FakeDesktops()
        let onFirst = record(desktop: D.right1)
        let h = try Harness(mode: .active, document: pinned([onFirst]), windows: [chatWindow(1, elsewhere)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.coordinator.setDesksWatched(true)
        await h.verify()
        #expect(h.desktop.moveCalls.count == 1, "возврат поставил окно на место")
        // Владелец сразу отодвинул окно мышью: проверка через 3 с видит «владелец сдвинул сам» и окно больше не трогает.
        h.desktop.setDragIdle(0)
        h.desktop.setFrame(1, aside)
        await h.advance(.seconds(3))
        #expect(h.desktop.moveCalls.count == 1, "сама программа окно не двигает")
        await h.coordinator.refreshDesks()  // опись окон для холста — уже после того, как окно отодвинули
        #expect(await h.coordinator.desks().windows.first { $0.number == 1 }?.misplacedGhostID == onFirst.id.uuidString,
                "«Вернуть» его сдвинет — значит, рамка есть")
        h.desktop.setDragIdle(1_000)  // мышь отпущена
        for _ in 0..<16 { await h.tickAfter(.seconds(2)) }  // условия снимка открылись: снимок по такту пересчитывает рамки
        #expect(!h.events(of: "window.capture").isEmpty)
        #expect(await h.coordinator.desks().windows.first { $0.number == 1 }?.misplacedGhostID == onFirst.id.uuidString,
                "и после снимка по такту рамка та же")
        _ = await h.coordinator.restoreNow(dryRun: false)
        #expect(h.desktop.moveCalls.count == 2)
        #expect(await h.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil })
    }

    // MARK: Стол сменился посреди опроса возврата

    /// Мир после того, как владелец открыл стол 2 правой и остался там: окно записи на экране, двойник ушёл вместе со столом 1.
    private func openSecondDesktop(_ h: Harness, _ desktops: FakeDesktops) {
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        h.desktop.remove(1)
        h.desktop.setCGOnly([serverWindow(1, frame: elsewhere)])
        h.desktop.add(chatWindow(50, Fixture.frame(on: Fixture.right, x: 600, y: 400, width: 1280, height: 785)))
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
    }

    @Test("Повтор отложенных: владелец открыл стол 2, а посреди опроса вернулся на стол 1 — двойник не едет, запись отложена; повтор через 0,5 с решает по устоявшимся столам, а нужное окно встаёт, когда стол 2 открыт")
    func pendingRetryWithADesktopSwitchMidScanMovesNothing() async throws {
        let desktops = FakeDesktops()
        let (h, _) = try twinWorld(mode: .active, desktops: desktops)
        await h.verify()
        #expect(await h.coordinator.status().pendingCount == 1, "запись ждёт стол 2")

        // Владелец открыл стол 2 правой — повтор отложенных через 0,4 с. Опрос Accessibility идёт секунды, и посреди него владелец
        // вернулся на стол 1: Accessibility отдаёт окна стола 1 (двойника), а раскладка до опроса — со столом 2.
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        await h.desktop.scanLatch.close()
        await h.clock.advance(by: .milliseconds(400))
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)), "повтор дошёл до опроса")
        desktops.set(D.reading())
        await h.desktop.scanLatch.open()
        await h.coordinator.drain()
        #expect(h.desktop.moveCalls.isEmpty, "двойник со стола 1 не занял место окна стола 2")
        #expect(await h.coordinator.status().pendingCount == 1, "запись по-прежнему отложена")
        #expect(h.events(of: "window.restore_postponed").map(\.fields) == [["origin": "pending", "why": "desktop_changed", "retry": true]])

        // Через 0,5 с — повтор по устоявшимся столам (открыт стол 1): запись ждёт стол 2, двойник не тронут.
        await h.advance(.milliseconds(500))
        #expect(h.desktop.moveCalls.isEmpty)
        #expect(await h.coordinator.status().lastRestore?.pendingDesktops == [PendingDesktop(slot: Fixture.right, number: 2, id: D.right2): 1])

        // Владелец открыл стол 2 и остался: встаёт окно записи.
        openSecondDesktop(h, desktops)
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        await h.advance(.milliseconds(400))
        #expect(h.desktop.moveCalls.map(\.handle.token) == [50])
        #expect(near(try #require(h.desktop.frame(50)), target))
    }

    @Test("Первый проход после переподключения: macOS ещё раскладывает столы, открытый стол сменился посреди опроса — ничего не сдвинуто; через 0,5 с проход повторяется и ставит нужное окно")
    func firstPassWithADesktopSwitchMidScanRetries() async throws {
        let desktops = FakeDesktops()
        let (h, _) = try twinWorld(mode: .active, desktops: desktops)
        await h.desktop.scanLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)), "первый проход дошёл до опроса")
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))  // окна опроса — со стола 1, раскладка после — со столом 2
        await h.desktop.scanLatch.open()
        await h.coordinator.drain()
        #expect(h.desktop.moveCalls.isEmpty, "по опросу с разных столов ничего не двигается")
        #expect(h.events(of: "window.restore_postponed").map(\.fields) == [["origin": "verified", "why": "desktop_changed", "retry": true]])

        openSecondDesktop(h, desktops)
        await h.advance(.milliseconds(500))
        #expect(h.desktop.moveCalls.map(\.handle.token) == [50], "встало окно стола 2, а не двойник")
    }

    @Test("«Вернуть», когда открытый стол сменился посреди опроса: честный отказ, ничего не сдвинуто, и сам проход не повторяется")
    func manualRestoreRefusesOnADesktopSwitchMidScan() async throws {
        let desktops = FakeDesktops()
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .active, document: pinned([onSecond]), windows: [chatWindow(1, elsewhere)], settings: slowStart(), desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.verify()
        await h.desktop.scanLatch.close()
        let restoring = Task { await h.coordinator.restoreNow(dryRun: false) }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.desktop.scanLatch.open()
        let report = await restoring.value
        #expect(report.outcome == .aborted && report.desktopChanged, "\(report)")
        #expect(h.desktop.moveCalls.isEmpty)
        await h.advance(.seconds(1))
        #expect(h.desktop.moveCalls.isEmpty, "отказ «Вернуть» сам не повторяется: владелец нажмёт ещё раз")
        #expect(h.events(of: "window.restore_postponed").map(\.fields) == [["origin": "manual", "why": "desktop_changed", "retry": false]])
    }

    @Test("Сухой прогон при смене стола посреди опроса — как раньше: он ничего не двигает, отсрочки нет")
    func dryRunIsNotPostponed() async throws {
        let desktops = FakeDesktops()
        let (h, _) = try twinWorld(mode: .shadow, desktops: desktops)
        await h.desktop.scanLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.desktop.scanLatch.open()
        await h.coordinator.drain()
        #expect(h.events(of: "window.shadow").count == 1)
        #expect(h.events(of: "window.restore_postponed").isEmpty)
    }

    @Test("Повтор при смене стола — не бесконечно: столы «мигают» на каждом опросе — после предела проход сам не повторяется")
    func postponementsAreLimited() async throws {
        let desktops = FakeDesktops()
        var settings = Harness.settings()
        settings.maximumDesktopPostponements = 2
        let onSecond = record(desktop: D.right2)
        let h = try Harness(mode: .active, document: pinned([onSecond]), windows: [chatWindow(1, elsewhere)], settings: settings, desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        h.desktop.setOnScan { count in  // каждый опрос — посреди смены стола: раскладка после опроса не та, что до
            desktops.set(count % 2 == 1 ? D.reading(currents: [Fixture.right: D.right2]) : D.reading())
        }
        await h.verify()
        for _ in 0..<6 { await h.advance(.milliseconds(500)) }
        #expect(h.desktop.moveCalls.isEmpty)
        #expect(h.events(of: "window.restore_postponed").map { $0.fields["retry"] } == [.bool(true), .bool(true), .bool(false)])
        await h.verify(2)  // новый набор экранов — счёт с нуля
        #expect(h.events(of: "window.restore_postponed").last?.fields["retry"] == .bool(true))
    }

    @Test("Предел — на отсрочки ПОДРЯД: после прохода по устоявшимся столам повтор при новой смене стола снова разрешён")
    func postponementsCountOnlyInARow() async throws {
        let desktops = FakeDesktops()
        var settings = Harness.settings()
        settings.maximumDesktopPostponements = 1
        let limited = try Harness(
            mode: .active, document: pinned([record(desktop: D.right2)]), windows: [chatWindow(1, elsewhere)], settings: settings, desktops: desktops)
        limited.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        limited.desktop.setOnScan { count in  // 2-й и 4-й опросы — посреди перехода на стол 2
            if count == 2 || count == 4 { desktops.set(D.reading(currents: [Fixture.right: D.right2])) }
        }
        await limited.verify()  // опрос 1: столы устоялись, запись ждёт стол 2
        await limited.coordinator.handle(trigger: .activeSpaceChanged)
        await limited.advance(.milliseconds(400))  // опрос 2 — стол сменился: отсрочка
        desktops.set(D.reading())  // владелец вернулся на стол 1
        await limited.advance(.milliseconds(500))  // опрос 3 — устоялось: счёт отсрочек с нуля
        await limited.coordinator.handle(trigger: .activeSpaceChanged)
        await limited.advance(.milliseconds(400))  // опрос 4 — снова смена посреди опроса
        #expect(limited.desktop.scanCount == 4)
        #expect(limited.events(of: "window.restore_postponed").map { $0.fields["retry"] } == [.bool(true), .bool(true)])
        #expect(limited.desktop.moveCalls.isEmpty)
    }

    @Test("Обновление «последнего хорошего» по опросу, за время которого сменился открытый стол, не пишется: отказ, в журнале — снимок отброшен")
    func lastGoodIsNotUpdatedWhenTheDesktopChangedDuringTheScan() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: nil, windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        await h.advance(.seconds(31))  // условия снимка открыты
        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNow(pinned: false) }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.desktop.scanLatch.open()
        let saved = await saving.value
        #expect(saved.outcome == .aborted && saved.desktopChanged, "\(saved)")
        #expect(h.savedDocument().profile(for: "set-A") == nil, "«последнее хорошее» не записано")
        #expect(h.events(of: "window.capture_discarded").map(\.fields) == [["why": "desktop_changed"]])
    }

    @Test("Снимок по такту, за время опроса которого сменился открытый стол, выбрасывается")
    func periodicCaptureIsDiscardedWhenTheDesktopChanged() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: nil, windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        for _ in 0..<14 { await h.tickAfter(.seconds(2)) }  // до 28 с условия закрыты
        await h.desktop.scanLatch.close()
        let ticking = Task { await h.tickAfter() }  // 30 с: условия открыты, опрос встаёт у шлагбаума
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.desktop.scanLatch.open()
        await ticking.value
        #expect(h.events(of: "window.capture").isEmpty)
        #expect(h.events(of: "window.capture_discarded").map(\.fields) == [["why": "desktop_changed"]])
        #expect(h.savedDocument().profile(for: "set-A") == nil)
    }

    // MARK: То же окно

    @Test("Окно записи владелец перенёс через Mission Control на другой стол того же экрана и не нажал «Запомнить» — после переподключения оно возвращается: это то же окно")
    func theRecordsOwnWindowMovedToAnotherDesktopReturns() async throws {
        let desktops = FakeDesktops()
        let onFirst = record(desktop: D.right1)
        let h = try Harness(mode: .active, document: pinned([onFirst]), windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()  // окно на месте, на столе записи: пара запомнена
        #expect(h.desktop.moveCalls.isEmpty)
        #expect(await h.coordinator.pairedWindowCount == 1)

        // Владелец перенёс окно на стол 2 правой и открыл его; после переподключения macOS сдвинула окно.
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        desktops.setAnswers([1: [D.right2]])
        h.desktop.setFrame(1, elsewhere)
        await h.verify(2)
        #expect(h.desktop.moveCalls.map(\.handle.token) == [1], "то же окно — запрет пары его не касается")
        #expect(near(try #require(h.desktop.frame(1)), target))
    }

    @Test("Двойник с другим номером окна по-прежнему не занимает место записи другого стола, хотя запись помнит своё окно")
    func aTwinWithAnotherNumberIsStillForbidden() async throws {
        let desktops = FakeDesktops()
        let onFirst = record(desktop: D.right1)
        let h = try Harness(mode: .active, document: pinned([onFirst]), windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        #expect(await h.coordinator.pairedWindowCount == 1)
        // Окно записи закрыли; на открытом теперь столе 2 правой — другое окно того же приложения.
        h.desktop.remove(1)
        h.desktop.add(chatWindow(2, elsewhere))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        desktops.setAnswers([2: [D.right2]])
        await h.verify(2)
        #expect(h.desktop.moveCalls.isEmpty, "двойник не тронут")
    }

    @Test("Пара с окном другого экрана (двойник на левой панели) не запоминается как «то же окно»: иначе он ушёл бы из-под запрета")
    func crossScreenPairIsNotRemembered() async throws {
        let desktops = FakeDesktops()
        let onSecond = record(desktop: D.right2)
        let h = try Harness(
            mode: .shadow, document: pinned([onSecond]), windows: [chatWindow(1, Fixture.frame(on: Fixture.left, x: 300, y: 200, width: 1280, height: 785))],
            desktops: desktops)
        h.desktop.setCGOnly([serverWindow(50)])
        desktops.setAnswers([1: [D.left1], 50: [D.right2]])
        await h.verify()
        #expect(await h.coordinator.ghosts().first?.state == .willMove, "двойник с левой — пара для плана (экраны разные)")
        #expect(await h.coordinator.pairedWindowNumber(for: onSecond.id) == nil, "но не «то же окно»")
    }

    @Test("Привязки снимков «последнего хорошего» тоже запоминают своё окно (окно на столе записи)")
    func lastGoodBindingsRememberTheirWindow() async throws {
        let desktops = FakeDesktops()
        let lastGoodRecord = record(desktop: D.right1)
        let h = try Harness(
            mode: .shadow, document: Scenario.document(lastGood: [lastGoodRecord], pinned: [record(desktop: D.right1)]),
            windows: [chatWindow(1, target)], desktops: desktops)
        desktops.setAnswers([1: [D.right1]])
        await h.verify()
        for _ in 0..<16 { await h.tickAfter(.seconds(2)) }
        #expect(!h.events(of: "window.capture").isEmpty)
        #expect(await h.coordinator.pairedWindowNumber(for: lastGoodRecord.id) == 1)
    }

    @Test("«Последнее хорошее»: окно сутки пролежало на другом столе (привязка забыта), потом открылось на столе 2 — привязывается к своей записи как то же окно, второй записи нет")
    func lastGoodRebindsTheSameWindowAfterItsBindingExpired() async throws {
        let desktops = FakeDesktops()
        let lastGoodRecord = record(desktop: D.right1)
        let notesFrame = Fixture.frame(on: Fixture.left, x: 100, y: 100, width: 800, height: 600)
        let notes = Fixture.live(7, "com.example.notes", title: "Заметки", frame: notesFrame, pid: 501)
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: [lastGoodRecord]), windows: [chatWindow(1, target), notes], desktops: desktops)
        desktops.setAnswers([1: [D.right1], 7: [D.left1]])
        await h.verify()
        for _ in 0..<16 { await h.tickAfter(.seconds(2)) }  // снимки: окно привязано к записи, номер окна запомнен
        #expect(await h.coordinator.pairedWindowNumber(for: lastGoodRecord.id) == 1)
        // Владелец перенёс окно на стол 2 правой (открыт стол 1): Accessibility его не видит, оконный сервер знает.
        h.desktop.remove(1)
        h.desktop.setCGOnly([serverWindow(1)])
        desktops.setAnswers([1: [D.right2], 7: [D.left1]])
        for _ in 0..<5 { await h.tickAfter(.seconds(2)) }
        // Прошли сутки; заметки сдвинули — снимок забывает привязку окна, которого так долго не было видно.
        await h.clock.advance(by: .seconds(24 * 3600 + 60))
        h.desktop.setFrame(7, notesFrame.offsetBy(dx: 200, dy: 100))
        for _ in 0..<5 { await h.tickAfter(.seconds(2)) }
        // Владелец открыл стол 2: то же окно на экране, на прежнем месте.
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        h.desktop.add(chatWindow(1, target))
        for _ in 0..<5 { await h.tickAfter(.seconds(2)) }
        let chats = try #require(h.savedDocument().profile(for: "set-A")?.lastGood).filter { $0.bundleID == chat }
        #expect(chats.count == 1, "второй записи нет: \(chats.count)")
        #expect(chats.first?.desktopID == D.right2, "запись следует за своим окном")
    }

    // MARK: «Последнее хорошее» и поставленные нами окна

    @Test("Обновление «последнего хорошего»: окно, которое мы поставили по закреплённой записи, привязывается к своей записи и с другим столом; второй записи не появляется")
    func lastGoodBindsTheWindowWePlaced() async throws {
        let desktops = FakeDesktops()
        let document = Scenario.document(lastGood: [record(desktop: D.right2)], pinned: [record(desktop: D.right2)])
        // macOS сгребла окно на ноутбук: возврат ставит его на правую, на её открытый стол 1, а у записей — стол 2.
        let h = try Harness(
            mode: .active, document: document, windows: [chatWindow(1, Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 1280, height: 785))],
            desktops: desktops)
        desktops.setAnswers([1: [D.laptop1]])
        await h.verify()
        #expect(h.desktop.moveCalls.count == 1)
        desktops.setAnswers([1: [D.right1]])
        for _ in 0..<20 { await h.tickAfter(.seconds(2)) }  // условия снимка открылись, снимки идут
        // Владелец чуть сдвинул окно — привязанная запись следует за ним, новой записи нет.
        h.desktop.setFrame(1, target.offsetBy(dx: 120, dy: 40))
        for _ in 0..<5 { await h.tickAfter(.seconds(2)) }
        let lastGood = try #require(h.savedDocument().profile(for: "set-A")?.lastGood)
        #expect(lastGood.count == 1, "вторая запись не появилась: \(lastGood.count)")
        #expect(lastGood.first?.desktopID == D.right1, "стол записи — стол окна")
    }

    // MARK: Чистка памяти о поставленных окнах и о «том же окне»

    /// Возврат поставил окно чата с ноутбука на правую («поставлено нами»); окно заметок стоит на месте на своём столе («то же окно»
    /// запомнено); окно терминала без записи держит список процессов непустым.
    private func placedWorld() async throws -> Harness {
        let desktops = FakeDesktops()
        let notesFrame = Fixture.frame(on: Fixture.left, x: 100, y: 100, width: 800, height: 600)
        var notesRecord = Fixture.record("com.example.notes", title: "Заметки", slot: Fixture.left, frame: notesFrame)
        notesRecord.desktopID = D.left1
        let windows = [
            chatWindow(1, Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 1280, height: 785)),
            Fixture.live(9, "com.example.notes", title: "Заметки", frame: notesFrame, pid: 501),
            Fixture.live(12, "com.example.terminal", title: "Терминал", frame: Fixture.frame(on: Fixture.middle, x: 100, y: 100, width: 700, height: 500), pid: 777),
        ]
        let h = try Harness(mode: .active, document: pinned([record(desktop: D.right2), notesRecord]), windows: windows, desktops: desktops)
        desktops.setAnswers([1: [D.laptop1], 9: [D.left1], 12: [D.middle1]])
        await h.verify()
        #expect(await h.coordinator.placedHandleCount == 1)
        #expect(await h.coordinator.pairedWindowCount == 1)
        return h
    }

    @Test("Память чистится по завершившимся процессам: чат завершился — «поставлено нами» забыто; заметки — «то же окно» забыто")
    func memoryIsForgottenWhenAppsQuit() async throws {
        let h = try await placedWorld()
        h.desktop.killProcess(300)
        _ = await h.coordinator.restoreNow(dryRun: true)  // любой опрос
        #expect(await h.coordinator.placedHandleCount == 0)
        #expect(await h.coordinator.pairedWindowCount == 1, "заметки живы")
        h.desktop.killProcess(501)
        _ = await h.coordinator.restoreNow(dryRun: true)
        #expect(await h.coordinator.pairedWindowCount == 0)
    }

    @Test("«Отменить» вернуло окно на прежнее место — «поставлено нами» забыто")
    func placedIsForgottenOnUndo() async throws {
        let h = try await placedWorld()
        let undone = await h.coordinator.undoLastRestore()
        #expect(undone.restored == 1)
        #expect(await h.coordinator.placedHandleCount == 0)
    }

    @Test("Удаление профиля набора забывает и «поставлено нами», и «то же окно»")
    func memoryIsForgottenWhenTheProfileIsDeleted() async throws {
        let h = try await placedWorld()
        #expect(await h.coordinator.deleteProfile(fingerprint: "set-A"))
        #expect(await h.coordinator.placedHandleCount == 0)
        #expect(await h.coordinator.pairedWindowCount == 0)
    }
}
