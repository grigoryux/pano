import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: призраки для холста и ход возврата", .timeLimit(.minutes(1)))
struct CoordinatorGhostTests {
    private let arranged = Scenario.arranged()
    private let dumped = Scenario.dumped()

    /// Настройки, при которых возврат после подтверждения набора сам не стартует (долгая пауза на ручных часах): плана ещё нет.
    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    private func savedRecords(_ h: Harness, _ fingerprint: String = "set-A") throws -> [WindowRecord] {
        try #require(h.savedDocument().profile(for: fingerprint)).activeRecords
    }

    // MARK: Что в призраках

    @Test("Пока набор экранов не подтверждён, призраков нет; пока плана не было — записи есть, но все «ждут»")
    func ghostsBeforeAnyPlan() async throws {
        let h = try Harness(mode: .shadow, settings: slowStart())
        let early = await h.coordinator.ghosts()
        #expect(early.isEmpty, "набор экранов ещё не подтверждён")
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        let ghosts = await h.coordinator.ghosts()
        let records = try savedRecords(h)
        #expect(ghosts.map(\.id) == records.map { $0.id.uuidString })
        #expect(ghosts.map(\.slot) == records.map(\.placement.slot))
        #expect(ghosts.map(\.frac) == records.map(\.placement.frac), "доли экрана — как записаны")
        #expect(ghosts.allSatisfy { $0.state == .waiting && !$0.isPinned })
    }

