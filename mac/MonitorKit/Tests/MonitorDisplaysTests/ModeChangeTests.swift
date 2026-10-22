import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// «Поставить разрешение» на подставном мире: только на подтверждённом наборе, раскладка записывается ДО применения (иначе «Возвращать
// само» вернуло бы прежнее), пока идёт смена — автоматика стоит, итог — по факту изменённого экрана, не принятое — откатывается, и всё
// это честно. Время — ручные часы; ожидания — с потолком настоящего времени (`RealTimeCeiling`), чтобы поломка не вешала гейт.

@Suite("Разрешение экрана: смена по выбору владельца", .timeLimit(.minutes(1)))
struct ModeChangeTests {
    private static let wall = Date(timeIntervalSince1970: 1_760_000_000)
    private let smaller = ModeFixture.spec(1920, 1200)

    /// Полный набор владельца, правая (номер 10) с настоящим каталогом, набор подтверждён.
    private func settled(autoApply: Bool, displays: [ObservedDisplay] = Fixture.good().displays, schemaVersion: Int = LayoutDocument.currentSchema) async throws -> Harness {
        let h = try Harness(displays: displays, autoApply: autoApply, schemaVersion: schemaVersion)
        h.world.setCatalog(ModeFixture.panelR, for: 10)
        h.world.setCatalog(ModeFixture.panelLM, for: 2)
        h.world.setCatalog(ModeFixture.builtin, for: 1)
        await h.start()
        await h.drive(8)
        return h
    }

    /// Смена идёт параллельно с ходом ручных часов; когда итог готов, часы останавливаются. Не дождались — провал по сроку, не зависание.
    private func change(_ h: Harness, _ slot: SlotID, to id: String) async -> ModeChangeReport {
        await h.run("смена разрешения \(slot) → \(id)", fallback: ModeChangeReport(slot: slot, outcome: .refused(.stopped))) {
            await h.coordinator.changeMode(of: slot, to: id)
        }
    }

    private func savedLayout(_ h: Harness, _ slot: SlotID) -> SlotLayout? {
        LayoutStore.peek(url: h.dir.file("layouts.json"))?.profiles.first?.layouts.first { $0.slot == slot }
    }

    private func display(_ h: Harness, named name: String) -> ObservedDisplay? {
        h.world.current.displays.first { $0.evidence.name == name }
    }

    // MARK: Удача

