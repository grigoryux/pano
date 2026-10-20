import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: рабочие столы — свежесть и цена", .timeLimit(.minutes(1)))
struct CoordinatorDesksTests {
    private typealias D = DesksFixture
    private let notes = Scenario.app
    private let mail = "com.example.mail"

    /// Возврат окон после подтверждения набора сам не стартует (долгая пауза на ручных часах): окна опрашивает только то, что заказал тест.
    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    /// Три окна заметок на открытых столах левой, средней и правой панелей (видны) и окно почты на втором столе средней (не видно).
    private func makeHarness(_ desktops: FakeDesktops = FakeDesktops()) throws -> Harness {
        let h = try Harness(mode: .shadow, windows: Scenario.arranged(), settings: slowStart(), desktops: desktops)
        h.desktop.setCGOnly([
            CGOnlyWindow(number: 900, pid: 600, bundleID: mail, bounds: Fixture.frame(on: Fixture.middle, x: 300, y: 300, width: 700, height: 500), classification: .otherSpace),
        ])
        desktops.setAnswers([1: [D.left1], 2: [D.middle1], 3: [D.right1], 900: [D.middle2]])
        return h
    }

    private func verified(_ h: Harness, _ number: Int = 1) async {
        await h.coordinator.handle(phase: .verified(Fixture.epoch(number)))
    }

    private func screen(_ report: DesksReport, _ slot: SlotID) -> ScreenDesks? {
        report.screens.first { $0.slot == slot }
    }

    // MARK: Цена