    @Test("После плана (даже в режиме тени) окна, которые придётся сдвинуть, — «сдвинет»")
    func ghostsFollowThePlan() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.count == 3 && ghosts.allSatisfy { $0.state == .willMove })
    }

    @Test("«На месте», «сдвинет», «ждёт» вперемешку: окно уже стоит, окно сгребено, приложение не запущено")
    func mixedStates() async throws {
        let late = Fixture.record("com.example.late", title: "Позже", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500))
        var windows = dumped
        windows[0] = arranged[0]  // первое окно стоит там, где записано
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: Scenario.records() + [late]), windows: windows)
        await h.verify()
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.map(\.state) == [.inPlace, .willMove, .willMove, .waiting])
    }

    @Test("Записи, которые план не сдвигает по иным причинам (свёрнуто, на весь экран), показываются как «ждёт»")
    func otherSkipReasonsWait() async throws {
        var windows = dumped
        windows[0].isMinimized = true
        windows[1].isFullScreen = true
        let h = try Harness(mode: .shadow, windows: windows)
        await h.verify()
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.map(\.state) == [.waiting, .waiting, .willMove])
    }

    @Test("После настоящего возврата призраки «на месте»; проверка через 3 с строит новый план и подтверждает это")
    func ghostsAfterApplying() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        let applied = await h.coordinator.ghosts()
        #expect(applied.map(\.state) == [.inPlace, .inPlace, .inPlace], "окна встали, куда просили")
        await h.advance(.seconds(3))
        let verified = await h.coordinator.ghosts()
        #expect(verified.map(\.state) == [.inPlace, .inPlace, .inPlace])
    }

    @Test("Окно, которое приложение не дало поставить точно (минимальный размер), «на месте» не объявляется до следующего плана")
    func clampedMoveIsNotInPlaceYet() async throws {
        let small = Scenario.arranged().map { window -> WindowRecord in
            let slot = SlotLookup.slot(containingCenterOf: window.frame, in: Fixture.slotBounds())!
            return Fixture.record(Scenario.app, title: window.title, ordinal: window.ordinal, slot: slot,
                                  frame: CGRect(x: window.frame.minX, y: window.frame.minY, width: 300, height: 200))
        }
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: small))
        h.desktop.setMinimumSize(Scenario.app, CGSize(width: 500, height: 400))
        await h.verify()
        let clamped = await h.coordinator.ghosts()
        #expect(clamped.allSatisfy { $0.state == .willMove }, "ограничено — окно не там, где записано")
        await h.advance(.seconds(3))  // новый план уже знает выученный минимум: окна там, где могли встать
        let settled = await h.coordinator.ghosts()
        #expect(settled.allSatisfy { $0.state == .inPlace })
    }

    @Test("После «Отменить» призраки возвращённых окон «ждут»: окна стоят на прежних местах и сами сюда уже не поедут")
    func ghostsAfterUndo() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        let report = await h.coordinator.undoLastRestore()
        #expect(report.restored == 3)
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.allSatisfy { $0.state == .waiting })
    }

    @Test("Призраки берутся из активного слоя: закреплённое важнее последнего хорошего; после снятия закрепления — последнее хорошее")
    func activeLayerDecidesTheGhosts() async throws {
        let lastGood = Scenario.records()
        let pinned = [Fixture.record(Scenario.app, title: "Один", ordinal: 0, slot: Fixture.middle, frame: Fixture.frame(on: Fixture.middle, x: 40, y: 80, width: 600, height: 400))]
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: lastGood, pinned: pinned))
        await h.verify()
        let pinnedGhosts = await h.coordinator.ghosts()
        #expect(pinnedGhosts.count == 1 && pinnedGhosts[0].isPinned && pinnedGhosts[0].id == pinned[0].id.uuidString)
        #expect(pinnedGhosts[0].slot == Fixture.middle && pinnedGhosts[0].frac == pinned[0].placement.frac)

        let cleared = await h.coordinator.clearPinned()
        #expect(cleared)
        let goodGhosts = await h.coordinator.ghosts()
        #expect(goodGhosts.map(\.id) == lastGood.map { $0.id.uuidString } && goodGhosts.allSatisfy { !$0.isPinned })
        #expect(goodGhosts.allSatisfy { $0.state == .waiting }, "план этих записей ещё не касался")
        #expect(await h.coordinator.ghostStateCount == 0, "памяти о записях закреплённого слоя, которого больше нет, не осталось")
    }

    @Test("У каждого призрака — идентификатор пакета приложения его записи (по нему окно берёт значок): из закреплённого слоя, после снятия закрепления — из последнего хорошего")
    func ghostsCarryTheBundleID() async throws {
        let mail = "com.example.mail", chat = "com.example.chat", notes = "com.example.notes"
        func record(_ bundleID: String, _ slot: SlotID) -> WindowRecord {
            Fixture.record(bundleID, title: bundleID, slot: slot, frame: Fixture.frame(on: slot, x: 40, y: 80, width: 600, height: 400))
        }
        let lastGood = [record(mail, Fixture.left), record(chat, Fixture.middle)]
        let pinned = [record(notes, Fixture.right)]
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: lastGood, pinned: pinned), windows: [])
        await h.verify()

        let pinnedGhosts = await h.coordinator.ghosts()
        #expect(pinnedGhosts.map(\.bundleID) == [notes], "слой закреплённого: приложение закреплённой записи")

        #expect(await h.coordinator.clearPinned())
        let goodGhosts = await h.coordinator.ghosts()
        // По номеру записи, а не по порядку: у каждого призрака приложение именно его записи.
        let expected = Dictionary(uniqueKeysWithValues: lastGood.map { ($0.id.uuidString, $0.bundleID) })
        let actual = Dictionary(uniqueKeysWithValues: goodGhosts.map { ($0.id, $0.bundleID) })
        #expect(actual == expected, "\(actual)")
        #expect(Set(goodGhosts.map(\.bundleID)).count == 2, "приложения разные: призраки не делят один идентификатор на всех")
    }

    @Test("Повтор отложенных охватывает часть записей: состояния остальных не теряются")
    func partialPlanKeepsTheOtherStates() async throws {
        let late = "com.example.late"
        let record = Fixture.record(late, title: "Позже", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500))
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: Scenario.records() + [record]))
        await h.verify()
        let first = await h.coordinator.ghosts()
        #expect(first.map(\.state) == [.inPlace, .inPlace, .inPlace, .waiting], "три окна возвращены, четвёртое приложение не запущено")

        h.desktop.add(Fixture.live(9, late, title: "Позже", frame: CGRect(x: 80, y: 80, width: 700, height: 500), pid: 900))
        await h.coordinator.handle(trigger: .appLaunched(bundleID: late))
        await h.advance(.milliseconds(1_500))  // повтор отложенной записи: план охватывает только её
        let second = await h.coordinator.ghosts()
        #expect(second.map(\.state) == [.inPlace, .inPlace, .inPlace, .inPlace])
        #expect(await h.coordinator.ghostStateCount == 4)
    }

    // MARK: Память о плане

    @Test("Память о плане не переживает смену набора экранов; повторное подтверждение той же эпохи её не сбрасывает")
    func planMemoryResetsWithTheEpoch() async throws {
        let h = try Harness(mode: .shadow, settings: slowStart())
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        _ = await h.coordinator.restoreNow(dryRun: true)
        let planned = await h.coordinator.ghosts()
        #expect(planned.allSatisfy { $0.state == .willMove })
        #expect(await h.coordinator.ghostStateCount == 3)

        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))  // та же эпоха ещё раз
        let same = await h.coordinator.ghosts()
        #expect(same.allSatisfy { $0.state == .willMove }, "план той же эпохи остаётся")

        // Новая эпоха сразу, без «нестабильно» между ними (недостающий экран пришёл позже): план прежней ей не годится.
        await h.coordinator.handle(phase: .verified(Fixture.epoch(2)))
        let next = await h.coordinator.ghosts()
        #expect(next.count == 3 && next.allSatisfy { $0.state == .waiting }, "в новой эпохе плана ещё не было")
        #expect(await h.coordinator.ghostStateCount == 0)

        _ = await h.coordinator.restoreNow(dryRun: true)
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        let unstable = await h.coordinator.ghosts()
        #expect(unstable.isEmpty)
        #expect(await h.coordinator.ghostStateCount == 0)

        await h.coordinator.handle(phase: .verified(Fixture.epoch(3)))
        _ = await h.coordinator.restoreNow(dryRun: true)
        await h.coordinator.handle(phase: .degraded(reason: "x"))
        #expect(await h.coordinator.ghostStateCount == 0)
    }

    @Test("Память о плане не растёт: пять проходов — по записи на запись; закрепление заменяет её записями нового слоя")
    func planMemoryDoesNotGrow() async throws {
        let h = try Harness(mode: .shadow, settings: slowStart())
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        for _ in 0..<5 { _ = await h.coordinator.restoreNow(dryRun: true) }
        #expect(await h.coordinator.ghostStateCount == 3)
        let save = await h.coordinator.saveNow(pinned: true)  // новые записи с новыми номерами
        #expect(save.outcome == .saved)
        #expect(await h.coordinator.ghostStateCount == 3, "записи закреплённого слоя вместо прежних, а не рядом с ними")
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.allSatisfy { $0.isPinned && $0.state == .inPlace }, "закреплено то, что стоит сейчас: окна на своих местах")
    }

    @Test("Призраки читают память: сто вызовов не делают ни опроса окон, ни сводки, ни перемещений")
    func ghostsAreCheap() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let scans = h.desktop.scanCount
        let snapshots = h.desktop.snapshotCount
        for _ in 0..<100 { _ = await h.coordinator.ghosts() }
        #expect(h.desktop.scanCount == scans && h.desktop.snapshotCount == snapshots && h.desktop.moveCalls.isEmpty)
    }

    @Test("Снимок профиля тоже обновляет призраков: окно, которое владелец поставил на место сам, становится «на месте» без возврата")
    func captureRefreshesTheGhosts() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let planned = await h.coordinator.ghosts()
        #expect(planned.allSatisfy { $0.state == .willMove })
        for _ in 0..<15 { await h.tickAfter() }  // 30 с: условия открылись, первый снимок запоминает места
        h.desktop.setFrame(1, arranged[0].frame)  // владелец поставил первое окно на место сам
        for _ in 0..<5 { await h.tickAfter() }  // сводка изменилась, 5 с покоя — новый снимок
        let refreshed = await h.coordinator.ghosts()
        #expect(refreshed.map(\.state) == [.inPlace, .willMove, .willMove])
        #expect(h.desktop.moveCalls.isEmpty)
    }

    // MARK: Ход возврата

    @Test("Во время возврата в статусе виден ход: 0 из 3, 1 из 3, 2 из 3; после возврата — ничего")
    func restoreProgressIsVisibleWhileMoving() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let before = await h.coordinator.status().restoring
        #expect(before == nil)
        let seen = Mutex<[RestoreProgress?]>([])
        let coordinator = h.coordinator
        h.desktop.setOnMove { _ in
            let progress = await coordinator.status().restoring
            seen.withLock { $0.append(progress) }
        }
        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.moved == 3)
        let observed = seen.withLock { $0 }
        #expect(observed == [RestoreProgress(done: 0, total: 3), RestoreProgress(done: 1, total: 3), RestoreProgress(done: 2, total: 3)])
        let after = await h.coordinator.status().restoring
        #expect(after == nil)
    }

    @Test("Ход возврата публикуется в потоке состояний при каждом перемещении")
    func restoreProgressIsPublishedAtEveryMove() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        final class Tap: @unchecked Sendable {
            var iterator: AsyncStream<WindowStatus>.AsyncIterator
            var seen: [RestoreProgress?] = []
            init(_ stream: AsyncStream<WindowStatus>) { iterator = stream.makeAsyncIterator() }
            /// Берёт ближайшее опубликованное состояние (в буфере — самое свежее).
            func take() async {
                if let status = await iterator.next() { seen.append(status.restoring) }
            }
        }
        let tap = Tap(h.coordinator.statuses)
        h.desktop.setOnMove { _ in await tap.take() }
        _ = await h.coordinator.restoreNow(dryRun: false)
        #expect(tap.seen == [RestoreProgress(done: 0, total: 3), RestoreProgress(done: 1, total: 3), RestoreProgress(done: 2, total: 3)])
    }

    @Test("Сухой прогон и возврат без перемещений хода не показывают; смена фазы посреди возврата сбрасывает ход сразу")
    func progressIsNotShownWithoutMovesAndIsDroppedOnPhaseChange() async throws {
        let h = try Harness(mode: .active, windows: arranged)
        await h.verify()
        _ = await h.coordinator.restoreNow(dryRun: true)
        let idle = await h.coordinator.status().restoring
        #expect(idle == nil)

        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        await h.desktop.moveLatch.close()
        let restore = Task { await h.coordinator.restoreNow(dryRun: false) }
        await h.desktop.moveLatch.waitForArrival()
        let running = await h.coordinator.status().restoring
        #expect(running == RestoreProgress(done: 0, total: 3))
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        let dropped = await h.coordinator.status().restoring
        #expect(dropped == nil, "экраны снова поплыли — возврат прерван")
        await h.desktop.moveLatch.open()
        _ = await restore.value
        await h.coordinator.waitForIdle()
        let finished = await h.coordinator.status().restoring
        #expect(finished == nil)
    }

    @Test("Система засыпает посреди возврата: ход возврата сбрасывается сразу")
    func progressIsDroppedWhenTheSystemFallsAsleep() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        await h.desktop.moveLatch.close()
        let restore = Task { await h.coordinator.restoreNow(dryRun: false) }
        await h.desktop.moveLatch.waitForArrival()
        let running = await h.coordinator.status().restoring
        #expect(running == RestoreProgress(done: 0, total: 3))
        await h.coordinator.handle(trigger: .willSleep)
        let dropped = await h.coordinator.status().restoring
        #expect(dropped == nil)
        await h.desktop.moveLatch.open()
        _ = await restore.value
        await h.coordinator.waitForIdle()
        let finished = await h.coordinator.status().restoring
        #expect(finished == nil)
    }

    @Test("Владелец сдвинул окно и вернул его на записанное место: план его не трогает, но призрак «на месте», а не «ждёт»")
    func ownerPutTheWindowBackOnTheRecord() async throws {
        let h = try Harness(mode: .active)
        await h.verify()  // три окна возвращены
        // Владелец тащит второе окно прочь; проверка через 3 с видит, что это он, и больше его не трогает.
        h.desktop.setFrame(2, Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 900, height: 700))
        h.desktop.setDragIdle(0.5)
        await h.advance(.seconds(3))
        let away = await h.coordinator.ghosts()
        #expect(away.map(\.state) == [.inPlace, .waiting, .inPlace], "окно ушло, и его не вернут")

        // Потом сам вернул на запись; следующий снимок профиля это видит.
        h.desktop.setFrame(2, arranged[1].frame)
        h.desktop.setDragIdle(1_000)
        for _ in 0..<20 { await h.tickAfter() }
        #expect(h.desktop.moveCalls.filter { $0.handle.token == 2 }.count == 1, "окно не двигали повторно")
        let back = await h.coordinator.ghosts()
        #expect(back.map(\.state) == [.inPlace, .inPlace, .inPlace])
    }
}