    @Test("Правая 2560×1600 → 1920×1200 в режиме тени: поставлено одной постоянной записью, раскладка набора запомнила режим и новое место")
    func appliesAndRemembers() async throws {
        let h = try await settled(autoApply: false)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied, "\(report.outcome)")
        #expect(report.from == ModeFixture.currentR && report.to == smaller && !report.rolledBack && report.wrote)
        let right = try #require(display(h, named: "TriFold-R"))
        #expect(right.mode == smaller && right.bounds == CGRect(x: 2056, y: -1021, width: 1920, height: 1200), "\(right.bounds)")
        #expect(h.world.commits.count == 1)
        let commit = try #require(h.world.commits.first)
        #expect(commit.modeSteps.map(\.to) == [smaller] && commit.option == .permanently)
        let saved = try #require(savedLayout(h, "правая"))
        #expect(saved.mode == smaller && saved.origin == CGPoint(x: 2056, y: -1021))
        #expect(savedLayout(h, "средняя")?.origin == CGPoint(x: 0, y: -1280), "соседи, которых не надо двигать, на месте")
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 1), "окно видит «применено», как после «Применить сейчас»: \(h.statuses.last as Any)")
    }

    @Test("Раскладка набора записана ДО применения: в момент записи в систему файл уже хранит новое разрешение")
    func layoutSavedBeforeCommit() async throws {
        let h = try await settled(autoApply: false)
        let atCommit = Locked<SlotLayout?>(nil)
        let file = h.dir.file("layouts.json")
        h.world.onCommit { _ in
            let layout = LayoutStore.peek(url: file)?.profiles.first?.layouts.first { $0.slot == "правая" }
            atCommit.withLock { if $0 == nil { $0 = layout } }
        }
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied, "\(report.outcome)")
        #expect(atCommit.withLock { $0 }?.mode == smaller, "в момент записи в файле: \(atCommit.withLock { $0 }.map { "\($0.mode)" } ?? "—")")
    }

    @Test("★ «Возвращать после сна» включено: после смены разрешения переподключение не возвращает прежнее")
    func autoRestoreKeepsNewMode() async throws {
        let h = try await settled(autoApply: true)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied, "\(report.outcome)")
        let commits = h.world.commits.count
        await h.reconfigure(10)
        await h.drive(15)
        #expect(h.world.commits.count == commits, "ни одной записи, возвращающей 2560×1600")
        #expect(display(h, named: "TriFold-R")?.mode == smaller)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
    }

    @Test("★ После перезапуска программы «Возвращать после сна» тоже не возвращает прежнее: новое разрешение в файле, а не только в памяти")
    func autoRestoreAfterRestartKeepsNewMode() async throws {
        let h = try await settled(autoApply: true)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied, "\(report.outcome)")
        let commits = h.world.commits.count
        await h.coordinator.stop()
        let store = LayoutStore(url: h.dir.file("layouts.json"), sink: h.log, now: { Self.wall })
        let restarted = DisplayCoordinator(
            probe: h.world, modes: h.world, applier: h.world, store: store, sink: h.log, clock: h.clock, wallTime: { Self.wall })
        await restarted.start()
        await h.drive(15)
        #expect(h.world.commits.count == commits, "перезапущенная программа сверяет с новой раскладкой и ничего не пишет")
        #expect(display(h, named: "TriFold-R")?.mode == smaller)
        let status = await restarted.currentState.status
        #expect(status == .alreadyCorrect, "\(status)")
        await restarted.stop()
    }

    @Test("★ Режим тени: после смены разрешения переподключение не говорит «стоят не так»")
    func shadowDoesNotReportNewModeAsDeviation() async throws {
        let h = try await settled(autoApply: false)
        #expect(await change(h, "правая", to: "1920x1200").outcome == .applied)
        let before = h.log.events.count
        await h.reconfigure(10)
        await h.drive(15)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
        #expect(!h.log.events.dropFirst(before).contains { $0.kind == "apply.shadow" }, "«сдвинула бы» после смены разрешения быть не должно")
    }

    @Test("Главный стал меньше: соседи переставлены вплотную, итог называет их; слой окон замер до записи и получил новые границы после")
    func mainResizeMovesNeighbours() async throws {
        let h = try await settled(autoApply: false)
        let before = h.phases.count
        let report = await change(h, "ноутбук", to: "1728x1117")
        #expect(report.outcome == .applied, "\(report.outcome)")
        #expect(report.moved == ["правая"], "\(report.moved)")
        #expect(display(h, named: "TriFold-R")?.bounds.origin == CGPoint(x: 2048, y: -1421))
        #expect(h.world.current.displays.first { $0.evidence.isBuiltin }?.bounds == CGRect(x: 0, y: 0, width: 1728, height: 1117))
        let phases = Array(h.phases.dropFirst(before))
        guard case .unstable? = phases.first, case .verified(let epoch)? = phases.last else {
            Issue.record("ждали «неустойчиво», затем «подтверждено»: \(phases)")
            return
        }
        #expect(epoch.slots["ноутбук"]?.bounds.size == CGSize(width: 1728, height: 1117))
    }

    @Test("Владелец пробует разрешения одно за другим: запись без паузы, и шестое за пять минут тоже ставится")
    func ownerTriesSeveralModesInARow() async throws {
        let h = try await settled(autoApply: false)
        var waits: [Duration] = []
        for id in ["1920x1200", "1600x1000", "2560x1440", "1920x1080", "2048x1152", "2560x1600"] {
            let commitsBefore = h.world.commitTimes.count
            let asked = h.clock.now.offset
            let report = await change(h, "правая", to: id)
            #expect(report.outcome == .applied, "\(id): \(report.outcome)")
            if h.world.commitTimes.count > commitsBefore { waits.append(h.world.commitTimes[commitsBefore] - asked) }
            await h.drive(2)  // посмотрел и сразу выбирает следующее — в пределах 10 с после подтверждения
        }
        #expect(waits.count == 6 && waits.allSatisfy { $0 <= .seconds(1) }, "пауза перед записью у каждого нажатия: \(waits)")
        #expect(display(h, named: "TriFold-R")?.mode == ModeFixture.currentR, "последним вернул 2560×1600")
    }

    @Test("Предохранитель автоматики остаётся: после череды нажатий владельца «Возвращать после сна» не пишет раскладку пятый раз за 5 минут")
    func automaticApplyStaysRateLimited() async throws {
        let h = try await settled(autoApply: true)
        for id in ["1920x1200", "1600x1000", "2560x1440", "2560x1600"] {
            #expect(await change(h, "правая", to: id).outcome == .applied, "\(id)")
            await h.drive(2)
        }
        let commits = h.world.commits.count
        // macOS поменяла левую и среднюю местами — автоматика вернула бы, но за 5 минут уже 4 записи.
        h.world.set(h.world.current.displays.map { display in
            switch display.evidence.name {
            case "TriFold-L": display.movedTo(CGPoint(x: 8, y: -1280))
            case "TriFold-M": display.movedTo(CGPoint(x: -2040, y: -1280))
            default: display
            }
        }, main: 1)
        await h.reconfigure(2)
        await h.drive(15)
        #expect(h.world.commits.count == commits, "автоматика ограничена и после нажатий владельца")
        #expect(h.statuses.last == DisplayLayerStatus.failed(.rateLimited), "\(h.statuses.last as Any)")
    }

    @Test("Колбэк-эхо нашей записи через 2 с после подтверждённой смены — не помеха: пауза следующего сбора не растёт")
    func echoAfterOwnerChangeIsNoDisturbance() async throws {
        let h = try await settled(autoApply: false)
        #expect(await change(h, "правая", to: "1920x1200").outcome == .applied)
        await h.drive(2)
        await h.reconfigure(10)  // панель DisplayLink дошла до нового режима и сообщила о себе
        await h.drive(8)
        #expect(await h.coordinator.currentState.disturbances == 0, "эхо записи владельца не считается помехой")
        // То же после «Применить сейчас»: его подтверждение — тоже по нажатию владельца.
        let applied = await h.run("применить сейчас", fallback: DisplayLayerStatus.idle) { await h.coordinator.applyNowAndWait() }
        #expect(applied == .alreadyCorrect, "\(applied)")
        await h.drive(2)
        await h.reconfigure(10)
        await h.drive(8)
        #expect(await h.coordinator.currentState.disturbances == 0)
    }

    @Test("«Применить сейчас» сразу после подтверждения автоматикой, система отказала на первой записи: повтор — тот же цикл владельца, пауза не растёт")
    func ownerRetryAfterSystemRefusalKeepsQuiet() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)  // режим тени: набор подтверждён «стоят не так» — последнее подтверждение не владельца
        h.world.failNextCommits(1)
        let asked = h.clock.now.offset
        let status = await h.run("применить сейчас", fallback: DisplayLayerStatus.idle) { await h.coordinator.applyNowAndWait() }
        #expect(status == .applied(changed: 2), "\(status)")
        let second = try #require(h.world.commitTimes.first, "повторная запись прошла")
        #expect(second - asked <= .seconds(8), "тишина 3 с до первой записи и 3 с до повтора, а не 6: \(second - asked)")
        #expect(await h.coordinator.currentState.disturbances == 0)
    }

    @Test("«Применить сейчас» по нажатию владельца не упирается в предохранитель: пятое за пять минут тоже ставит экраны")
    func applyNowIsNotRateLimited() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        for round in 1...5 {
            h.world.set(Fixture.swappedSet(), main: 1)  // macOS снова переставила левую и среднюю
            await h.reconfigure(2)
            await h.drive(8)
            let status = await h.run("применить сейчас \(round)", fallback: DisplayLayerStatus.idle) { await h.coordinator.applyNowAndWait() }
            #expect(status == .applied(changed: 2), "нажатие \(round): \(status)")
        }
        #expect(h.world.commits.count == 5, "\(h.world.commits.count)")
        #expect(h.clock.now.offset < .seconds(300), "все пять — в одной пятиминутке")
    }

    @Test("Это разрешение уже стоит: «менять нечего», ничего не записано")
    func alreadyCurrent() async throws {
        let h = try await settled(autoApply: false)
        let report = await change(h, "правая", to: "2560x1600")
        #expect(report.outcome == .alreadyCurrent)
        #expect(h.world.commitAttempts == 0)
    }

    // MARK: Автоматика стоит, пока идёт смена

    @Test("Пока идёт смена, «Возвращать после сна» не пишет: колбэки посреди неё ничего не запускают, откат не застаёт чужую запись")
    func automationIsHeldDuringTheChange() async throws {
        let h = try await settled(autoApply: true)
        h.world.rejectModes(of: 10)
        let task = Task { await h.coordinator.changeMode(of: "правая", to: "1920x1200") }
        // Посреди смены (запись уже была, идёт выдержка по факту) приходят колбэки — как от пересоздаваемой панели.
        var hinted = 0
        for _ in 0..<80 where hinted < 6 {
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
            if h.world.commits.count >= 1 {
                await h.reconfigure(10)
                hinted += 1
            }
        }
        let report = await h.finish(task, "смена с колбэками", fallback: ModeChangeReport(slot: "правая", outcome: .refused(.stopped)))
        guard case .rejected = report.outcome else {
            Issue.record("ждали «не приняла»: \(report.outcome)")
            return
        }
        #expect(h.world.commits.count == 3, "две попытки смены и один откат — и ни одной записи автоматики: \(h.world.commits.count)")
        #expect(report.rolledBack && report.screensRestored == true)
        let commits = h.world.commits.count
        await h.drive(15)
        #expect(h.world.commits.count == commits, "после смены отвергнутый режим сам не ставится")
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
    }

    @Test("«Вернуть» посреди смены ждёт: отказ словами, а не запись поверх")
    func applyNowWaitsForTheChange() async throws {
        let h = try await settled(autoApply: false)
        h.world.rejectModes(of: 10)
        let task = Task { await h.coordinator.changeMode(of: "правая", to: "1920x1200") }
        for _ in 0..<20 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        let refused = await h.answer("«Применить сейчас» посреди смены", fallback: DisplayLayerStatus.idle) { await h.coordinator.applyNowAndWait() }
        #expect(refused == .failed(.precondition("идёт смена разрешения")), "\(refused)")
        _ = await h.finish(task, "смена", fallback: ModeChangeReport(slot: "правая", outcome: .refused(.stopped)))
    }

    // MARK: Откат

    @Test("Панель не приняла режим (запись прошла, режим прежний): раскладка в файле прежняя, экраны возвращены как были")
    func rejectedRollsBack() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.rejectModes(of: 10)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .rejected(stayed: ModeFixture.currentR, failure: nil), "\(report.outcome)")
        #expect(report.rolledBack && report.wrote && report.screensRestored == true, "запись была — панель её не приняла, экраны вернули")
        #expect(savedLayout(h, "правая") == original, "в файле прежняя раскладка")
        #expect(display(h, named: "TriFold-R")?.bounds.origin == CGPoint(x: 2056, y: -1421), "экраны как были, а не на полпути")
        let commits = h.world.commits.count
        await h.reconfigure(10)
        await h.drive(12)
        #expect(h.world.commits.count == commits)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
    }

    @Test("Откат: экраны вернуть не удалось — итог это говорит, а не «осталась прежней»")
    func failedScreenRestoreIsReported() async throws {
        let h = try await settled(autoApply: false)
        h.world.rejectModes(of: 10)
        let world = h.world
        h.world.onCommit { plan in
            if plan.modeSteps.isEmpty { world.failNextCommits(1) }  // запись отката (режим тот же, только положения) — отказ системы
        }
        let report = await change(h, "правая", to: "1920x1200")
        guard case .rejected = report.outcome else {
            Issue.record("ждали «не приняла»: \(report.outcome)")
            return
        }
        #expect(report.rolledBack, "раскладка в файле возвращена")
        #expect(report.screensRestored == false && report.restoreFailure == .cg(step: "origin", code: 1001), "\(report.screensRestored as Any) \(report.restoreFailure as Any)")
    }

    @Test("Система отказала на записи: ничего не поставлено, раскладка в файле прежняя, ждать «вдруг примет» не нужно")
    func systemRefusalRollsBack() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.failNextCommits(2)
        let started = h.clock.now
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .rejected(stayed: ModeFixture.currentR, failure: .cg(step: "origin", code: 1001)), "\(report.outcome)")
        #expect(report.rolledBack && savedLayout(h, "правая") == original)
        #expect(!report.wrote && report.screensRestored == nil, "система отказала сразу — записи не было, двигать нечего")
        #expect(h.world.commits.isEmpty && h.world.commitAttempts == 2, "попытка и один повтор, без лишних")
        // Без выдержки «вдруг примет» смена кончается за секунды; выдержка добавила бы ещё 15 с (`modeSettle`).
        #expect(started.duration(to: h.clock.now) < .seconds(5), "\(started.duration(to: h.clock.now))")
    }

    @Test("DisplayLink: панель пересоздалась после смены режима (новый номер, 3 с её нет) — итог по факту: поставлено, раскладка новая")
    func displayLinkRecreationIsJudgedByFact() async throws {
        let h = try await settled(autoApply: false)
        h.world.setCatalog(ModeFixture.panelR, for: 23)
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(3))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied, "\(report.outcome)")
        #expect(!report.rolledBack && savedLayout(h, "правая")?.mode == smaller)
        let right = try #require(display(h, named: "TriFold-R"))
        #expect(right.runtimeID == 23 && right.mode == smaller)
        await h.settle()
        if case .failed? = h.statuses.last {
            Issue.record("всё встало, а окно видело бы «не удалось»: \(h.statuses.last as Any)")
        }
        await h.drive(10)
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 1), "слой подтвердил новое: \(h.statuses.last as Any)")
        #expect(h.lastVerified?.slots["правая"]?.runtimeID == 23)
    }

    @Test("Панель приняла режим, пересоздалась и через секунды вернула прежний — как отказ: раскладка в файле назад, экраны как были")
    func acceptedThenReverted() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.setCatalog(ModeFixture.panelR, for: 23)
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(2))
        let world = h.world
        let clock = h.clock
        let scheduled = Locked(false)
        h.world.onCommit { plan in
            guard plan.modeSteps.contains(where: { $0.runtimeID == 10 }), !scheduled.withLock({ $0 }) else { return }
            scheduled.withLock { $0 = true }
            world.scheduleMode(ModeFixture.currentR, for: 23, at: clock.now.offset + .seconds(4))  // вернётся через 2 с после появления
        }
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .revertedAfterAccept(stayed: ModeFixture.currentR), "\(report.outcome)")
        #expect(report.rolledBack && savedLayout(h, "правая") == original)
        #expect(report.screensRestored == true && display(h, named: "TriFold-R")?.bounds.origin == CGPoint(x: 2056, y: -1421))
    }

    @Test("Мигнул ДРУГОЙ экран набора (левая на 5 с): изменённая держит новый режим — смена не откатывается, всё по новой раскладке")
    func otherDisplayBlinkDoesNotRollBack() async throws {
        let h = try await settled(autoApply: false)
        h.world.blinkAfterNextCommit(2, for: .seconds(5))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied && report.othersMissing.isEmpty, "\(report.outcome) \(report.othersMissing)")
        #expect(!report.rolledBack && savedLayout(h, "правая")?.mode == smaller)
    }

    @Test("Другой экран так и не вернулся: смена не откатывается, итог называет его; вся смена — не дольше 40 с")
    func otherDisplayNeverReturns() async throws {
        let h = try await settled(autoApply: false)
        h.world.blinkAfterNextCommit(2, for: .seconds(600))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .applied && report.othersMissing == ["левая"], "\(report.outcome) \(report.othersMissing)")
        #expect(!report.rolledBack && savedLayout(h, "правая")?.mode == smaller, "файл не откатывается из-за другого экрана")
        #expect(report.elapsedMs <= 40_000, "\(report.elapsedMs) мс")
    }

    @Test("Панель пропала после смены режима и не вернулась: «экран пропал», раскладка в файле прежняя; вся смена — не дольше 40 с")
    func displayLostRollsBack() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(600))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .displayLost, "\(report.outcome)")
        #expect(report.rolledBack && savedLayout(h, "правая") == original)
        #expect(report.elapsedMs <= 40_000, "\(report.elapsedMs) мс")
    }

    @Test("Даже с выдержкой длиннее потолка (60 с) вся смена укладывается в 40 с: выход из программы ждёт её не дольше 50 с")
    func budgetCapsALongSettle() async throws {
        var config = StabilizerConfig()
        config.modeSettle = .seconds(60)
        let h = try Harness(displays: Fixture.good().displays, autoApply: false, config: config)
        h.world.setCatalog(ModeFixture.panelR, for: 10)
        await h.start()
        await h.drive(8)
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(600))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .displayLost, "\(report.outcome)")
        #expect(report.elapsedMs <= 40_000, "\(report.elapsedMs) мс")
    }

    @Test("Худший случай (не приняла после выдержки, откат с проверкой) укладывается в 40 с")
    func worstCaseFitsTheBudget() async throws {
        let h = try await settled(autoApply: false)
        h.world.rejectModes(of: 10)
        let report = await change(h, "правая", to: "1920x1200")
        guard case .rejected = report.outcome else {
            Issue.record("\(report.outcome)")
            return
        }
        #expect(report.elapsedMs <= 40_000, "\(report.elapsedMs) мс")
    }

    @Test("Экраны уснули посреди смены: честный итог (запись могла пройти), раскладка в файле прежняя, слой узнал о сне")
    func sleepDuringTheChange() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(600))
        let task = Task { await h.coordinator.changeMode(of: "правая", to: "1920x1200") }
        for _ in 0..<20 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        await h.hint(.power(.screensSleep))
        let report = await h.finish(task, "смена во сне", fallback: ModeChangeReport(slot: "правая", outcome: .refused(.stopped)))
        #expect(report.outcome == .asleep && report.wrote, "\(report.outcome)")
        #expect(report.rolledBack && savedLayout(h, "правая") == original)
        #expect(await h.coordinator.currentState.phase == .suspended, "сон, пришедший посреди смены, слой не потерял")
    }

    @Test("Пока смена ждёт пересозданную панель, вторая смена и проверка записи отказывают: «занято»")
    func busyWhileWaitingForFact() async throws {
        let h = try await settled(autoApply: false)
        h.world.setCatalog(ModeFixture.panelR, for: 23)
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(6))
        let first = Task { await h.coordinator.changeMode(of: "правая", to: "1920x1200") }
        // Ведём часы, пока запись не прошла, и ещё 2 с: смена ждёт панель по факту.
        for _ in 0..<20 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        await h.drive(2)
        #expect(await h.coordinator.isChangingMode, "смена ещё идёт")
        let second = await h.answer("вторая смена", fallback: ModeChangeReport(slot: "левая", outcome: .applied)) {
            await h.coordinator.changeMode(of: "левая", to: "1920x1200")
        }
        #expect(second.outcome == .refused(.busy), "\(second.outcome)")
        let check = await h.answer("проверка записи посреди смены", fallback: WriteCheckReport(kind: .nudge("правая", dy: 24), outcome: .works, runtimeIDsChanged: false, elapsedMs: 0)) {
            await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(1))
        }
        #expect(check.outcome == .failed(.precondition("идёт смена разрешения")), "\(check.outcome)")
        let report = await h.finish(first, "первая смена", fallback: ModeChangeReport(slot: "правая", outcome: .refused(.stopped)))
        #expect(report.outcome == .applied, "\(report.outcome)")
    }

    // MARK: Отказы до записи

    @Test("Раскладка набора не запомнена: отказ, ничего не записано")
    func refusedWithoutProfile() async throws {
        let h = try Harness(displays: Fixture.good().displays, profile: nil, autoApply: false)
        h.world.setCatalog(ModeFixture.panelR, for: 10)
        await h.start()
        await h.drive(12)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .refused(.noProfile), "\(report.outcome)")
        #expect(h.world.commitAttempts == 0 && LayoutStore.peek(url: h.dir.file("layouts.json"))?.profiles.isEmpty == true)
    }

    @Test("Набор неполный (правой нет): отказ «3 из 4»")
    func refusedIncomplete() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], autoApply: false)
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(50)
        let report = await change(h, "левая", to: "1920x1200")
        #expect(report.outcome == .refused(.incomplete(have: 3, want: 4)), "\(report.outcome)")
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Экраны стоят не так, как запомнено (режим тени): отказ — сначала «Вернуть», экраны не тронуты")
    func refusedWhenScreensDiffer() async throws {
        let h = try await settled(autoApply: false, displays: Fixture.swappedSet())
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .refused(.differs), "\(report.outcome)")
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Экраны только что поменялись (набор собирается): отказ «ещё меняются»")
    func refusedWhileCollecting() async throws {
        let h = try await settled(autoApply: false)
        await h.reconfigure(2)
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .refused(.settling), "\(report.outcome)")
    }

    @Test("Во время проверки записи — отказ; во время смены разрешения проверка записи отказывает сама")
    func writeCheckAndModeChangeExcludeEachOther() async throws {
        let h = try await settled(autoApply: false)
        await h.coordinator.beginCheckPause()
        #expect(await change(h, "правая", to: "1920x1200").outcome == .refused(.writeCheck))
        await h.coordinator.endCheckPause()
        await h.drive(8)

        let modeTask = Task { await h.coordinator.changeMode(of: "правая", to: "1920x1200") }
        await h.settle()
        #expect(await h.coordinator.isChangingMode)
        let check = await h.answer("проверка записи посреди смены", fallback: WriteCheckReport(kind: .nudge("правая", dy: 24), outcome: .works, runtimeIDsChanged: false, elapsedMs: 0)) {
            await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(1))
        }
        #expect(check.outcome == .failed(.precondition("идёт смена разрешения")), "\(check.outcome)")
        let second = await h.answer("вторая смена", fallback: ModeChangeReport(slot: "левая", outcome: .applied)) {
            await h.coordinator.changeMode(of: "левая", to: "1920x1200")
        }
        #expect(second.outcome == .refused(.busy), "вторая смена в это время: \(second.outcome)")
        let report = await h.finish(modeTask, "смена", fallback: ModeChangeReport(slot: "правая", outcome: .refused(.stopped)))
        #expect(report.outcome == .applied, "\(report.outcome)")
        #expect(h.world.commits.allSatisfy { $0.option == .permanently }, "сдвигов проверки записи не было")
    }

    @Test("Устаревший вариант и чужое место: отказ словами, ничего не записано")
    func refusedUnknownChoiceOrSlot() async throws {
        let h = try await settled(autoApply: false)
        #expect(await change(h, "правая", to: "1234x567").outcome == .refused(.noSuchOption))
        #expect(await change(h, "телевизор", to: "1920x1080").outcome == .refused(.unknownSlot))
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Запомненная раскладка сама недопустима (зазор): отказ «раскладка недопустима», а не «соседи не встают»")
    func refusedInvalidSavedLayout() async throws {
        // Система так раскладку не сохранит, но файл мог прийти правленым: правая с зазором в 44 пт.
        let gapped = [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right(origin: CGPoint(x: 2100, y: -1421))]
        let snapshot = DisplaySnapshot(capturedAt: Self.wall, displays: gapped, mainID: 1)
        let h = try Harness(displays: gapped, profile: Fixture.profile(from: snapshot), autoApply: false)
        h.world.setCatalog(ModeFixture.panelR, for: 10)
        await h.start()
        await h.drive(8)
        let report = await change(h, "правая", to: "1920x1200")
        guard case .refused(.invalidLayout) = report.outcome else {
            Issue.record("ждали «раскладка недопустима»: \(report.outcome)")
            return
        }
        #expect(h.world.commitAttempts == 0)
    }

    // MARK: Хранилище

    @Test("Замена раскладки набора — только поверх той, что прочитана: чужую правку между чтением и записью не затирает")
    func replaceIsCompareAndSwap() async throws {
        let dir = TempDirectory()
        let store = LayoutStore(url: dir.file("layouts.json"), now: { Self.wall })
        let original = try await store.saveCurrent(snapshot: Fixture.good())
        var mine = original
        mine.layouts[0].origin.x += 1
        var theirs = original
        theirs.layouts[1].origin.x += 2
        try await store.replace(theirs, expecting: original)
        await #expect(throws: LayoutStore.StoreError.conflict) { try await store.replace(mine, expecting: original) }
        #expect(await store.current().profiles == [theirs], "чужая правка осталась")
        #expect(LayoutStore.peek(url: dir.file("layouts.json"))?.profiles.map(\.layouts) == [theirs.layouts])
    }

    // MARK: Журнал

    @Test("Журнал: «mode.start», «mode.write» и «mode.done» — места, размеры и короткие метки, без описаний значений Swift и без имён экранов")
    func journalUsesLabels() async throws {
        let h = try await settled(autoApply: false)
        _ = await change(h, "правая", to: "1920x1200")
        _ = await change(h, "правая", to: "1234x567")
        let start = try #require(h.log.events.first { $0.kind == "mode.start" })
        #expect(start.fields["slots"] == .string("правая") && start.fields["from"] == .string("2560×1600") && start.fields["to"] == .string("1920×1200"))
        let write = try #require(h.log.events.first { $0.kind == "mode.write" })
        #expect(write.fields["purpose"] == .string("change") && write.fields["option"] == .string("permanently") && write.fields["modes"] == .int(1))
        let done = h.log.events.filter { $0.kind == "mode.done" }
        #expect(done.map { $0.fields["outcome"] } == [.string("applied"), .string("refused")])
        #expect(done.last?.fields["refusal"] == .string("no_such_option"))
        for event in h.log.events where event.kind.hasPrefix("mode.") {
            for (key, value) in event.fields {
                guard case .string(let text) = value else { continue }
                #expect(text.range(of: #"[A-Za-z_]+\("#, options: .regularExpression) == nil, "\(event.kind).\(key) = \(text)")
                #expect(!text.contains("TriFold"), "имя экрана в журнале: \(event.kind).\(key) = \(text)")
            }
        }
    }

    @Test("Журнал: у отказа файла раскладок — вид ошибки, а не просто «store»")
    func journalNamesStoreError() async throws {
        let h = try await settled(autoApply: false, schemaVersion: LayoutDocument.currentSchema + 1)  // файл от новой версии — только чтение
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .refused(.store(.readOnly)), "\(report.outcome)")
        let done = try #require(h.log.events.last { $0.kind == "mode.done" })
        #expect(done.fields["refusal"] == .string("store") && done.fields["error"] == .string("read_only"), "\(done.fields)")
    }
}