    @Test("Окно программы закрыто: каждый такт — только раскладка столов; ни описи оконного сервера, ни запросов по окнам, ни опроса Accessibility")
    func closedWindowReadsOnlyTheLayout() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        for _ in 0..<3 { await h.tickAfter() }
        #expect(desktops.readingCount >= 3, "раскладка — каждый такт")
        #expect(h.desktop.inventoryCount == 0, "полной описи без окна программы нет")
        #expect(desktops.askCalls.isEmpty, "столы окон без окна программы не спрашиваются")
        #expect(h.desktop.scanCount == 0, "столам Accessibility не нужен")
        let report = await h.coordinator.desks()
        #expect(report.source == .exact)
        #expect(screen(report, Fixture.middle)?.desktops.map(\.number) == [1, 2, nil])
        #expect(screen(report, Fixture.middle)?.desktops.allSatisfy { $0.apps.isEmpty } == true && report.windows.isEmpty, "приложений и окон без окна программы нет")
    }

    @Test("Окно программы открыто: столы окон и приложения по столам сразу, без опроса Accessibility; такт держит их свежими")
    func openWindowGetsAppsAndWindows() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let report = await h.coordinator.desks()
        #expect(h.desktop.inventoryCount == 1 && h.desktop.scanCount == 0)
        #expect(screen(report, Fixture.middle)?.desktops[0].apps == [AppCount(bundleID: notes, windows: 1)])
        #expect(screen(report, Fixture.middle)?.desktops[1].apps == [AppCount(bundleID: mail, windows: 1)], "окно другого стола — на своём столе")
        #expect(report.windows.map(\.number).sorted() == [1, 2, 3, 900])
        #expect(report.windows.first { $0.number == 900 }?.desktopID == D.middle2)

        await h.tickAfter()
        #expect(h.desktop.inventoryCount == 2, "пока окно открыто — опись каждый такт")
        #expect(h.desktop.scanCount == 0)
    }

    @Test("Кэш столов окон: в неизменном мире следующий такт ни о чём источник не спрашивает; новое окно — спрашивается только оно")
    func cacheAvoidsRepeatedQueries() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        #expect(desktops.askedNumbers.sorted() == [1, 2, 3, 900])
        await h.tickAfter()
        await h.tickAfter()
        #expect(desktops.askedNumbers.sorted() == [1, 2, 3, 900], "ничего не изменилось — повторных вопросов нет")

        h.desktop.add(Fixture.live(7, mail, frame: Fixture.frame(on: Fixture.left, x: 600, y: 500, width: 700, height: 500), pid: 600))
        desktops.answer(7, [D.left1])
        await h.tickAfter()
        #expect(desktops.askCalls.last == [7], "спрошено только новое окно")
        #expect(screen(await h.coordinator.desks(), Fixture.left)?.desktops[0].apps.contains(AppCount(bundleID: mail, windows: 1)) == true)
    }

    @Test("Чтение столов — только память: сто вызовов не трогают ни источник столов, ни опись, ни Accessibility")
    func readingTheDesksIsCheap() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let readings = desktops.readingCount
        let inventories = h.desktop.inventoryCount
        for _ in 0..<100 { _ = await h.coordinator.desks() }
        #expect(desktops.readingCount == readings && h.desktop.inventoryCount == inventories && h.desktop.scanCount == 0)
    }

    // MARK: Свежесть

    @Test("Смена стола: столы пересчитаны сразу, без такта, и ревизия выросла; ещё раз — через 0,5 с")
    func spaceChangeRefreshesImmediatelyAndAgainLater() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let before = await h.coordinator.status().desksRevision
        let readings = desktops.readingCount

        // Владелец открыл второй стол средней панели: окно заметок ушло с экрана, окно почты на экране.
        desktops.set(D.reading(currents: [Fixture.middle: D.middle2]))
        h.desktop.remove(2)
        h.desktop.setCGOnly([CGOnlyWindow(number: 2, pid: 501, bundleID: notes, bounds: Scenario.arranged()[1].frame, classification: .otherSpace)])
        h.desktop.add(Fixture.live(900, mail, frame: Fixture.frame(on: Fixture.middle, x: 300, y: 300, width: 700, height: 500), pid: 600))
        desktops.setAnswers([1: [D.left1], 2: [D.middle1], 3: [D.right1], 900: [D.middle2]])
        await h.coordinator.handle(trigger: .activeSpaceChanged)

        let report = await h.coordinator.desks()
        #expect(screen(report, Fixture.middle)?.desktops.first(where: \.isCurrent)?.id == D.middle2, "открытый стол — новый, сразу")
        #expect(screen(report, Fixture.middle)?.desktops[0].apps == [AppCount(bundleID: notes, windows: 1)])
        #expect(screen(report, Fixture.middle)?.desktops[1].apps == [AppCount(bundleID: mail, windows: 1)])
        #expect(await h.coordinator.status().desksRevision > before, "окно перечитает столы по ревизии")
        #expect(desktops.readingCount == readings + 1)

        await h.advance(.milliseconds(400))
        #expect(desktops.readingCount == readings + 1, "раньше 0,5 с повтора нет")
        await h.advance(.milliseconds(100))
        #expect(desktops.readingCount == readings + 2, "через 0,5 с — ещё раз")
        #expect(h.desktop.scanCount == 0)
    }

    @Test("Смена стола без окна программы: открытый стол в раскладке меняется сразу, опись не берётся")
    func spaceChangeWithoutTheWindow() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.tickAfter()
        desktops.set(D.reading(currents: [Fixture.left: D.left2]))
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        #expect(screen(await h.coordinator.desks(), Fixture.left)?.desktops.first(where: \.isCurrent)?.id == D.left2)
        #expect(h.desktop.inventoryCount == 0)
    }

    @Test("Пачка переключений склеивается: три смены стола за 0,4 с — каждая пересчитана сразу, а отложенный пересчёт один, через 0,5 с после последней")
    func burstOfSpaceChangesIsCoalesced() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        let readings = desktops.readingCount
        for step in 0..<3 {
            if step > 0 { await h.advance(.milliseconds(200)) }
            await h.coordinator.handle(trigger: .activeSpaceChanged)
        }
        #expect(desktops.readingCount == readings + 3)
        await h.advance(.milliseconds(400))  // 0,8 с от первой, 0,4 с от последней
        #expect(desktops.readingCount == readings + 3, "отложенный пересчёт сдвигается каждой новой сменой стола")
        await h.advance(.milliseconds(100))
        #expect(desktops.readingCount == readings + 4)
        await h.advance(.seconds(1))
        #expect(desktops.readingCount == readings + 4, "один отложенный пересчёт на пачку")
    }

    @Test("Новый набор экранов сбрасывает кэш: столы окон спрашиваются заново; до ближайшего такта столов нет — места экранов другие")
    func newDisplaySetResetsTheCache() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        await h.tickAfter()
        let asked = desktops.askedNumbers.count
        await verified(h, 2)
        #expect(await h.coordinator.desks() == .empty)
        await h.tickAfter()
        #expect(desktops.askedNumbers.count == asked + 4, "все четыре окна спрошены заново")
        #expect(await h.coordinator.desks().screens.isEmpty == false)
    }

    @Test("То же подтверждение набора ещё раз кэш и столы не трогает")
    func sameEpochAgainKeepsTheCache() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let report = await h.coordinator.desks()
        let asked = desktops.askedNumbers.count
        await verified(h)
        #expect(await h.coordinator.desks() == report)
        await h.tickAfter()
        #expect(desktops.askedNumbers.count == asked)
    }

    @Test("Пробуждение сбрасывает кэш: за время сна окна могли разойтись по столам")
    func wakeResetsTheCache() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let asked = desktops.askedNumbers.count
        await h.coordinator.handle(trigger: .wake)
        await h.tickAfter()
        #expect(desktops.askedNumbers.count == asked + 4)
    }

    @Test("Сменилась раскладка столов (владелец добавил стол) — кэш сброшен; сменился только открытый стол — нет")
    func layoutChangeResetsTheCache() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let asked = desktops.askedNumbers.count
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.tickAfter()
        // Окно 3 на правой: его стол R1 перестал быть открытым, а оно всё ещё на экране — противоречие, его и только его спросили снова.
        #expect(desktops.askedNumbers.count == asked + 1 && desktops.askCalls.last == [3])

        var added = D.reading(currents: [Fixture.right: D.right2])
        added.monitors[1].spaces.append(SpaceEntry(uuid: "L3-0000"))
        desktops.set(added)
        let before = desktops.askedNumbers.count
        await h.tickAfter()
        #expect(desktops.askedNumbers.count == before + 4, "новый стол — все столы окон заново")
        #expect(screen(await h.coordinator.desks(), Fixture.left)?.desktops.map(\.number) == [1, 2, 3])
    }

    @Test("Окно программы закрыли: приложения и окна убраны из памяти, столы остались; ревизия выросла; открыли снова — всё спрошено заново")
    func closingTheWindowDropsTheHeavyPart() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        let revision = await h.coordinator.status().desksRevision
        await h.coordinator.setDesksWatched(false)
        let report = await h.coordinator.desks()
        #expect(report.windows.isEmpty && report.screens.allSatisfy { $0.desktops.allSatisfy { $0.apps.isEmpty } && $0.unknown.isEmpty })
        #expect(screen(report, Fixture.left)?.desktops.count == 2, "столы остались")
        #expect(await h.coordinator.status().desksRevision > revision)
        await h.tickAfter()
        #expect(h.desktop.inventoryCount == 1, "закрыто — без описи")

        let asked = desktops.askedNumbers.count
        await h.coordinator.setDesksWatched(true)
        #expect(desktops.askedNumbers.count == asked + 4, "пока окно было закрыто, столы окон не проверялись — спрошены заново")
    }

    @Test("Пока набор экранов не подтверждён, столов нет; экраны поплыли или набор не подтвердился — столы забыты, ревизия выросла")
    func unconfirmedDisplaysHaveNoDesks() async throws {
        for phase in [DisplayPhase.unstable(since: Harness.startDate), DisplayPhase.degraded(reason: "x")] {
            let desktops = FakeDesktops()
            let h = try makeHarness(desktops)
            await h.tickAfter()
            #expect(await h.coordinator.desks() == .empty)
            await verified(h)
            await h.tickAfter()
            #expect(await h.coordinator.desks().screens.count == 4)
            let revision = await h.coordinator.status().desksRevision
            await h.coordinator.handle(phase: phase)
            #expect(await h.coordinator.desks() == .empty, "\(phase)")
            #expect(await h.coordinator.status().desksRevision > revision)
        }
    }

    @Test("Пересчёт, начатый при одном наборе экранов и законченный при другом, выбрасывается: столы прежних мест новому набору не годятся")
    func refreshThatOutlivesItsPhaseIsDropped() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await desktops.readingLatch.close()
        let watching = Task { await h.coordinator.setDesksWatched(true) }
        #expect(await desktops.readingLatch.held(within: .seconds(10)), "пересчёт дошёл до чтения раскладки")
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await desktops.readingLatch.open()
        await watching.value
        #expect(await h.coordinator.desks() == .empty)
        #expect(h.desktop.inventoryCount == 0, "после смены фазы опись даже не бралась")
    }

    @Test("Пересчёт, на время описи или вопроса о столах окон которого пришёл другой набор экранов, не оставляет столов по местам прежнего набора: либо выброшен, либо пересчитан по новому")
    func refreshThatOutlivesItsEpochLeavesNoStaleDesks() async throws {
        let newSlots = [Fixture.laptop, Fixture.middle, Fixture.right]
        for stopAtInventory in [true, false] {
            let desktops = FakeDesktops()
            let h = try makeHarness(desktops)
            await verified(h)
            let latch = stopAtInventory ? h.desktop.inventoryLatch : desktops.askLatch
            await latch.close()
            let watching = Task { await h.coordinator.setDesksWatched(true) }
            #expect(await latch.held(within: .seconds(10)), "пересчёт дошёл до шлагбаума")
            // Пока шла опись (или вопрос о столах), левая панель ушла из набора: новая эпоха с другими местами.
            await h.coordinator.handle(phase: .verified(Fixture.epoch(2, slots: newSlots)))
            await latch.open()
            await watching.value
            let slots = await h.coordinator.desks().screens.map(\.slot)
            let stage = stopAtInventory ? "описи" : "вопросе о столах"
            #expect(slots.isEmpty || slots == newSlots.sorted(), "остановка на \(stage): столы прежнего набора остались — \(slots)")
            await h.tickAfter()
            #expect(await h.coordinator.desks().screens.map(\.slot) == newSlots.sorted(), "ближайший такт — по местам нового набора")
        }
    }

    // MARK: Пересчёты никого не ждут

    @Test("Пересчёт, вставший на ожидании (опись зависла), не держит остальных: смена стола и открытие окна программы проходят сами")
    func aStuckRefreshDoesNotHoldOthers() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        await h.desktop.inventoryLatch.holdNextPass()
        let stuck = Task { await h.coordinator.tick() }  // такт встаёт на описи
        let held = await h.desktop.inventoryLatch.held(within: .seconds(10))
        #expect(held, "такт дошёл до описи и стоит")
        desktops.set(D.reading(currents: [Fixture.middle: D.middle2]))
        let switched = await finishes(within: 10) { await h.coordinator.handle(trigger: .activeSpaceChanged) }
        #expect(switched, "смена стола не ждёт зависший такт")
        #expect(screen(await h.coordinator.desks(), Fixture.middle)?.desktops.first(where: \.isCurrent)?.id == D.middle2)
        let reopened = await finishes(within: 10) {
            await h.coordinator.setDesksWatched(false)
            await h.coordinator.setDesksWatched(true)
        }
        #expect(reopened, "закрыть и снова открыть окно программы можно, пока такт стоит")
        await h.desktop.inventoryLatch.open()
        let stuckDone = await finishes(within: 10) { await stuck.value }
        #expect(stuckDone, "отпущенный такт доходит до конца")
        #expect(screen(await h.coordinator.desks(), Fixture.middle)?.desktops.first(where: \.isCurrent)?.id == D.middle2,
                "отпущенный старый такт не вернул прежний открытый стол")
    }

    @Test("Старый пересчёт, закончивший позже нового, его не перетирает: на столах — то, что видел новый")
    func anOlderPassDoesNotOverwriteANewerOne() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        await h.coordinator.setDesksWatched(true)
        await h.desktop.inventoryLatch.holdNextPass()
        let older = Task { await h.coordinator.handle(trigger: .activeSpaceChanged) }  // видит открытым первый стол средней
        let held = await h.desktop.inventoryLatch.held(within: .seconds(10))
        #expect(held, "старый пересчёт дошёл до описи и стоит")
        desktops.set(D.reading(currents: [Fixture.middle: D.middle2]))
        let newer = await finishes(within: 10) { await h.coordinator.handle(trigger: .activeSpaceChanged) }  // новый: открыт второй
        #expect(newer, "новый пересчёт не ждёт старого")
        await h.desktop.inventoryLatch.open()
        let olderDone = await finishes(within: 10) { await older.value }
        #expect(olderDone)
        #expect(screen(await h.coordinator.desks(), Fixture.middle)?.desktops.first(where: \.isCurrent)?.id == D.middle2,
                "старый проход закончил позже, но его раскладка устарела")
    }

    // MARK: Набор экранов не подтверждён

    @Test("Незнакомый набор (первый запуск: раскладки нет) — столы и окна подключённых экранов для показа есть, хотя набор не подтверждён")
    func unknownSetShowsDesks() async throws {
        let desktops = FakeDesktops()
        let slots = FakeScreenSlots()
        let h = try Harness(mode: .shadow, document: nil, windows: Scenario.arranged(), settings: slowStart(), desktops: desktops, screenSlots: slots)
        desktops.setAnswers([1: [D.left1], 2: [D.middle1], 3: [D.right1]])
        await h.coordinator.handle(phase: .degraded(reason: "unknown_set"))
        await h.tickAfter()
        let closed = await h.coordinator.desks()
        #expect(closed.source == .exact)
        #expect(closed.screens.map(\.slot) == [Fixture.laptop, Fixture.left, Fixture.middle, Fixture.right].sorted())
        #expect(screen(closed, Fixture.middle)?.desktops.map(\.number) == [1, 2, nil])

        await h.coordinator.setDesksWatched(true)
        let open = await h.coordinator.desks()
        #expect(open.windows.map(\.number).sorted() == [1, 2, 3], "окна на экранах видны с первого запуска")
        #expect(screen(open, Fixture.left)?.desktops.first?.apps == [AppCount(bundleID: notes, windows: 1)])
        #expect(h.desktop.scanCount == 0, "только показ: ни опроса Accessibility, ни планов")
        #expect(open.windows.allSatisfy { $0.misplacedGhostID == nil }, "рамки — только на подтверждённом наборе")
    }

    @Test("Неполный набор — столы только подключённых экранов (тех, что есть сейчас)")
    func incompleteSetShowsOnlyConnectedScreens() async throws {
        let desktops = FakeDesktops()
        let connected = Fixture.epoch(slots: [Fixture.laptop, Fixture.left, Fixture.middle]).slots
        let h = try Harness(mode: .shadow, windows: Scenario.arranged(), settings: slowStart(), desktops: desktops, screenSlots: FakeScreenSlots(connected))
        await h.coordinator.handle(phase: .degraded(reason: "partial"))
        await h.tickAfter()
        #expect(await h.coordinator.desks().screens.map(\.slot) == [Fixture.laptop, Fixture.left, Fixture.middle].sorted())
    }

    @Test("Пока экраны собираются (меняются), столов нет, даже когда места известны: места ещё не устоялись")
    func assemblyShowsNothing() async throws {
        let slots = FakeScreenSlots()
        let h = try Harness(mode: .shadow, windows: Scenario.arranged(), settings: slowStart(), desktops: FakeDesktops(), screenSlots: slots)
        await h.coordinator.handle(phase: .degraded(reason: "unknown_set"))
        await h.tickAfter()
        #expect(await h.coordinator.desks().screens.isEmpty == false)
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        #expect(await h.coordinator.desks() == .empty)
        await h.tickAfter()
        #expect(await h.coordinator.desks() == .empty, "такт на сборке столов не собирает")
        let calls = slots.calls
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        #expect(await h.coordinator.desks() == .empty && slots.calls == calls, "смена стола на сборке ничего не пересчитывает")
    }

    @Test("Набор подтвердился — места подтверждённого набора, а не места для показа")
    func confirmedSetUsesTheEpochSlots() async throws {
        let slots = FakeScreenSlots(Fixture.epoch(slots: [Fixture.laptop]).slots)
        let h = try Harness(mode: .shadow, windows: Scenario.arranged(), settings: slowStart(), desktops: FakeDesktops(), screenSlots: slots)
        await verified(h)
        await h.tickAfter()
        #expect(await h.coordinator.desks().screens.count == 4)
        #expect(slots.calls == 0)
    }

    // MARK: Журнал

    @Test("Журнал: источник столов — при первом чтении и при смене источника, а не каждый такт; без имён и ключей")
    func journalNotesTheSourceOnlyWhenItChanges() async throws {
        let desktops = FakeDesktops()
        let h = try makeHarness(desktops)
        await verified(h)
        for _ in 0..<5 { await h.tickAfter() }
        #expect(h.events(of: "window.desktops").map(\.fields) == [["source": "skylight"]])

        desktops.set(D.reading(source: .file))  // точный источник пропал — файл
        for _ in 0..<3 { await h.tickAfter() }
        desktops.set(.none)
        await h.tickAfter()
        desktops.set(D.reading())
        await h.tickAfter()
        #expect(h.events(of: "window.desktops").map(\.fields) == [["source": "skylight"], ["source": "file"], ["source": "none"], ["source": "skylight"]])
        let text = h.events.events.map { "\($0.fields)" }.joined()
        #expect(!text.contains("0000") && !text.contains(mail), "ни ключей столов, ни приложений")
    }

    @Test("Запуск: источник столов в журнале сразу, ещё до подтверждения набора экранов; без источника — «столы неизвестны»")
    func runNotesTheSourceAtStart() async throws {
        for (desktops, expected) in [(FakeDesktops() as any DesktopSource, "skylight"), (NoDesktops() as any DesktopSource, "none")] {
            let h = try Harness(mode: .shadow, windows: Scenario.arranged(), settings: slowStart(), desktops: desktops)
            let (phases, phaseSink) = AsyncStream<DisplayPhase>.makeStream()
            let (triggers, triggerSink) = AsyncStream<WindowTrigger>.makeStream()
            let runner = Task { await h.coordinator.run(phases: phases, triggers: triggers) }
            for await _ in h.coordinator.statuses { break }
            phaseSink.finish()
            triggerSink.finish()
            await runner.value
            #expect(h.events(of: "window.desktops").map(\.fields) == [["source": .string(expected)]])
        }
    }
}
