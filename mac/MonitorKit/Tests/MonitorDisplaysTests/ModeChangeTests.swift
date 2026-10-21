import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// «Поставить разрешение» на подставном мире: только на подтверждённом наборе, раскладка записывается ДО применения (иначе «Возвращать
// само» вернуло бы прежнее), итог — по факту, а не принятое — откатывается. Время — ручные часы, как в остальных сценариях.

@Suite("Разрешение экрана: смена по выбору владельца", .timeLimit(.minutes(1)))
struct ModeChangeTests {
    private static let wall = Date(timeIntervalSince1970: 1_760_000_000)
    private let smaller = ModeFixture.spec(1920, 1200)

    /// Полный набор владельца, правая (номер 10) с настоящим каталогом, набор подтверждён.
    private func settled(autoApply: Bool, displays: [ObservedDisplay] = Fixture.good().displays) async throws -> Harness {
        let h = try Harness(displays: displays, autoApply: autoApply)
        h.world.setCatalog(ModeFixture.panelR, for: 10)
        h.world.setCatalog(ModeFixture.panelLM, for: 2)
        h.world.setCatalog(ModeFixture.builtin, for: 1)
        await h.start()
        await h.drive(8)
        return h
    }

    /// Смена идёт параллельно с ходом ручных часов; когда итог готов, часы останавливаются.
    private func change(_ h: Harness, _ slot: SlotID, to id: String) async -> ModeChangeReport {
        let done = Locked(false)
        let task = Task { () -> ModeChangeReport in
            let report = await h.coordinator.changeMode(of: slot, to: id)
            done.withLock { $0 = true }
            return report
        }
        for _ in 0..<600 {
            if done.withLock({ $0 }) { break }
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
        }
        return await task.value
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
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 1), "\(h.statuses.last as Any)")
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

    @Test("★ «Возвращать само» включено: после смены разрешения переподключение не возвращает прежнее")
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

    @Test("★ После перезапуска программы «Возвращать само» тоже не возвращает прежнее: новое разрешение в файле, а не только в памяти")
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

    @Test("Владелец пробует разрешения одно за другим: пауза перед записью не растёт (3 с), и шестое за пять минут тоже ставится")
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
        #expect(waits.count == 6 && waits.allSatisfy { $0 <= .seconds(4) }, "пауза перед записью у каждого нажатия: \(waits)")
        #expect(display(h, named: "TriFold-R")?.mode == ModeFixture.currentR, "последним вернул 2560×1600")
    }

    @Test("Предохранитель автоматики остаётся: после череды нажатий владельца «Возвращать само» не пишет раскладку пятый раз за 5 минут")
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

    @Test("Это разрешение уже стоит: «менять нечего», ничего не записано")
    func alreadyCurrent() async throws {
        let h = try await settled(autoApply: false)
        let report = await change(h, "правая", to: "2560x1600")
        #expect(report.outcome == .alreadyCurrent)
        #expect(h.world.commitAttempts == 0)
    }

    // MARK: Откат

    @Test("Панель не приняла режим (запись прошла, режим прежний): раскладка в файле прежняя, экраны возвращены как были")
    func rejectedRollsBack() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.rejectModes(of: 10)
        let report = await change(h, "правая", to: "1920x1200")
        guard case .rejected(let stayed, let failure) = report.outcome else {
            Issue.record("ждали «не приняла», а вышло \(report.outcome)")
            return
        }
        #expect(stayed == ModeFixture.currentR && failure == .overriddenByMacOS, "\(stayed) \(failure as Any)")
        #expect(report.rolledBack && report.wrote, "запись была — панель её не приняла")
        #expect(savedLayout(h, "правая") == original, "в файле прежняя раскладка")
        #expect(display(h, named: "TriFold-R")?.bounds.origin == CGPoint(x: 2056, y: -1421), "экраны как были, а не на полпути")
        // Вернулись и экраны, и слой: дальше ничего само не пишется.
        let commits = h.world.commits.count
        await h.reconfigure(10)
        await h.drive(12)
        #expect(h.world.commits.count == commits)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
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
        #expect(!report.wrote, "система отказала сразу — записи не было")
        #expect(h.world.commits.isEmpty && h.world.commitAttempts == 2, "попытка и один повтор, без лишних")
        // Цикл с повтором — около 12 с по ручным часам; выдержка «вдруг примет» добавила бы ещё 10 с (`modeSettle`).
        #expect(started.duration(to: h.clock.now) < .seconds(17), "без выдержки «вдруг примет»: записи не было, \(started.duration(to: h.clock.now))")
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
            Issue.record("всё встало, а окно всё ещё видело бы «не удалось»: \(h.statuses.last as Any)")
        }
        await h.drive(10)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "слой оценил набор заново: \(h.statuses.last as Any)")
        #expect(h.lastVerified?.slots["правая"]?.runtimeID == 23)
    }

    @Test("Пока смена ждёт пересозданную панель (применение уже кончилось), вторая смена и проверка записи отказывают: «занято»")
    func busyWhileWaitingForFact() async throws {
        let h = try await settled(autoApply: false)
        h.world.setCatalog(ModeFixture.panelR, for: 23)
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(6))
        let done = Locked(false)
        let first = Task { () -> ModeChangeReport in
            let report = await h.coordinator.changeMode(of: "правая", to: "1920x1200")
            done.withLock { $0 = true }
            return report
        }
        // Ведём часы, пока цикл применения не кончится отказом (панели нет) — смена в это время ждёт её по факту.
        var steps = 0
        while steps < 200, !done.withLock({ $0 }) {
            if case .failed? = h.statuses.last { break }
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
            steps += 1
        }
        guard case .failed? = h.statuses.last, !done.withLock({ $0 }) else {
            Issue.record("ждали отказ цикла при идущей смене: \(h.statuses.last as Any), смена кончилась: \(done.withLock { $0 })")
            return
        }
        #expect(await h.coordinator.changeMode(of: "левая", to: "1920x1200").outcome == .refused(.busy))
        let check = await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(1))
        #expect(check.outcome == .failed(.precondition("идёт смена разрешения")), "\(check.outcome)")
        for _ in 0..<200 where !done.withLock({ $0 }) {
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
        }
        #expect(await first.value.outcome == .applied)
    }

    @Test("Панель пропала после смены режима и не вернулась: «экран пропал», раскладка в файле прежняя")
    func displayLostRollsBack() async throws {
        let h = try await settled(autoApply: false)
        let original = try #require(savedLayout(h, "правая"))
        h.world.recreateAfterModeChange(of: 10, newID: 23, hiddenFor: .seconds(600))
        let report = await change(h, "правая", to: "1920x1200")
        #expect(report.outcome == .displayLost, "\(report.outcome)")
        #expect(report.rolledBack && savedLayout(h, "правая") == original)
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
        let report = await h.coordinator.changeMode(of: "правая", to: "1920x1200")
        #expect(report.outcome == .refused(.settling), "\(report.outcome)")
    }

    @Test("Во время проверки записи — отказ; во время смены разрешения проверка записи отказывает сама")
    func writeCheckAndModeChangeExcludeEachOther() async throws {
        let h = try await settled(autoApply: false)
        await h.coordinator.beginCheckPause()
        #expect(await h.coordinator.changeMode(of: "правая", to: "1920x1200").outcome == .refused(.writeCheck))
        await h.coordinator.endCheckPause()
        await h.drive(8)

        let done = Locked(false)
        let modeTask = Task { () -> ModeChangeReport in
            let report = await h.coordinator.changeMode(of: "правая", to: "1920x1200")
            done.withLock { $0 = true }
            return report
        }
        await h.settle()
        #expect(await h.coordinator.isChangingMode)
        let check = await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(1))
        #expect(check.outcome == .failed(.precondition("идёт смена разрешения")), "\(check.outcome)")
        let second = await h.coordinator.changeMode(of: "левая", to: "1920x1200")
        #expect(second.outcome == .refused(.busy), "вторая смена в это время: \(second.outcome)")
        for _ in 0..<600 where !done.withLock({ $0 }) {
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
        }
        #expect(await modeTask.value.outcome == .applied)
        #expect(h.world.commits.allSatisfy { $0.option == .permanently }, "сдвигов проверки записи не было")
    }

    @Test("Устаревший вариант и чужое место: отказ словами, ничего не записано")
    func refusedUnknownChoiceOrSlot() async throws {
        let h = try await settled(autoApply: false)
        #expect(await h.coordinator.changeMode(of: "правая", to: "1234x567").outcome == .refused(.noSuchOption))
        #expect(await h.coordinator.changeMode(of: "телевизор", to: "1920x1080").outcome == .refused(.unknownSlot))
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

    @Test("Журнал: «mode.start» и «mode.done» — места, размеры и короткие метки, без описаний значений Swift и без имён экранов")
    func journalUsesLabels() async throws {
        let h = try await settled(autoApply: false)
        _ = await change(h, "правая", to: "1920x1200")
        _ = await h.coordinator.changeMode(of: "правая", to: "1234x567")
        let start = try #require(h.log.events.first { $0.kind == "mode.start" })
        #expect(start.fields["slots"] == .string("правая") && start.fields["from"] == .string("2560×1600") && start.fields["to"] == .string("1920×1200"))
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
}
