import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: восстановление", .timeLimit(.minutes(1)))
struct CoordinatorRestoreTests {
    private let arranged = Scenario.arranged()
    private let dumped = Scenario.dumped()

    @Test("Режим тени (по умолчанию): план считается и пишется в журнал, ни одно окно не двигается")
    func shadowModeMovesNothing() async throws {
        let h = try Harness()
        await h.verify()
        #expect(h.desktop.moveCalls.isEmpty, "поддельный перемещатель не вызывался ни разу")
        let shadow = h.events(of: "window.shadow")
        #expect(shadow.count == 1)
        #expect(shadow.first?.fields["would_move"] == .int(3))
        #expect(shadow.first?.fields["pending"] == .int(0))
        #expect(shadow.first?.fields["skipped"] == .int(0))
        #expect(h.events(of: "window.restore").isEmpty)
        for window in dumped {
            #expect(h.desktop.frame(window.handle.token) == window.frame)
        }
        let status = await h.coordinator.status()
        #expect(status.mode == .shadow && status.lastRestore?.dryRun == true && status.lastRestore?.wouldMove == 3)
    }

    @Test("Сухой прогон по кнопке показывает, сколько окон сдвинуто бы, и ничего не двигает")
    func dryRunByRequest() async throws {
        let h = try Harness(mode: .active)
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        await h.coordinator.drain()
        // Активный режим уже применил: вернём окна назад и спросим сухой прогон.
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        let before = h.desktop.moveCalls.count
        let report = await h.coordinator.restoreNow(dryRun: true)
        #expect(report.outcome == .dryRun && report.wouldMove == 3)
        #expect(h.desktop.moveCalls.count == before)
    }

