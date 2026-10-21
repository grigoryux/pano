import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: снимки профиля и условия", .timeLimit(.minutes(1)))
struct CoordinatorCaptureTests {
    private let arranged = Scenario.arranged()
    private let dumped = Scenario.dumped()

    /// Профиля нет, окна стоят «как надо»: первый доверенный снимок запишет их все.
    private func freshHarness(mode: WindowMode = .shadow) throws -> Harness {
        try Harness(mode: mode, document: nil, windows: arranged)
    }

    private func ticks(_ h: Harness, _ count: Int) async {
        for _ in 0..<count { await h.tickAfter(.seconds(2)) }
    }

    @Test("Снимок профиля начинается только когда открыты все условия: ровно на 30-й секунде бодрствования")
    func captureWaitsForTheGate() async throws {
        let h = try freshHarness()
        await h.verify()
        await ticks(h, 14)  // до 28 с: система бодрствует меньше 30 с
        #expect(h.desktop.scanCount == 0)
        #expect(await h.coordinator.status().capture != .open)
        await h.tickAfter()  // 30 с
        #expect(h.desktop.scanCount == 1)
        let profile = try #require(h.savedDocument().profile(for: "set-A"))
        #expect(profile.lastGood.count == 3)
        #expect(Set(profile.lastGood.map(\.placement.slot)) == [Fixture.left, Fixture.middle, Fixture.right])
        let capture = try #require(h.events(of: "window.capture").first)
        #expect(capture.fields["added"] == .int(3) && capture.fields["windows"] == .int(3))
        #expect(await h.coordinator.status().profileRecords == 3)
        // Сводка не менялась и опрос уже был — повторного опроса нет.
        await ticks(h, 10)
        #expect(h.desktop.scanCount == 1)
    }

    @Test("Пока набор экранов «нестабильный» или не подтверждён, ни снимков, ни опросов окон нет")
    func nothingIsCapturedWhileUnstable() async throws {
        let h = try freshHarness()
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await ticks(h, 50)
        #expect(h.desktop.scanCount == 0 && h.desktop.snapshotCount == 0)
        await h.coordinator.handle(phase: .degraded(reason: "macOS вернула свою раскладку"))
        await ticks(h, 50)
        #expect(h.desktop.scanCount == 0 && h.desktop.snapshotCount == 0)
        #expect(h.savedDocument().profiles.isEmpty)
    }

    @Test("Фаза «нестабильно» посреди опроса выбрасывает его результат: профиль не меняется")
    func unstableDuringScanDiscardsTheResult() async throws {
        let h = try freshHarness()
        await h.verify()
        await h.desktop.scanLatch.close()
        await ticks(h, 14)
        #expect(h.desktop.scanCount == 0)
        let pending = Task { await h.tickAfter() }  // 30 с: условия открыты, опрос начинается и встаёт у шлагбаума
        await h.desktop.scanLatch.waitForArrival()
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await h.desktop.scanLatch.open()
        await pending.value
        #expect(h.events(of: "window.capture_discarded").count == 1)
        #expect(h.events(of: "window.capture").isEmpty)
        #expect(h.savedDocument().profiles.isEmpty)
    }

