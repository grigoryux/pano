import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: перенос расстановок с прежнего набора экранов", .timeLimit(.minutes(1)))
struct CoordinatorAdoptTests {
    private typealias D = DesksFixture

    /// Прежний набор «set-OLD» (прежние панели): «Первая» — три окна заметок на левой, средней и правой (столы прежних панелей), «Вторая» —
    /// те же окна правее и ниже; выбрана «Первая». Новый набор «set-NEW» ничего своего не знает.
    private struct World {
        var document: WindowsDocument
        var first: String
        var second: String
        var firstRecords: [WindowRecord]
    }

    private func world(laptopRecord: WindowRecord? = nil) -> World {
        var records = Scenario.records()
        for (index, desk) in [D.left1, D.middle1, D.right1].enumerated() { records[index].desktopID = desk }
        if let laptopRecord { records.append(laptopRecord) }
        let shifted = Scenario.records().map { record -> WindowRecord in
            var copy = record
            copy.id = UUID()
            copy.placement.rel.origin.x += 200
            copy.placement.frac.origin.x += 200 / copy.placement.displaySize.width
            return copy
        }
        var profile = WindowProfile(fingerprint: "set-OLD")
        let first = profile.addArrangement(named: "Первая", records: records, at: Harness.startDate)!
        let second = profile.addArrangement(named: "Вторая", records: shifted, at: Harness.startDate.addingTimeInterval(60))!
        profile.selectArrangement(first)
        var document = WindowsDocument()
        document.profiles["set-OLD"] = profile
        return World(document: document, first: first, second: second, firstRecords: records)
    }

    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    private func newSet(_ h: Harness) throws -> WindowProfile {
        try #require(h.savedDocument().profile(for: "set-NEW"))
    }

    // MARK: Перенос

