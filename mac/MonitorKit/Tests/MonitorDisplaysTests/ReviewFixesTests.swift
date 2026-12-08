import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// Правки по замечаниям независимой проверки слоя экранов (20.10.2026): каждый сценарий падает на прежнем коде.
// Главное правило: при выключенном автовосстановлении раскладка пишется только по нажатию владельца и только в тот же цикл.

@Suite("Слой экранов: режим тени, сон, переключатель, проверка записи", .timeLimit(.hangGuard(minutes: 2)))
struct ReviewFixesTests {
    /// Двигает часы, пока `body` не вернётся; на указанных шагах (по полсекунды) выполняет вмешательство «системы».
    private func drive<T: Sendable>(
        _ h: Harness, intervene: [Int: @Sendable () -> Void] = [:], _ body: @escaping @Sendable () async -> T
    ) async -> T {
        let done = Locked(false)
        let task = Task { () -> T in
            let value = await body()
            done.withLock { $0 = true }
            return value
        }
        var step = 0
        while !done.withLock({ $0 }) && step < 600 {
            await h.settle()
            intervene[step]?()
            await h.clock.advance(by: .milliseconds(500))
            step += 1
        }
        return await task.value
    }

    // MARK: «Применить сейчас» и режим тени

    @Test("Просьба «применить сейчас» не переживает сон: после пробуждения экраны сами не записываются (режим тени остаётся тенью)")
    func forcedRequestDoesNotSurviveSleep() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        await h.coordinator.applyNow()
        await h.settle()
        await h.hint(.power(.screensSleep))
        await h.hint(.power(.screensWake))
        await h.drive(15)
        #expect(h.world.commitAttempts == 0, "владелец нажимал ДО сна; новой просьбы не было")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Срок ожидания вышел: просьба снята вместе с ответом «не дождалась», цикл доходит до конца, но ничего не записывает")
    func timeoutWithdrawsRequest() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        let status = await drive(h) { await h.coordinator.applyNowAndWait(timeout: .seconds(1)) }
        #expect(status == .failed(.mismatch("не дождалась ответа")), "\(status)")
        await h.drive(15)
        #expect(h.world.commitAttempts == 0, "окно сказало «не дождалась», значит, записи потом быть не должно")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Просьба, дожившая до проверки записи, в неё не переносится: ожидающий получает отказ, после проверки ничего не пишется")
    func requestDoesNotCarryIntoWriteCheck() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        let waiter = Task { await h.coordinator.applyNowAndWait() }
        await h.settle()
        #expect(await h.coordinator.currentState.forceApply, "просьба зарегистрирована до паузы: тест проверяет именно её снятие")
        await h.coordinator.beginCheckPause()
        await h.drive(100)  // при поломке не зависнуть: через 90 с ожидающий всё равно получил бы «не дождалась»
        let status = await waiter.value
        #expect(status == .failed(.precondition("идёт проверка записи")), "\(status)")
        await h.coordinator.endCheckPause()
        await h.drive(12)
        #expect(h.world.commitAttempts == 0)
    }

    // MARK: Переключатель «Автовосстановление»

    @Test("Включили автовосстановление во время проверки записи: выбор не теряется, после проверки экраны возвращаются")
    func autoApplyEnabledDuringCheck() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        await h.coordinator.beginCheckPause()
        try await h.coordinator.setAutoApply(true)
        await h.coordinator.endCheckPause()
        await h.drive(12)
        #expect(h.world.commits.count == 1, "переключатель включён — набор после проверки возвращён")
        #expect(DisplayDiff.compare(snapshot: h.world.current, profile: Fixture.profile()).isEmpty)
    }

    @Test("Выключили автовосстановление во время проверки записи: после неё слой в тени и ничего не записывает")
    func autoApplyDisabledDuringCheck() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: true)
        await h.start()
        await h.drive(8)
        await h.coordinator.beginCheckPause()
        try await h.coordinator.setAutoApply(false)
        h.world.set(Fixture.swappedSet(), main: 1)
        await h.coordinator.endCheckPause()
        await h.drive(12)
        #expect(h.world.commitAttempts == 0, "владелец выключил переключатель — слой не должен двигать экраны")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Файл раскладок записан более новой версией: даже с «autoApply: true» в нём экраны не записываются (по чужой схеме не применяем)")
    func readOnlyDocumentNeverAutoApplies() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: true, schemaVersion: LayoutDocument.currentSchema + 1)
        await h.start()
        await h.drive(10)
        #expect(h.world.commitAttempts == 0)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Выключили автовосстановление между записью и проверкой: повторной записи нет (режим тени остаётся тенью)")
    func retryDoesNotOutliveSwitchOff() async throws {
        let swapped = Fixture.swappedSet()
        let h = try Harness(displays: swapped, autoApply: true)
        h.world.macOSRevertsAfterCommit(to: swapped, times: 10)  // система вернёт своё: проверка увидит расхождение
        await h.start()
        await h.reconfigure()
        var steps = 0
        while h.world.commitAttempts == 0 && steps < 80 {
            await h.drive(0.25)
            steps += 1
        }
        #expect(h.world.commitAttempts == 1, "первая запись ушла")
        try await h.coordinator.setAutoApply(false)  // до проверки через 1,5 с
        await h.drive(10)
        #expect(h.world.commitAttempts == 1, "повтора нет: переключатель выключен, просьбы «применить» не было")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Двое ждут «применить сейчас»: у первого вышел срок — просьба остаётся, пока ждёт второй; он получает итог, запись одна")
    func twoWaitersOneExpires() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        let both = await drive(h) {
            async let first = h.coordinator.applyNowAndWait(timeout: .seconds(1))
            async let second = h.coordinator.applyNowAndWait(timeout: .seconds(90))
            return await (first, second)
        }
        #expect(both.0 == .failed(.mismatch("не дождалась ответа")), "\(both.0)")
        #expect(both.1 == .applied(changed: 2), "\(both.1)")
        #expect(h.world.commits.count == 1)
    }

    @Test("Файл новой схемы пришёл событием «раскладки изменились»: автоприменение остаётся выключенным")
    func readOnlyDocumentChangedKeepsShadow() {
        var state = StabilizerState()
        state.phase = .watching
        state.autoApply = true
        let newer = LayoutDocument(
            schemaVersion: LayoutDocument.currentSchema + 1, assignments: Fixture.slots, profiles: [Fixture.profile()], autoApply: true)
        _ = Stabilizer.reduce(&state, .documentChanged(newer), now: .seconds(1), wall: Date())
        #expect(!state.autoApply, "по чужой схеме не применяем, даже если в файле стоит «включено»")
    }

    // MARK: Слой окон и отказ системы

    @Test("Включили автовосстановление в тени: слой окон узнаёт «неустойчиво» до записи и «подтверждено» после")
    func reevaluatedApplyFreezesWindowLayer() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        let before = h.phases.count
        try await h.coordinator.setAutoApply(true)
        await h.drive(8)
        let after = Array(h.phases.dropFirst(before))
        #expect(after.count == 2, "\(after)")
        guard case .unstable? = after.first, case .verified? = after.last else {
            Issue.record("ждали «неустойчиво», затем «подтверждено»: \(after)")
            return
        }
        #expect(h.world.commits.count == 1)
    }

    @Test("macOS вернула раскладку иначе, чем была до записи: после «не воюем» новых записей нет")
    func differentRevertDoesNotRestartWar() async throws {
        let swapped = Fixture.swappedSet()
        // Вернула не то положение, что было до нас (левая на 16, средняя на −2032): подпись набора другая.
        let other = [Fixture.builtin(), Fixture.left(origin: CGPoint(x: 16, y: -1280)), Fixture.middle(origin: CGPoint(x: -2032, y: -1280)), Fixture.right()]
        let h = try Harness(displays: swapped)
        h.world.macOSRevertsAfterCommit(to: other, times: 10)
        await h.start()
        await h.reconfigure()
        await h.drive(20)
        #expect(h.world.commits.count == 2, "применение и один повтор")
        #expect(h.statuses.last == DisplayLayerStatus.failed(.overriddenByMacOS))
        await h.drive(90)
        #expect(h.world.commits.count == 2, "слой после отказа сравнивает набор с тем, что видел при отказе, и новый цикл не начинает: \(h.world.commits.count)")
    }

    // MARK: Сколько экранов на месте

    @Test("Лишний экран (телевизор) не засчитывается: правой панели нет — «3 из 4», а не «4 из 4»")
    func foreignScreensDoNotCount() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.television()])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(10)
        let assembling = h.statuses.compactMap { status -> (Int, Int)? in
            if case .assembling(let have, let want, _) = status { (have, want) } else { nil }
        }
        #expect(!assembling.isEmpty && assembling.allSatisfy { $0 == (3, 4) }, "\(assembling)")
        await h.drive(45)
        #expect(h.statuses.last == DisplayLayerStatus.partial(have: 3, want: 4), "\(h.statuses.last as Any)")
    }

    // MARK: Чистый редуктор

    @Test("Цикл кончился отказом — следующий цикл начинает с первой попытки, а не с «третьей»")
    func attemptResetsWhenCycleEnds() {
        var state = StabilizerState()
        state.document = LayoutDocument(assignments: Fixture.slots, profiles: [Fixture.profile()])
        state.phase = .collecting
        state.attempt = 2
        let partial = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1)
        state.lastSignature = partial.signature
        _ = Stabilizer.reduce(&state, .probed(partial), now: .seconds(60), wall: Date())
        #expect(state.phase == .degraded)
        #expect(state.attempt == 0)
    }

    // MARK: Проверка записи

    @Test("Система вернула своё посреди выдержки: итог «не удержалась», а не «работает»; возврат не нужен")
    func systemRevertsDuringHold() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        let good = Fixture.good().displays
        let report = await drive(h, intervene: [10: { h.world.set(good, main: 1) }]) {
            await h.coordinator.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(20))
        }
        #expect(report.outcome == .lostDuringHold, "\(report.outcome)")
        #expect(h.world.commits.count == 1, "положения и так исходные — возвращать нечего")
    }

    @Test("Панель пересоздана посреди выдержки: итог «номера сменились», возврат идёт по имени")
    func panelRecreatedDuringHold() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        let recreated = [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right(id: 77, origin: CGPoint(x: 2056, y: -1397))]
        let report = await drive(h, intervene: [10: { h.world.set(recreated, main: 1) }]) {
            await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(20))
        }
        #expect(report.outcome == .notApplied("панель пересоздана во время выдержки: номера экранов сменились"), "\(report.outcome)")
        #expect(report.runtimeIDsChanged)
        #expect(h.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421), "возвращена на исходное место несмотря на новый номер")
    }

    @Test("Вторая проверка записи, начатая во время первой, отказывает сразу: экраны двигает только одна")
    func writeCheckIsNotReentrant() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        let reports = await drive(h) {
            async let first = h.coordinator.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(5))
            async let second = h.coordinator.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(5))
            return await [first, second]
        }
        let outcomes = reports.map(\.outcome)
        #expect(outcomes.contains(.works) && outcomes.contains(.failed(.precondition("проверка уже идёт"))), "\(outcomes)")
        #expect(h.world.commits.count == 2, "сдвиг и возврат — одна проверка")
    }

    @Test("Проверка отказала на этапе плана: слой окон не замораживается и стабилизатор не перезапускается")
    func planningRefusalFreezesNothing() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], autoApply: false)
        await h.start()
        await h.drive(50)
        let phases = h.phases
        let statuses = h.statuses
        let report = await h.coordinator.runWriteCheck(.nudge("правая", dy: 24))
        await h.settle()
        #expect(report.outcome == .failed(.precondition("нет экрана «правая» среди активных")))
        #expect(h.phases == phases, "ни «неустойчиво», ни «подтверждено»: проверка и не начиналась")
        #expect(h.statuses == statuses, "набор заново не оценивался")
        #expect(h.log.kinds().contains("write_check.done"), "но итог в журнале есть")
    }

    @Test("В журнале проверки записи — короткие метки, а не описания значений Swift")
    func writeCheckLogUsesLabels() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        _ = await drive(h) { await h.coordinator.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(2)) }
        let start = try #require(h.log.events.first { $0.kind == "write_check.start" })
        #expect(start.fields["kind"] == .string("swap") && start.fields["slots"] == .string("левая,средняя"))
        let done = try #require(h.log.events.first { $0.kind == "write_check.done" })
        #expect(done.fields["outcome"] == .string("works"))

        h.world.failNextCommits(1)
        _ = await drive(h) { await h.coordinator.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(2)) }
        let failed = try #require(h.log.events.last { $0.kind == "write_check.done" })
        #expect(failed.fields["outcome"] == .string("failed") && failed.fields["failure"] == .string("cg"))
        #expect(failed.fields["step"] == .string("origin") && failed.fields["code"] == .int(1001))
        for event in h.log.events {
            for (key, value) in event.fields {
                if case .string(let text) = value { #expect(!text.contains("("), "\(event.kind).\(key) = \(text)") }
            }
        }
    }
}