    @Test("Окна сдвинулись за время опроса: опрос выбрасывается, профиль не меняется")
    func scanIsDiscardedWhenWindowsMovedDuringIt() async throws {
        let h = try freshHarness()
        await h.verify()
        await h.desktop.scanLatch.close()
        await ticks(h, 14)
        let pending = Task { await h.tickAfter() }  // 30 с: опрос начался и встал у шлагбаума
        await h.desktop.scanLatch.waitForArrival()
        // Пока опрос идёт, окно сдвинули (или система сгребла окна): сводка оконного сервера уже другая.
        h.desktop.setFrame(1, Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 800, height: 600))
        await h.desktop.scanLatch.open()
        await pending.value
        let discarded = h.events(of: "window.capture_discarded")
        #expect(discarded.count == 1 && discarded.first?.fields["why"] == .string("layout_changed"))
        #expect(h.savedDocument().profiles.isEmpty)
    }

    @Test("Обращения к Accessibility идут по одному: сохранение окон ждёт, пока кончится идущий опрос для снимка")
    func scansAreSerialized() async throws {
        let h = try freshHarness()
        await h.verify()
        await h.desktop.scanLatch.close()
        await ticks(h, 14)
        let tick = Task { await h.tickAfter() }  // опрос для снимка встал у шлагбаума
        await h.desktop.scanLatch.waitForArrival()
        let save = Task { await h.coordinator.saveNow(pinned: true) }
        for _ in 0..<100 { await Task.yield() }
        #expect(h.desktop.scanCount == 1, "второй опрос не начинается, пока идёт первый")
        await h.desktop.scanLatch.open()
        await tick.value
        let report = await save.value
        #expect(report.outcome == .saved && report.records == 3)
        #expect(h.desktop.scanCount == 2)
    }

    @Test("Неполный набор экранов не снимается, как бы долго он ни стоял")
    func incompleteSetIsNeverCaptured() async throws {
        let h = try freshHarness()
        await h.verify(1, complete: false)
        await ticks(h, 60)
        #expect(h.desktop.scanCount == 0)
        guard case .closed(let blocks) = await h.coordinator.status().capture else {
            Issue.record("затвор должен быть закрыт")
            return
        }
        #expect(blocks == [.displaysIncomplete])
    }

    @Test("Нет права Accessibility: ни снимков, ни восстановления; право подхватывается, когда его выдали")
    func permissionGatesEverything() async throws {
        let h = try Harness(mode: .shadow)
        h.desktop.setTrusted(false)
        await h.verify()
        #expect(h.events(of: "window.restore_skipped").first?.fields["reason"] == .string("no_permission"))
        await ticks(h, 20)
        #expect(h.desktop.scanCount == 0)
        let refused = await h.coordinator.restoreNow(dryRun: true)
        #expect(refused.outcome == .noPermission)
        #expect(await h.coordinator.status().permission == false)

        h.desktop.setTrusted(true)
        await h.tickAfter(.seconds(12))  // проверка права раз в 10 с, пока его нет
        #expect(await h.coordinator.status().permission)
        let report = await h.coordinator.restoreNow(dryRun: true)
        #expect(report.outcome == .dryRun && report.wouldMove == 3)
    }

    @Test("Признак схлопывания: три окна с трёх экранов на один за шаг запирают снимки на 120 с, профиль не портится")
    func collapseSignatureLocksCapture() async throws {
        let h = try freshHarness()
        await h.verify()
        await ticks(h, 15)  // 30 с: первый снимок
        #expect(h.desktop.scanCount == 1)
        let original = try #require(h.savedDocument().profile(for: "set-A")).lastGood

        // macOS сгребла окна на ноутбук за один шаг.
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        await h.tickAfter()  // 32 с
        let collapse = try #require(h.events(of: "window.collapse").first)
        #expect(collapse.fields["windows"] == .int(3) && collapse.fields["from_displays"] == .int(3))
        guard case .closed(let blocks) = await h.coordinator.status().capture else {
            Issue.record("затвор должен быть закрыт")
            return
        }
        #expect(blocks.contains(.collapseLocked))

        // Запрет действует до 152 с: ни одного опроса.
        await ticks(h, 59)  // до 150 с
        #expect(h.desktop.scanCount == 1)
        await h.tickAfter()  // 152 с: условия открылись, первый опрос лишь запоминает места
        #expect(h.desktop.scanCount == 2)
        let afterLock = try #require(h.savedDocument().profile(for: "set-A")).lastGood
        #expect(afterLock.map(\.placement) == original.map(\.placement), "свалка окон не попала в профиль")

        // А вот то, что владелец двигает уже при открытых условиях, записывается.
        h.desktop.setFrame(1, Fixture.frame(on: Fixture.laptop, x: 500, y: 300, width: 800, height: 600))
        for _ in 0..<5 { await h.tickAfter() }
        #expect(h.desktop.scanCount == 3)
        let updated = try #require(h.savedDocument().profile(for: "set-A")).lastGood
        #expect(updated.first { $0.title == "Один" }?.placement.slot == Fixture.laptop)
        #expect(updated.first { $0.title == "Два" }?.placement == original.first { $0.title == "Два" }?.placement)
    }

    @Test("Снимок, сделанный сразу после переподключения, профиль не отравляет (окна ещё свалены)")
    func snapshotRightAfterReconnectDoesNotPoisonTheProfile() async throws {
        let h = try freshHarness()
        await h.verify()
        await ticks(h, 15)  // 30 с: хороший снимок
        let original = try #require(h.savedDocument().profile(for: "set-A")).lastGood

        // 40 с: кабель выдернули, система свалила окна на ноутбук; слой экранов успел сказать «нестабильно».
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        for window in dumped { h.desktop.setFrame(window.handle.token, window.frame) }
        await ticks(h, 5)
        // Экраны вернулись, набор полон. В режиме тени окна остаются свалены.
        await h.verify(2)
        await ticks(h, 60)
        #expect(h.desktop.moveCalls.isEmpty)
        let afterwards = try #require(h.savedDocument().profile(for: "set-A")).lastGood
        #expect(afterwards.map(\.placement) == original.map(\.placement))
        #expect(afterwards.map(\.id) == original.map(\.id))
    }

    @Test("Сон: снимки замораживаются, а после пробуждения возобновляются только через 30 с")
    func sleepFreezesCapture() async throws {
        let h = try freshHarness()
        await h.verify()
        await ticks(h, 15)
        #expect(h.events(of: "window.capture").count == 1)
        await h.coordinator.handle(trigger: .willSleep)
        await h.advance(.seconds(60))
        await h.tickAfter()
        #expect(h.events(of: "window.capture").count == 1)
        guard case .closed(let blocks) = await h.coordinator.status().capture else {
            Issue.record("во сне затвор закрыт")
            return
        }
        #expect(blocks == [.asleep])
        await h.coordinator.handle(trigger: .wake)
        // Экраны подтвердятся заново после пробуждения.
        await h.verify(2)
        await ticks(h, 12)  // 24 с после пробуждения
        #expect(h.events(of: "window.capture").count == 1)
        await ticks(h, 4)  // 32 с после пробуждения
        #expect(h.events(of: "window.capture").count == 2)
    }

    @Test("Файл профилей более новой версии не перезаписывается, сохранить окна нельзя")
    func readOnlyStoreIsNeverWritten() async throws {
        let foreign = #"{"schemaVersion":3,"profiles":{},"extra":[1,2,3]}"#
        let h = try Harness(mode: .shadow, document: nil, windows: arranged, rawStoreContents: foreign)
        #expect(await h.coordinator.status().storeReadOnly)
        #expect(h.events(of: "window.store").first?.fields["state"] == .string("newer_schema"))
        await h.verify()
        await ticks(h, 15)
        #expect(h.desktop.scanCount == 1, "в памяти снимки идут")
        #expect(await h.coordinator.status().profileRecords == 3)
        let save = await h.coordinator.saveNow(pinned: true)
        #expect(save.outcome == .readOnlyStore)
        #expect(try String(contentsOf: h.storeURL, encoding: .utf8) == foreign, "файл остался как был")
        #expect(h.events(of: "window.store_readonly").count >= 1)
    }

    @Test("Битый файл профилей при запуске: работа с пустым, событие в журнале, файл отложен")
    func corruptStoreAtStart() async throws {
        let h = try Harness(mode: .shadow, document: nil, windows: arranged, rawStoreContents: "{ не json")
        #expect(h.events(of: "window.store").first?.fields["state"] == .string("corrupt"))
        #expect(await h.coordinator.status().profileRecords == 0)
        await h.verify()
        await ticks(h, 15)
        #expect(h.savedDocument().profile(for: "set-A")?.lastGood.count == 3, "новая запись легла на чистое место")
    }

    @Test("Раскладку подтвердить не удалось (degraded): восстановления нет, снимков нет, кнопка отвечает отказом")
    func degradedPhaseFreezesEverything() async throws {
        let h = try Harness(mode: .active)
        await h.coordinator.handle(phase: .degraded(reason: "macOS вернула свою раскладку"))
        await h.coordinator.drain()
        await ticks(h, 40)
        #expect(h.desktop.moveCalls.isEmpty && h.desktop.scanCount == 0 && h.desktop.snapshotCount == 0)
        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.outcome == .displaysNotVerified)
        let status = await h.coordinator.status()
        #expect(status.epoch == nil)
        guard case .closed(let blocks) = status.capture else {
            Issue.record("затвор должен быть закрыт")
            return
        }
        #expect(blocks.contains(.displaysDegraded))
        #expect(h.events(of: "window.freeze").first?.fields["reason"] == .string("degraded"))
    }

    @Test("Список отложенных относится к одному набору экранов: «нестабильно» его очищает")
    func pendingListIsClearedWhenDisplaysChange() async throws {
        let record = Fixture.record("com.example.closed", title: "Закрытое", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500))
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: Scenario.records() + [record]))
        await h.verify()
        #expect(await h.coordinator.status().pendingCount == 1)
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        #expect(await h.coordinator.status().pendingCount == 0)
    }

    @Test("Неполный набор экранов с известным профилем восстанавливается, а снимается только полный")
    func incompleteSetIsRestoredButNotCaptured() async throws {
        let h = try Harness(mode: .active)
        await h.verify(1, complete: false)
        #expect(h.desktop.moveCalls.count == 3, "профиль этого набора есть — окна возвращаются")
        await ticks(h, 60)
        #expect(h.events(of: "window.capture").isEmpty)
    }

    @Test("Немедленное обновление «последнего хорошего» разрешено только при открытых условиях")
    func saveNowUnpinnedRespectsTheGate() async throws {
        let h = try freshHarness()
        await h.verify()
        let early = await h.coordinator.saveNow(pinned: false)
        guard case .captureClosed(let blocks) = early.outcome else {
            Issue.record("до 30 с условия закрыты, получено \(early.outcome)")
            return
        }
        #expect(blocks.contains(.awakeSettling))
        await h.advance(.seconds(31))
        let later = await h.coordinator.saveNow(pinned: false)
        #expect(later.outcome == .saved && later.records == 3)
        #expect(h.savedDocument().profile(for: "set-A")?.lastGood.count == 3)
    }

    // MARK: Журнал и статус

    @Test("В журнале нет ни заголовков окон, ни имён приложений: только числа и метки")
    func logContainsNoTitlesOrAppNames() async throws {
        let secretApp = "com.secret.confidentialapp"
        let secretTitle = "СЕКРЕТНЫЙ-ДОКУМЕНТ-777"
        let record = Fixture.record(secretApp, title: secretTitle, slot: Fixture.middle, frame: Fixture.frame(on: Fixture.middle, x: 100, y: 100, width: 800, height: 600))
        let window = Fixture.live(5, secretApp, title: secretTitle, frame: CGRect(x: 50, y: 50, width: 800, height: 600), pid: 777)
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: [record]), windows: [window])
        await h.verify()
        _ = await h.coordinator.saveNow(pinned: true)
        _ = await h.coordinator.restoreNow(dryRun: true)
        _ = await h.coordinator.undoLastRestore()
        let ghosts = await h.coordinator.ghosts()
        if let first = ghosts.first, let id = UUID(uuidString: first.id) {
            _ = await h.coordinator.movePlacement(recordID: id, slot: Fixture.left, frac: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4))
        }
        await ticks(h, 20)
        _ = await h.coordinator.deleteProfile(fingerprint: "set-A")
        #expect(!h.events.events.isEmpty)
        #expect(h.events(of: "window.placement_moved").count == 1 && h.events(of: "window.profile_deleted").count == 1)
        let encoder = JSONLEventLog.encoder()
        let text = h.events.events.map { String(decoding: (try? encoder.encode($0)) ?? Data(), as: UTF8.self) }.joined(separator: "\n")
        #expect(!text.contains("СЕКРЕТ"), "заголовок окна попал в журнал")
        #expect(!text.lowercased().contains("secret"), "имя приложения попало в журнал")
        #expect(h.events.events.allSatisfy { $0.kind.hasPrefix("window.") })
    }

    @Test("Поток статусов отдаёт текущее состояние: режим, эпоху, затвор, число отложенных")
    func statusStreamReportsCounts() async throws {
        let h = try Harness(mode: .shadow)
        var iterator = h.coordinator.statuses.makeAsyncIterator()
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        let frozenStatus = await iterator.next()
        let frozen = try #require(frozenStatus)
        #expect(frozen.epoch == nil && frozen.mode == .shadow)
        guard case .closed(let blocks) = frozen.capture else {
            Issue.record("при нестабильных экранах затвор закрыт")
            return
        }
        #expect(blocks.contains(.displaysUnstable))
        await h.verify()
        await h.coordinator.setMode(.active)
        let verifiedStatus = await iterator.next()
        let verified = try #require(verifiedStatus)
        #expect(verified.epoch == 1)
        let status = await h.coordinator.status()
        #expect(status.mode == .active && status.profileRecords == 3 && status.hasPinned == false && status.pendingCount == 0)
    }

    @Test("Цикл run: фазы и события из потоков доходят до координатора, поток закрывается после окончания входов")
    func runLoopConsumesStreams() async throws {
        let h = try Harness(mode: .shadow)
        let (phases, phaseSink) = AsyncStream<DisplayPhase>.makeStream()
        let (triggers, triggerSink) = AsyncStream<WindowTrigger>.makeStream()
        let runner = Task { await h.coordinator.run(phases: phases, triggers: triggers) }
        phaseSink.yield(.unstable(since: Harness.startDate))
        phaseSink.yield(.verified(Fixture.epoch(1)))
        triggerSink.yield(.activeSpaceChanged)
        for await status in h.coordinator.statuses where status.epoch == 1 { break }
        await h.coordinator.drain()
        phaseSink.finish()
        triggerSink.finish()
        await runner.value
        #expect(h.events(of: "window.freeze").count == 1)
        #expect(h.events(of: "window.shadow").count == 1)
        #expect(h.desktop.moveCalls.isEmpty)
    }
}
