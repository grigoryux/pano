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

    @Test("Новая фаза экранов прерывает идущий проход: оставшиеся окна не двигаются, итог прерванного перемещения не учитывается")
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
        #expect(restore.first?.fields["moved"] == .int(0), "итог перемещения, застигнутого сменой фазы, недостоверен и не засчитывается")
        let status = await h.coordinator.status()
        #expect(status.epoch == nil, "набор снова не подтверждён")
    }

    @Test("Проход, запрошенный во время другого, не теряется: после первого запускается отложенный")
    func passRequestedDuringAnotherIsDeferredNotLost() async throws {
        let h = try Harness(mode: .shadow)
        await h.desktop.scanLatch.close()
        // Пришёл неполный набор; проход встал в опросе окон (после сна опрос идёт долго).
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1, complete: false)))
        await h.desktop.scanLatch.waitForArrival()
        // Подтвердился полный набор; его проход находит, что первый ещё идёт, и откладывается.
        await h.coordinator.handle(phase: .verified(Fixture.epoch(2)))
        await h.coordinator.drain()
        #expect(h.events(of: "window.restore_busy").count == 1)
        await h.desktop.scanLatch.open()
        await h.coordinator.waitForIdle()
        await h.coordinator.drain()
        let shadows = h.events(of: "window.shadow")
        #expect(shadows.count == 1, "отложенный проход выполнился ровно один раз")
        #expect(shadows.first?.fields["epoch"] == .int(2) && shadows.first?.fields["would_move"] == .int(3))
    }

    @Test("«Вернуть» во время автоматического прохода (сразу после подтверждения набора) не отказывает «возврат уже идёт», а ждёт его конца и идёт следом")
    func manualRestoreWaitsForAnAutomaticPass() async throws {
        let h = try Harness(mode: .shadow)
        await h.desktop.scanLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        await h.desktop.scanLatch.waitForArrival()  // автоматический проход опрашивает окна
        let manual = Task { await h.coordinator.restoreNow(dryRun: false) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.events(of: "window.restore_busy").isEmpty, "«Вернуть» ждёт, а не отказывает")
        await h.desktop.scanLatch.open()
        let report = await manual.value
        #expect(report.outcome == .applied && report.moved == 3, "\(report)")
        #expect(h.events(of: "window.shadow").count == 1, "автоматический проход дошёл до конца (режим тени — только план)")
        for window in arranged { #expect(near(try #require(h.desktop.frame(window.handle.token)), window.frame)) }
    }

    @Test("Во время отмены и другого «Вернуть» — по-прежнему «возврат уже идёт»: ждать там нечего")
    func manualRestoreStillBusyDuringUndo() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        await h.desktop.moveLatch.close()
        let undo = Task { await h.coordinator.undoLastRestore() }
        await h.desktop.moveLatch.waitForArrival()  // отмена двигает первое окно
        #expect(await h.coordinator.restoreNow(dryRun: false).outcome == .busy)
        await h.desktop.moveLatch.open()
        #expect(await undo.value.outcome == .undone)

        await h.desktop.moveLatch.close()
        let first = Task { await h.coordinator.restoreNow(dryRun: false) }
        await h.desktop.moveLatch.waitForArrival()
        #expect(await h.coordinator.restoreNow(dryRun: false).outcome == .busy, "«Вернуть» во время «Вернуть»")
        await h.desktop.moveLatch.open()
        #expect(await first.value.outcome == .applied)
    }

    @Test("Сухой прогон по кнопке не стирает «владелец сдвинул»: следующий проход эпохи по-прежнему не трогает его окно")
    func manualDryRunKeepsOwnerOverrides() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        h.desktop.setFrame(2, Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 900, height: 700))
        h.desktop.setDragIdle(0.5)
        await h.advance(.seconds(3))
        #expect(h.events(of: "window.owner_override").count == 1)
        _ = await h.coordinator.restoreNow(dryRun: true)
        await h.verify(1)  // тот же набор подтверждён снова — автоматический проход той же эпохи
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 1)
    }

    @Test("Итог перемещения, застигнутого сменой фазы экранов, не попадает в выученные размеры")
    func interruptedMoveDoesNotTeachMinimumSize() async throws {
        let h = try smallRecordsHarness()
        await h.desktop.moveLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        await h.desktop.moveLatch.waitForArrival()
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await h.desktop.moveLatch.open()  // перемещение дошло до конца и «упёрлось» в минимум, но фаза уже другая
        await h.coordinator.waitForIdle()
        #expect(h.savedDocument().minimumSizes.isEmpty)
    }

    @Test("Окно, вернувшееся на прежнее место, вернула система: владельцем оно не считается даже при перетаскивании другого окна")
    func windowBackAtItsOriginalPlaceIsNotAnOwnerMove() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        h.desktop.setFrame(1, dumped[0].frame)  // macOS вернула окно в свалку
        h.desktop.setDragIdle(0.5)  // а владелец в это время тащит какое-то другое окно
        await h.advance(.seconds(3))
        #expect(h.events(of: "window.owner_override").isEmpty)
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 1 }.count == 2, "окно возвращено повторно")
    }

    @Test("Отмена не действует после смены набора экранов: журнал записан в координатах другого набора")
    func undoDoesNotSurviveDisplayChanges() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        let whileUnstable = await h.coordinator.undoLastRestore()
        #expect(whileUnstable.outcome == .displaysNotVerified)
        await h.verify(2)
        let afterNewEpoch = await h.coordinator.undoLastRestore()
        #expect(afterNewEpoch.outcome == .nothingToUndo)
        #expect(h.desktop.moveCalls.count == 3, "ни одно окно не тронуто отменой")

        let degraded = try Harness(mode: .active)
        await degraded.verify()
        await degraded.coordinator.handle(phase: .degraded(reason: "x"))
        let report = await degraded.coordinator.undoLastRestore()
        #expect(report.outcome == .displaysNotVerified)
    }

    @Test("Отмена не повторяется сама: после отмены тот же набор подтверждён снова — отменённые окна не возвращаются")
    func undoneWindowsAreNotRestoredAgain() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        let report = await h.coordinator.undoLastRestore()
        #expect(report.restored == 3)
        await h.verify(1)  // тот же набор подтверждён снова: автоматический проход той же эпохи
        #expect(h.desktop.moveCalls.count == 3 + 3, "три применения и три отмены, повторного применения нет")
        for window in dumped { #expect(h.desktop.frame(window.handle.token) == window.frame) }
    }

    @Test("Зависшее перемещение не держит проход вечно: по потолку исход «не отвечает», проход заканчивается")
    func hungMoveHitsTheDeadline() async throws {
        let record = Fixture.record(Scenario.app, title: "Один", slot: Fixture.left, frame: Fixture.frame(on: Fixture.left, x: 100, y: 100, width: 800, height: 600))
        let window = Fixture.live(1, Scenario.app, title: "Один", frame: CGRect(x: 40, y: 60, width: 800, height: 600), pid: 501)
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: [record]), windows: [window])
        await h.verify()
        await h.desktop.moveLatch.close()
        let restore = Task { await h.coordinator.restoreNow(dryRun: false) }
        await h.desktop.moveLatch.waitForArrival()
        await h.clock.advance(by: .seconds(10))  // потолок на одно перемещение
        let report = await restore.value
        #expect(report.outcome == .applied && report.unresponsive == 1 && report.moved == 0)
        await h.coordinator.waitForIdle()
        await h.desktop.moveLatch.open()  // зависшая работа в конце концов завершается — её результат уже не нужен
    }

    @Test("Перемещение, брошенное по потолку времени, отменяется: очнувшись, приложение не допишет положение после конца прохода")
    func abandonedMoveIsCancelled() async throws {
        let record = Fixture.record(Scenario.app, title: "Один", slot: Fixture.left, frame: Fixture.frame(on: Fixture.left, x: 100, y: 100, width: 800, height: 600))
        let stuck = CGRect(x: 40, y: 60, width: 800, height: 600)
        let window = Fixture.live(1, Scenario.app, title: "Один", frame: stuck, pid: 501)
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: [record]), windows: [window])
        h.desktop.setStopsWhenCancelled(true)  // как настоящий перемещатель: застигнутое отменой перемещение ничего не пишет
        await h.verify()
        await h.desktop.moveLatch.close()
        let restore = Task { await h.coordinator.restoreNow(dryRun: false) }
        await h.desktop.moveLatch.waitForArrival()
        await h.clock.advance(by: .seconds(10))  // потолок на одно перемещение
        let report = await restore.value
        #expect(report.unresponsive == 1 && report.moved == 0)
        await h.coordinator.waitForIdle()

        await h.desktop.moveLatch.open()  // приложение очнулось уже после конца прохода
        await h.desktop.waitForFinishedMoves(1)
        #expect(h.desktop.finishedMoves == 1)
        #expect(h.desktop.cancelledMoves == 1, "брошенное перемещение узнало об отмене")
        #expect(h.desktop.frame(1) == stuck, "положение не дописано после конца прохода")
    }

    @Test("Приложение не отвечало, потом ожило: отложенная запись возвращается сама через 35 с (после его паузы в 30 с), без всяких событий")
    func unresponsiveAppIsRetriedByTimer() async throws {
        let h = try Harness(mode: .active)
        h.desktop.setUnresponsive(Scenario.app, true)
        await h.verify()
        #expect(h.desktop.moveCalls.isEmpty)
        #expect(await h.coordinator.status().pendingCount == 3)
        h.desktop.setUnresponsive(Scenario.app, false)
        await h.advance(.seconds(34))
        #expect(h.desktop.moveCalls.isEmpty, "рано")
        await h.advance(.seconds(1))
        #expect(h.desktop.moveCalls.count == 3)
        #expect(await h.coordinator.status().pendingCount == 0)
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

    @Test("Итог прохода называет невернувшиеся окна по одному: отказ приложения, свёрнутое, программа закрыта; вернувшиеся и «уже на месте» — нет; в журнале — только числа")
    func reportNamesMissedWindows() async throws {
        // Три окна заметок сгребены на ноутбук: первое откажется двигаться, второе свёрнуто; четвёртая запись — программы, которая закрыта.
        var windows = dumped
        windows[1].isMinimized = true
        let closedApp = "com.example.closed"
        var records = Scenario.records()
        let closed = Fixture.record(closedApp, title: "Закрыто", slot: Fixture.left, frame: Fixture.frame(on: Fixture.left, x: 50, y: 50, width: 400, height: 300))
        records.append(closed)
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: records), windows: windows)
        h.desktop.setRefusing(1, true)
        await h.verify()
        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.outcome == .applied && report.moved == 1 && report.refused == 1, "\(report)")
        let missed = report.missed
        #expect(missed.count == 3, "\(missed)")
        #expect(missed.first { $0.recordID == records[0].id } == MissedRecord(recordID: records[0].id, bundleID: Scenario.app, reason: .move(.refused)))
        #expect(missed.first { $0.recordID == records[1].id } == MissedRecord(recordID: records[1].id, bundleID: Scenario.app, reason: .skipped(.minimized)))
        #expect(missed.first { $0.recordID == closed.id } == MissedRecord(recordID: closed.id, bundleID: closedApp, reason: .pending(.appNotRunning)))
        #expect(!missed.contains { $0.recordID == records[2].id }, "вернувшееся окно — не в списке")
        #expect(report.failedMoves == [FailedMove(recordID: records[0].id, bundleID: Scenario.app, outcome: .refused)])

        let again = await h.coordinator.restoreNow(dryRun: true)
        #expect(!again.missed.contains { $0.recordID == records[2].id }, "стоящее на месте («уже на месте») — не «не вернулось»")
        #expect(again.missed.contains { $0.reason == .pending(.appNotRunning) }, "сухой прогон называет те же отложенные")
        // Журнал — только числа: идентификаторов приложений невернувшихся окон в нём нет.
        let journal = h.events.events.map { "\($0.kind) \($0.fields)" }.joined(separator: "\n")
        #expect(!journal.contains(closedApp) && !journal.contains(Scenario.app), "\(journal)")
    }

    @Test("Пропуски «уже на месте» и «владелец сдвинул сам» окно не оставляют; свёрнутое, во весь экран и исчерпанные попытки — оставляют")
    func skipReasonsThatLeaveWindowsBehind() {
        #expect(PlanSkipReason.allCases.filter(\.leavesWindowBehind) == [.minimized, .fullScreen, .attemptLimit])
    }

    /// Записи просят окна меньше минимума приложения (300×200), а сами окна сейчас больше (800×600 и больше).
    private func smallRecordsHarness(minimum: CGSize? = CGSize(width: 500, height: 400)) throws -> Harness {
        let small = Scenario.arranged().map { window -> WindowRecord in
            let slot = SlotLookup.slot(containingCenterOf: window.frame, in: Fixture.slotBounds())!
            let frame = CGRect(x: window.frame.minX, y: window.frame.minY, width: 300, height: 200)
            return Fixture.record(Scenario.app, title: window.title, ordinal: window.ordinal, slot: slot, frame: frame)
        }
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: small))
        if let minimum { h.desktop.setMinimumSize(Scenario.app, minimum) }
        return h
    }

    @Test("Приложение держит минимальный размер: результат «ограничено», минимум запоминается, сохраняется и учитывается в плане")
    func learnsMinimumSize() async throws {
        let h = try smallRecordsHarness()
        await h.verify()
        let restore = try #require(h.events(of: "window.restore").first)
        #expect(restore.fields["clamped"] == .int(3) && restore.fields["moved"] == .int(0))
        let learned = try #require(h.savedDocument().minimumSizes[Scenario.app])
        #expect(learned == CGSize(width: 500, height: 400))
        // Окна снова свалены (большие): новый план уже просит не меньше выученного минимума.
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        let plan = try #require(await h.coordinator.restoreNow(dryRun: true).plan)
        #expect(plan.moves.count == 3)
        for move in plan.moves {
            #expect(move.to.width >= 500 - 0.001 && move.to.height >= 400 - 0.001)
            #expect(move.wasClamped)
        }
    }

    @Test("Шаг строк в терминале или запоздалая подгонка размера (итог на несколько пунктов больше запроса) минимумом не считаются")
    func quantizationIsNotLearnedAsMinimum() async throws {
        // Запись просит высоту 1200, терминал округляет её вверх до 1214.
        let record = Fixture.record("com.example.terminal", title: "Терминал", slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 100, y: 0, width: 900, height: 1200))
        let window = Fixture.live(5, "com.example.terminal", title: "Терминал", frame: CGRect(x: 40, y: 60, width: 900, height: 1300), pid: 600)
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: [record]), windows: [window])
        h.desktop.setMinimumSize("com.example.terminal", CGSize(width: 0, height: 1214))
        await h.verify()
        let restore = try #require(h.events(of: "window.restore").first)
        #expect(restore.fields["clamped"] == .int(1))
        #expect(h.savedDocument().minimumSizes["com.example.terminal"] == nil, "14 пт сверху запроса — не минимум приложения")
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
        #expect(h.desktop.moveCalls.count == 3 + 2, "три применения и две отмены (окно владельца пропущено)")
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