    @Test("Перенос в подтверждённый набор без своих: копии «Первая» и «Вторая» под новыми номерами, выбрана копия выбранной; прежний набор цел; призраки — перенесённой выбранной")
    func adoptsIntoTheConfirmedEmptySet() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        let report = await h.coordinator.adoptArrangements(from: "set-OLD")
        #expect(report.outcome == .adopted && report.arrangements == 2)
        let adopted = try newSet(h)
        #expect(adopted.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(adopted.activeArrangementID == report.selectedID && adopted.activeArrangement?.name == "Первая")
        #expect(Set(adopted.arrangements.map(\.id)).isDisjoint(with: [w.first, w.second]), "у копий свои номера")
        #expect(adopted.arrangements[0].records.map(\.placement) == w.firstRecords.map(\.placement), "места и доли — как были")
        #expect(h.savedDocument().profile(for: "set-OLD") == w.document.profile(for: "set-OLD"), "прежний набор не меняется")
        let status = await h.coordinator.status()
        #expect(status.hasPinned && status.profileRecords == 3)
        #expect(await h.coordinator.ghosts().count == 3)
    }

    @Test("Нажатая капсула: выбранной становится копия той, что просили")
    func adoptionSelectsTheRequested() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        let report = await h.coordinator.adoptArrangements(from: "set-OLD", selecting: w.second)
        #expect(report.outcome == .adopted)
        #expect(try newSet(h).activeArrangement?.name == "Вторая")
        #expect(try newSet(h).activeArrangementID == report.selectedID)
    }

    @Test("Перенос окна не двигает: автовозврат этого подтверждения снят (активный режим, срок паузы давно прошёл — ни одного перемещения); «Вернуть» и следующее подтверждение ставят перенесённую")
    func adoptionMovesNoWindows() async throws {
        let w = world()
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(1)
        let h = try Harness(mode: .active, document: w.document, settings: settings)
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1, fingerprint: "set-NEW")))  // автовозврат через 1 с
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
        await h.advance(.seconds(10))
        #expect(h.desktop.moveCalls.isEmpty, "окна стоят, где стояли")
        #expect(h.events(of: "window.arrangements_adopted").last?.fields["auto_cancelled"] == .bool(true))
        #expect(h.events(of: "window.restore").isEmpty && h.events(of: "window.shadow").isEmpty, "автовозврат не шёл вовсе")

        let manual = await h.coordinator.restoreNow(dryRun: false)
        #expect(manual.outcome == .applied && manual.moved == 3, "«Вернуть» ставит перенесённую выбранную")
        for window in Scenario.arranged() { #expect(near(try #require(h.desktop.frame(window.handle.token)), window.frame)) }

        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        for window in Scenario.dumped() { h.desktop.setFrame(window.handle.token, window.frame) }
        await h.coordinator.handle(phase: .verified(Fixture.epoch(2, fingerprint: "set-NEW")))
        await h.advance(.seconds(2))
        for window in Scenario.arranged() {
            #expect(near(try #require(h.desktop.frame(window.handle.token)), window.frame), "после сна окна встали сами")
        }
    }

    @Test("Отказы — до записи, файл не тронут: набор не подтверждён, тот же набор, прежнего нет, нет просимой, у прежнего только «последнее хорошее»; в журнале — метка причины")
    func refusalsLeaveTheFileAlone() async throws {
        var w = world()
        w.document.withProfile(for: "set-LG") { $0.updateLastGood(Scenario.records(), at: Harness.startDate) }
        let h = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        let before = h.savedDocument()
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .displaysNotVerified)
        await h.verify(fingerprint: "set-NEW")
        #expect(await h.coordinator.adoptArrangements(from: "set-NEW").outcome == .sameSet)
        #expect(await h.coordinator.adoptArrangements(from: "set-NONE").outcome == .sourceNotFound)
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD", selecting: "нет-такой").outcome == .sourceNotFound)
        #expect(await h.coordinator.adoptArrangements(from: "set-LG").outcome == .sourceNotFound, "расстановок нет — переносить нечего")
        #expect(h.savedDocument() == before, "файл не тронут")
        #expect(h.events(of: "window.adopt_refused").map { $0.fields["why"] } == [
            .string("displaysNotVerified"), .string("sameSet"), .string("sourceNotFound"), .string("sourceNotFound"), .string("sourceNotFound"),
        ])
        #expect(await h.coordinator.status().hasPinned == false)
    }

    @Test("У нового набора уже свои расстановки — отказ, свои целы; повторный перенос ничего не дублирует")
    func adoptionIsIdempotent() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
        let once = try newSet(h)
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .targetHasArrangements)
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD", selecting: w.second).outcome == .targetHasArrangements)
        #expect(try newSet(h) == once, "ничего не дублируется и не заменяется")

        var own = w.document
        own.withProfile(for: "set-NEW") { $0.pin(Scenario.records(), at: Harness.startDate) }
        let mine = try Harness(mode: .shadow, document: own, settings: slowStart())
        await mine.verify(fingerprint: "set-NEW")
        let file = mine.savedDocument()
        #expect(await mine.coordinator.adoptArrangements(from: "set-OLD").outcome == .targetHasArrangements)
        #expect(mine.savedDocument() == file, "свои расстановки целы, файл не тронут")
    }

    @Test("Общих мест меньше двух — расстановки не подойдут; два общих — переносятся")
    func placesMustMatch() async throws {
        let w = world()
        let one = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        await one.coordinator.handle(phase: .verified(Fixture.epoch(1, fingerprint: "set-NEW", slots: [Fixture.laptop, Fixture.left])))
        #expect(await one.coordinator.adoptArrangements(from: "set-OLD").outcome == .placesDoNotMatch)
        #expect(one.savedDocument().profile(for: "set-NEW") == nil)
        let two = try Harness(mode: .shadow, document: w.document, settings: slowStart())
        await two.coordinator.handle(phase: .verified(Fixture.epoch(1, fingerprint: "set-NEW", slots: [Fixture.laptop, Fixture.left, Fixture.middle])))
        #expect(await two.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
    }

    @Test("Файл окон более новой версии: отказ, файл не тронут")
    func readOnlyStoreRefuses() async throws {
        let foreign = #"{"schemaVersion":9,"profiles":{}}"#
        let h = try Harness(mode: .shadow, document: nil, settings: slowStart(), rawStoreContents: foreign)
        await h.verify(fingerprint: "set-NEW")
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .readOnlyStore)
        #expect(try String(contentsOf: h.storeURL, encoding: .utf8) == foreign)
    }

    // MARK: Пока читаются столы

    @Test("Пока читались столы, сменилась фаза экранов — ничего не перенесено")
    func phaseChangeDuringDesktopReadAborts() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: world().document, settings: slowStart(), desktops: desktops)
        await h.verify(fingerprint: "set-NEW")
        await desktops.readingLatch.holdNextPass()
        let adopting = Task { await h.coordinator.adoptArrangements(from: "set-OLD") }
        #expect(await desktops.readingLatch.held(within: .seconds(10)), "перенос читает столы")
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        await desktops.readingLatch.open()
        #expect(await adopting.value.outcome == .aborted)
        #expect(h.savedDocument().profile(for: "set-NEW") == nil)
    }

    @Test("Пока читались столы, нажали «Запомнить» — оно выигрывает: перенос отказывает, запомненное цело")
    func saveDuringDesktopReadWins() async throws {
        let desktops = FakeDesktops()
        let h = try Harness(mode: .shadow, document: world().document, windows: Scenario.arranged(), settings: slowStart(), desktops: desktops)
        await h.verify(fingerprint: "set-NEW")
        await desktops.readingLatch.holdNextPass()
        let adopting = Task { await h.coordinator.adoptArrangements(from: "set-OLD") }
        #expect(await desktops.readingLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.saveNow(pinned: true).outcome == .saved)
        await desktops.readingLatch.open()
        #expect(await adopting.value.outcome == .targetHasArrangements)
        let profile = try newSet(h)
        #expect(profile.arrangements.map(\.name) == ["Первая"] && profile.activeArrangement?.records.count == 3)
    }

    @Test("Пока «Запомнить» опрашивал окна, расстановки перенесли — снимок ложится новой «Третьей», перенесённые целы")
    func adoptionDuringSaveKeepsBoth() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: Scenario.arranged(), settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNow(pinned: true) }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
        await h.desktop.scanLatch.open()
        #expect(await saving.value.outcome == .saved)
        let profile = try newSet(h)
        #expect(profile.arrangements.map(\.name) == ["Первая", "Вторая", "Третья"])
        #expect(profile.activeArrangement?.name == "Третья")
        #expect(profile.arrangements[0].records.map(\.placement) == w.firstRecords.map(\.placement), "перенесённая «Первая» не переписана")
    }

    // MARK: Новые мониторы

    /// Новые панели (замер 07.11.2026): 2560×1440 над ноутбуком, другие номера экранов; у каждой свой стол, а столы прежних панелей
    /// macOS слила в ноутбук.
    private static let newBounds: [SlotID: CGRect] = [
        Fixture.laptop: CGRect(x: 0, y: 0, width: 1728, height: 1117),
        Fixture.left: CGRect(x: -2872, y: -1440, width: 2560, height: 1440),
        Fixture.middle: CGRect(x: -312, y: -1440, width: 2560, height: 1440),
        Fixture.right: CGRect(x: 2248, y: -1440, width: 2560, height: 1440),
    ]
    private static let newIDs: [SlotID: UInt32] = [Fixture.laptop: 1, Fixture.left: 3, Fixture.middle: 2, Fixture.right: 6]
    private static let newDesks: [SlotID: String] = [Fixture.left: "NL1-0000", Fixture.middle: "NM1-0000", Fixture.right: "NR1-0000"]

    private static func newEpoch(_ number: Int = 1) -> DisplayEpoch {
        var slots: [SlotID: DisplayGeometry] = [:]
        for (slot, bounds) in newBounds { slots[slot] = DisplayGeometry(runtimeID: newIDs[slot]!, bounds: bounds) }
        return DisplayEpoch(number: number, fingerprint: "set-NEW", isComplete: true, slots: slots)
    }

    private static func newReading() -> DesktopReading {
        let merged = [D.laptop1, D.left1, D.left2, D.middle1, D.middle2, D.middleFull, D.right1, D.right2].map { SpaceEntry(uuid: $0) }
        var monitors = [MonitorDesktops(
            display: DisplayRef(runtimeID: 1, bounds: newBounds[Fixture.laptop]), spaces: merged, current: D.laptop1)]
        for slot in [Fixture.left, Fixture.middle, Fixture.right] {
            monitors.append(MonitorDesktops(
                display: DisplayRef(runtimeID: newIDs[slot], bounds: newBounds[slot]), spaces: [SpaceEntry(uuid: newDesks[slot]!)],
                current: newDesks[slot]!))
        }
        return DesktopReading(source: .exact, monitors: monitors)
    }

    @Test("★ Новые мониторы: перенесённые расстановки ставят окна на те же панели по долям; столы прежних панелей сброшены (иначе пары не было бы), стол ноутбука — остался")
    func adoptedArrangementsRestoreOnTheNewMonitors() async throws {
        let laptopFrame = Fixture.frame(on: Fixture.laptop, x: 200, y: 150, width: 900, height: 600)
        var laptopRecord = Fixture.record(Scenario.app, title: "Четыре", ordinal: 3, slot: Fixture.laptop, frame: laptopFrame)
        laptopRecord.desktopID = D.laptop1
        let w = world(laptopRecord: laptopRecord)
        // Окна на новых панелях — не там, где по расстановке; окно ноутбука — на месте.
        var windows: [LiveWindow] = []
        for (index, slot) in [Fixture.left, Fixture.middle, Fixture.right].enumerated() {
            let panel = Self.newBounds[slot]!
            let original = Scenario.arranged()[index]
            windows.append(Fixture.live(
                original.handle.token, Scenario.app, title: original.title,
                frame: CGRect(x: panel.minX + 40, y: panel.minY + 60, width: original.frame.width, height: original.frame.height),
                pid: 501, ordinal: original.ordinal))
        }
        windows.append(Fixture.live(4, Scenario.app, title: "Четыре", frame: laptopFrame, pid: 501, ordinal: 3))
        let desktops = FakeDesktops(Self.newReading())
        desktops.setAnswers([1: [Self.newDesks[Fixture.left]!], 2: [Self.newDesks[Fixture.middle]!], 3: [Self.newDesks[Fixture.right]!], 4: [D.laptop1]])
        let h = try Harness(mode: .shadow, document: w.document, windows: windows, settings: slowStart(), desktops: desktops)
        await h.coordinator.handle(phase: .verified(Self.newEpoch()))
        await h.coordinator.drain()
        #expect(await h.coordinator.restoreNow(dryRun: false).outcome == .noProfile, "до переноса возвращать нечего")

        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
        let adopted = try #require(try newSet(h).activeArrangement)
        #expect(adopted.records.map(\.desktopID) == [nil, nil, nil, D.laptop1], "столы прежних панелей сброшены, стол ноутбука остался")
        let event = try #require(h.events(of: "window.arrangements_adopted").last)
        #expect(event.fields["desktops_kept"] == .int(1) && event.fields["desktops_dropped"] == .int(3), "\(event.fields)")
        #expect(h.desktop.moveCalls.isEmpty)

        let report = await h.coordinator.restoreNow(dryRun: false)
        #expect(report.outcome == .applied && report.moved == 3, "\(report)")
        for (index, slot) in [Fixture.left, Fixture.middle, Fixture.right].enumerated() {
            let expected = w.firstRecords[index].placement.target(onDisplay: Self.newBounds[slot]!)
            let frame = try #require(h.desktop.frame(UInt64(index + 1)))
            #expect(near(frame, expected, 1), "окно \(index + 1) на \(slot) по долям: \(frame) вместо \(expected)")
        }
        #expect(h.desktop.frame(4) == laptopFrame, "окно ноутбука уже на месте")
    }

    // MARK: Файл и журнал

    @Test("Файл окон не записался — ничего не перенесено и в памяти: выбранной нет, призраков нет; файл снова пишется — перенос проходит целиком")
    func unwritableFileAdoptsNothing() async throws {
        let h = try Harness(mode: .shadow, document: world().document, settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        try FileManager.default.removeItem(at: h.storeURL)
        try FileManager.default.createDirectory(at: h.storeURL, withIntermediateDirectories: false)
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .notWritten)
        #expect(await h.coordinator.status().hasPinned == false)
        #expect(await h.coordinator.ghosts().isEmpty)
        try FileManager.default.removeItem(at: h.storeURL)
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted, "в памяти ничего не осталось — повтор переносит")
        #expect(try newSet(h).arrangements.map(\.name) == ["Первая", "Вторая"])
    }

    @Test("В журнале — только числа и метки: сколько расстановок и записей, сколько столов сохранено и сброшено, снят ли автовозврат; ни имён, ни заголовков, ни приложений")
    func journalHasCountsOnly() async throws {
        let h = try Harness(mode: .shadow, document: world().document, settings: slowStart())
        await h.verify(fingerprint: "set-NEW")
        #expect(await h.coordinator.adoptArrangements(from: "set-OLD").outcome == .adopted)
        let event = try #require(h.events(of: "window.arrangements_adopted").last)
        #expect(Set(event.fields.keys) == ["count", "records", "desktops_kept", "desktops_dropped", "auto_cancelled"])
        #expect(event.fields["count"] == .int(2) && event.fields["records"] == .int(6))
        #expect(event.fields["auto_cancelled"] == .bool(true), "автовозврат ждал своего срока (пауза 600 с) — снят")
        let journal = h.events.events.map { "\($0.kind) \($0.fields)" }.joined(separator: "\n")
        for secret in ["Первая", "Вторая", "Один", "Два", "Три", Scenario.app] {
            #expect(!journal.contains(secret), "«\(secret)» в журнале")
        }
    }
}