    @Test("Явное «Применить окна» работает и в режиме тени")
    func manualRestoreWorksInShadowMode() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.outcome == .applied && report.moved == 3)
        #expect(h.desktop.moveCalls.count == 3)
        for window in arranged {
            let frame = try #require(h.desktop.frame(window.handle.token))
            #expect(near(frame, window.frame))
        }
    }

    @Test("Активный режим применяет план сам; повторный проход ничего не двигает")
    func activeModeApplies() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        #expect(h.desktop.moveCalls.count == 3)
        for window in arranged {
            #expect(near(try #require(h.desktop.frame(window.handle.token)), window.frame))
        }
        let restore = h.events(of: "window.restore")
        #expect(restore.count == 1)
        #expect(restore.first?.fields["moved"] == .int(3) && restore.first?.fields["aborted"] == .bool(false))
        #expect(h.events(of: "window.shadow").isEmpty)
        // Условия снимка закрыты на время и после восстановления.
        let status = await h.coordinator.status()
        #expect(status.lastRestore?.moved == 3)
        guard case .closed(let blocks) = status.capture else {
            Issue.record("снимок должен быть закрыт сразу после восстановления")
            return
        }
        #expect(blocks.contains(.restoreCooldown))
        // Второй проход: всё уже на месте.
        let again = await h.coordinator.restoreNow(dryRun: true)
        #expect(again.wouldMove == 0 && again.plan?.skipped(.alreadyInPlace) == 3)
    }

    @Test("Окно приложения без записи и неизвестное приложение не трогаются в активном режиме")
    func foreignWindowsAreNeverTouched() async throws {
        var windows = dumped
        windows.append(Fixture.live(20, "com.example.stranger", title: "Чужое окно", frame: CGRect(x: 300, y: 300, width: 600, height: 400), pid: 700))
        windows.append(Fixture.live(21, Scenario.app, title: "Совсем другое окно того же приложения", frame: CGRect(x: 500, y: 500, width: 300, height: 200), pid: 501, ordinal: 7))
        let h = try Harness(mode: .active, windows: windows)
        await h.verify()
        #expect(Set(h.desktop.moveCalls.map(\.handle.token)) == [1, 2, 3])
        #expect(h.desktop.frame(20) == CGRect(x: 300, y: 300, width: 600, height: 400))
        #expect(h.desktop.frame(21) == CGRect(x: 500, y: 500, width: 300, height: 200))
    }

    @Test("Свёрнутые и полноэкранные окна не двигаются и попадают в отчёт")
    func minimizedAndFullScreenAreNeverMoved() async throws {
        var windows = dumped
        windows[0].isMinimized = true
        windows[1].isFullScreen = true
        let h = try Harness(mode: .active, windows: windows)
        await h.verify()
        #expect(Set(h.desktop.moveCalls.map(\.handle.token)) == [3])
        let report = await h.coordinator.restoreNow(dryRun: true)
        #expect(report.plan?.skipped(.minimized) == 1 && report.plan?.skipped(.fullScreen) == 1)
    }

    @Test("Не больше трёх применений на запись за эпоху: окно, которое система возвращает назад, ставится ровно три раза")
    func atMostThreeAppliesPerRecordPerEpoch() async throws {
        let h = try Harness(mode: .active)
        let displaced = dumped[0].frame
        await h.verify()  // применение 1: три окна по разу
        #expect(h.desktop.moveCalls.count == 3)
        func movesOfFirst() -> Int { h.desktop.moveCalls.filter { $0.handle.token == 1 }.count }
        for round in 2...3 {
            h.desktop.setFrame(1, displaced)  // система вернула окно назад (мышью никто не тащил)
            await h.advance(.seconds(3))  // проверка через 3 с
            #expect(movesOfFirst() == round, "применение \(round)")
        }
        h.desktop.setFrame(1, displaced)
        await h.advance(.seconds(3))
        #expect(movesOfFirst() == 3, "четвёртого применения нет")
        #expect(h.desktop.frame(1) == displaced)
        #expect(h.desktop.moveCalls.count == 5, "остальные два окна больше не двигались")
    }

    @Test("Новая эпоха экранов снова даёт записи три применения")
    func newEpochResetsAttempts() async throws {
        let h = try Harness(mode: .active)
        await h.verify(1)
        for _ in 2...3 {
            h.desktop.setFrame(1, dumped[0].frame)
            await h.advance(.seconds(3))
        }
        h.desktop.setFrame(1, dumped[0].frame)
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await h.verify(2)
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 1 }.count == 4, "в новой эпохе окно возвращено снова")
    }

    @Test("Запись, которую владелец сдвинул мышью после применения, получает ownerOverridden и больше не трогается")
    func ownerOverriddenByDrag() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        let landing = try #require(h.desktop.frame(2))
        let ownerSpot = Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 900, height: 700)
        h.desktop.setFrame(2, ownerSpot)
        h.desktop.setDragIdle(0.5)  // мышью только что тащили
        await h.advance(.seconds(3))
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 1, "окно не возвращено")
        #expect(h.desktop.frame(2) == ownerSpot)
        #expect(h.events(of: "window.owner_override").count == 1)
        #expect(landing != ownerSpot)
    }

    @Test("Окно, ушедшее с места спустя больше 10 с без возврата системой, тоже считается сдвинутым владельцем")
    func ownerOverriddenAfterSettleWindow() async throws {
        var settings = Harness.settings()
        settings.verificationDelay = .seconds(30)
        let h = try Harness(mode: .active, settings: settings)
        await h.verify()
        h.desktop.setFrame(2, Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 900, height: 700))
        await h.advance(.seconds(30))
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 1)
        #expect(h.events(of: "window.owner_override").count == 1)
    }

    @Test("Явное «Применить окна» забывает прежний ownerOverridden и счётчики")
    func manualRestoreForgetsOverrides() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        h.desktop.setFrame(2, Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 900, height: 700))
        h.desktop.setDragIdle(0.5)
        await h.advance(.seconds(3))
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 1)
        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.moved == 1)
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 2)
    }

    @Test("Новая фаза экранов прерывает идущий проход: оставшиеся окна не двигаются")
    func newPhaseAbortsInFlightPass() async throws {
        let h = try Harness(mode: .active)
        await h.desktop.moveLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        await h.desktop.moveLatch.waitForArrival()  // первое перемещение уже началось и ждёт
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))  // экраны снова поплыли
        await h.desktop.moveLatch.open()
        await h.coordinator.waitForIdle()
        #expect(h.desktop.moveCalls.count == 1, "второе и третье окно не тронуты")
        let restore = h.events(of: "window.restore")
        #expect(restore.count == 1)
        #expect(restore.first?.fields["aborted"] == .bool(true))
        #expect(restore.first?.fields["moved"] == .int(1))
        let status = await h.coordinator.status()
        #expect(status.epoch == nil, "набор снова не подтверждён")
    }

    @Test("Отказ приложения и «не отвечает» не ломают проход; остальные окна двигаются")
    func refusalsDoNotStopThePass() async throws {
        let h = try Harness(mode: .active)
        h.desktop.setRefusing(1, true)
        await h.verify()
        let restore = try #require(h.events(of: "window.restore").first)
        #expect(restore.fields["moved"] == .int(2) && restore.fields["refused"] == .int(1))
        #expect(h.desktop.moveCalls.count == 3)
    }

    @Test("Приложение держит минимальный размер: результат «ограничено», минимум запоминается, сохраняется и учитывается в плане")
    func learnsMinimumSize() async throws {
        let h = try Harness(mode: .active)
        h.desktop.setMinimumSize(Scenario.app, CGSize(width: 1100, height: 900))
        await h.verify()
        let restore = try #require(h.events(of: "window.restore").first)
        #expect(restore.fields["clamped"] == .int(3) && restore.fields["moved"] == .int(0))
        let learned = try #require(h.savedDocument().minimumSizes[Scenario.app])
        #expect(learned == CGSize(width: 1100, height: 900))
        // Окна снова свалены: новый план уже просит не меньше выученного минимума.
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        let plan = try #require(await h.coordinator.restoreNow(dryRun: true).plan)
        #expect(plan.moves.count == 3)
        for move in plan.moves {
            #expect(move.to.width >= 1100 - 0.001 && move.to.height >= 900 - 0.001)
            #expect(move.wasClamped)
        }
    }

    @Test("Отмена возвращает окна на прежние места, не трогая сдвинутые владельцем")
    func undoJournal() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        h.desktop.setFrame(2, Fixture.frame(on: Fixture.laptop, x: 700, y: 400, width: 900, height: 700))  // владелец сдвинул
        let report = await h.coordinator.undoLastRestore()
        #expect(report.outcome == .undone && report.restored == 2 && report.skipped == 1 && report.failed == 0)
        #expect(h.desktop.frame(1) == dumped[0].frame)
        #expect(h.desktop.frame(3) == dumped[2].frame)
        #expect(h.desktop.frame(2) == Fixture.frame(on: Fixture.laptop, x: 700, y: 400, width: 900, height: 700), "окно владельца осталось")
        let again = await h.coordinator.undoLastRestore()
        #expect(again.outcome == .nothingToUndo)
        // Отменённое само не повторяется до следующей эпохи.
        await h.advance(.seconds(3))
        #expect(h.desktop.moveCalls.count == 3 + 2)
        let events = h.events(of: "window.undo")
        #expect(events.first?.fields["restored"] == .int(2))
    }

    @Test("Отмена целого восстановления: после неё окна там же, где были до применения")
    func fullUndo() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        let report = await h.coordinator.undoLastRestore()
        #expect(report.restored == 3)
        for window in dumped { #expect(h.desktop.frame(window.handle.token) == window.frame) }
    }

    @Test("Проверка после применения дополняет журнал отмены: у окна остаётся самое первое место")
    func verificationKeepsFirstOriginalPlace() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        h.desktop.setFrame(1, dumped[0].frame)  // система вернула окно; проверка поставит снова
        await h.advance(.seconds(3))
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 1 }.count == 2)
        let report = await h.coordinator.undoLastRestore()
        #expect(report.restored == 3)
        #expect(h.desktop.frame(1) == dumped[0].frame, "возврат на место до первого применения")
    }

    // MARK: Закреплённое

    @Test("«Сохранить окна для этого набора» закрепляет снимок; он важнее последнего хорошего, пока не снят")
    func pinnedBeatsLastGood() async throws {
        let original = Scenario.records()
        // Сейчас окна стоят иначе, чем в «последнем хорошем»: 1 на средней, 2 на правой, 3 на левой.
        let rearranged = [
            Fixture.live(1, Scenario.app, title: "Один", frame: Fixture.frame(on: Fixture.middle, x: 10, y: 60, width: 800, height: 600), pid: 501, ordinal: 0),
            Fixture.live(2, Scenario.app, title: "Два", frame: Fixture.frame(on: Fixture.right, x: 20, y: 70, width: 900, height: 700), pid: 501, ordinal: 1),
            Fixture.live(3, Scenario.app, title: "Три", frame: Fixture.frame(on: Fixture.left, x: 30, y: 80, width: 1000, height: 800), pid: 501, ordinal: 2),
        ]
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: original), windows: rearranged)
        await h.verify()
        let save = await h.coordinator.saveNow(pinned: true)
        #expect(save == SaveReport(outcome: .saved, records: 3))
        let saved = try #require(h.savedDocument().profile(for: "set-A"))
        #expect(saved.pinned?.count == 3)
        #expect(saved.lastGood.map(\.placement) == original.map(\.placement), "последнее хорошее не тронуто")
        #expect(await h.coordinator.status().hasPinned)

        // Окна сгреблись на ноутбук; сухой прогон ведёт к закреплённой расстановке, а не к «последнему хорошему».
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        let pinnedPlan = try #require(await h.coordinator.restoreNow(dryRun: true).plan)
        for window in rearranged {
            let move = try #require(pinnedPlan.moves.first { $0.handle == window.handle })
            #expect(near(move.to, window.frame))
        }
        // Снятие закрепления возвращает «последнее хорошее».
        #expect(await h.coordinator.clearPinned())
        let goodPlan = try #require(await h.coordinator.restoreNow(dryRun: true).plan)
        for window in arranged {
            let move = try #require(goodPlan.moves.first { $0.handle == window.handle })
            #expect(near(move.to, window.frame))
        }
        #expect(await h.coordinator.status().hasPinned == false)
    }

    @Test("Закрепить нечего или набор не подтверждён — отказ с причиной")
    func pinRefusals() async throws {
        let h = try Harness(mode: .shadow, document: nil, windows: [])
        let early = await h.coordinator.saveNow(pinned: true)
        #expect(early.outcome == .displaysNotVerified)
        await h.verify()
        let empty = await h.coordinator.saveNow(pinned: true)
        #expect(empty.outcome == .nothingToSave)
    }

    // MARK: Отложенные записи

    private func documentWithExtras(_ extras: [WindowRecord]) -> WindowsDocument {
        Scenario.document(lastGood: Scenario.records() + extras)
    }

    @Test("Приложение запущено позже: запись отложена, через 1,5 с после запуска окно возвращается")
    func pendingRetriedOnAppLaunch() async throws {
        let late = "com.example.late"
        let target = Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500)
        let record = Fixture.record(late, title: "Позже", slot: Fixture.right, frame: target)
        let h = try Harness(mode: .active, document: documentWithExtras([record]))
        await h.verify()
        #expect(h.desktop.moveCalls.count == 3)
        #expect(await h.coordinator.status().pendingCount == 1)

        h.desktop.add(Fixture.live(9, late, title: "Позже", frame: CGRect(x: 80, y: 80, width: 700, height: 500), pid: 900))
        await h.coordinator.handle(trigger: .appLaunched(bundleID: late))
        await h.advance(.milliseconds(1_499))
        #expect(h.desktop.moveCalls.count == 3, "рано: прошло меньше 1,5 с")
        await h.advance(.milliseconds(1))
        #expect(h.desktop.moveCalls.count == 4)
        #expect(near(try #require(h.desktop.frame(9)), target))
        #expect(await h.coordinator.status().pendingCount == 0)
    }

    @Test("Окно было на другом столе: после смены стола через 400 мс запись возвращается")
    func pendingRetriedOnSpaceChange() async throws {
        let hidden = "com.example.elsewhere"
        let target = Fixture.frame(on: Fixture.left, x: 70, y: 80, width: 650, height: 450)
        let record = Fixture.record(hidden, title: "На другом столе", slot: Fixture.left, frame: target)
        let h = try Harness(mode: .active, document: documentWithExtras([record]))
        h.desktop.setRunning(hidden, true)
        h.desktop.setCGOnly([CGOnlyWindow(number: 77, pid: 700, bundleID: hidden, bounds: CGRect(x: 0, y: 0, width: 650, height: 450), classification: .otherSpace)])
        await h.verify()
        #expect(await h.coordinator.status().pendingCount == 1)

        h.desktop.add(Fixture.live(77, hidden, title: "На другом столе", frame: CGRect(x: 10, y: 10, width: 650, height: 450), pid: 700))
        await h.coordinator.handle(trigger: .activeSpaceChanged)
        await h.advance(.milliseconds(399))
        #expect(h.desktop.moveCalls.count == 3)
        await h.advance(.milliseconds(1))
        #expect(h.desktop.moveCalls.count == 4)
        #expect(near(try #require(h.desktop.frame(77)), target))
    }

    @Test("В режиме тени повтор отложенных тоже только пишет в журнал")
    func pendingRetryInShadowModeMovesNothing() async throws {
        let late = "com.example.late"
        let record = Fixture.record(late, title: "Позже", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500))
        let h = try Harness(mode: .shadow, document: documentWithExtras([record]))
        await h.verify()
        h.desktop.add(Fixture.live(9, late, title: "Позже", frame: CGRect(x: 80, y: 80, width: 700, height: 500), pid: 900))
        await h.coordinator.handle(trigger: .appLaunched(bundleID: late))
        await h.advance(.milliseconds(1_500))
        #expect(h.desktop.moveCalls.isEmpty)
        let shadows = h.events(of: "window.shadow")
        #expect(shadows.count == 2)
        #expect(shadows.last?.fields["origin"] == .string("pending") && shadows.last?.fields["would_move"] == .int(1))
    }
}
