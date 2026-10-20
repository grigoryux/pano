import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: перенос призрака и удаление профиля", .timeLimit(.minutes(1)))
struct CoordinatorProfileEditTests {
    private let arranged = Scenario.arranged()
    private let dumped = Scenario.dumped()
    private let frac = CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.4)

    private func savedRecords(_ h: Harness, _ fingerprint: String = "set-A") throws -> [WindowRecord] {
        try #require(h.savedDocument().profile(for: fingerprint)).activeRecords
    }

    // MARK: Перенос призрака

    @Test("Перенос меняет запись: экран и доли берутся как есть, точки пересчитываются от размера экрана; файл записан")
    func movePlacementChangesTheRecordAndTheFile() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let before = try savedRecords(h)
        let target = before[1]  // окно на средней панели
        let moved = await h.coordinator.movePlacement(recordID: target.id, slot: Fixture.right, frac: frac)
        #expect(moved)

        let after = try savedRecords(h)
        let right = Fixture.bounds[Fixture.right]!
        #expect(after.map(\.id) == before.map(\.id), "номера записей прежние")
        #expect(after[1].placement.slot == Fixture.right && after[1].placement.frac == frac)
        #expect(after[1].placement.displaySize == right.size, "размер экрана — нового слота")
        #expect(near(after[1].placement.rel, CGRect(x: 0.25 * right.width, y: 0.1 * right.height, width: 0.5 * right.width, height: 0.4 * right.height)))
        #expect(after[0] == before[0] && after[2] == before[2], "остальные записи не тронуты")
        #expect(after[1].bundleID == target.bundleID && after[1].title == target.title && after[1].ordinal == target.ordinal)

        let ghosts = await h.coordinator.ghosts()
        let ghost = try #require(ghosts.first { $0.id == target.id.uuidString })
        #expect(ghost.slot == Fixture.right && ghost.frac == frac, "призрак уже на новом месте")
    }

    @Test("Закреплённое остаётся закреплённым: правится закреплённый слой, «последнее хорошее» не тронуто")
    func pinnedLayerStaysPinned() async throws {
        let lastGood = Scenario.records()
        let pinned = Scenario.records()
        let h = try Harness(mode: .shadow, document: Scenario.document(lastGood: lastGood, pinned: pinned))
        await h.verify()
        let moved = await h.coordinator.movePlacement(recordID: pinned[0].id, slot: Fixture.laptop, frac: frac)
        #expect(moved)
        let saved = try #require(h.savedDocument().profile(for: "set-A"))
        #expect(saved.pinned?.first?.placement.slot == Fixture.laptop && saved.pinned?.first?.placement.frac == frac)
        #expect(saved.lastGood.map(\.placement) == lastGood.map(\.placement), "последнее хорошее не тронуто")
        let status = await h.coordinator.status()
        #expect(status.hasPinned)
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.allSatisfy { $0.isPinned })
        // Запись «последнего хорошего» не активна: перенести её нельзя.
        let inactive = await h.coordinator.movePlacement(recordID: lastGood[0].id, slot: Fixture.laptop, frac: frac)
        #expect(!inactive)
    }

    @Test("Отказы: набор не подтверждён, записи нет, значения непригодны — ни память, ни файл не меняются")
    func movePlacementRefusals() async throws {
        let h = try Harness(mode: .shadow)
        let id = try savedRecords(h)[0].id
        let early = await h.coordinator.movePlacement(recordID: id, slot: Fixture.left, frac: frac)
        #expect(!early, "набор экранов ещё не подтверждён")
        await h.verify()
        let fileBefore = h.savedDocument()
        let ghostsBefore = await h.coordinator.ghosts()

        let unknown = await h.coordinator.movePlacement(recordID: UUID(), slot: Fixture.left, frac: frac)
        #expect(!unknown, "такой записи нет")
        let invalid = [
            CGRect(x: CGFloat.nan, y: 0, width: 0.3, height: 0.3),
            CGRect(x: 0, y: CGFloat.infinity, width: 0.3, height: 0.3),
            CGRect(x: 0.1, y: 0.1, width: 0, height: 0.3),
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0),
        ]
        for bad in invalid {
            let moved = await h.coordinator.movePlacement(recordID: id, slot: Fixture.left, frac: bad)
            #expect(!moved, "значения \(bad) непригодны")
        }
        #expect(h.savedDocument() == fileBefore)
        let ghostsAfter = await h.coordinator.ghosts()
        #expect(ghostsAfter == ghostsBefore)

        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        let unstable = await h.coordinator.movePlacement(recordID: id, slot: Fixture.left, frac: frac)
        #expect(!unstable, "экраны не подтверждены")
    }

    @Test("Перенос на тот же самый вид — не ошибка и не запись: ничего не меняется")
    func movingToTheSamePlaceIsHarmless() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let record = try savedRecords(h)[0]
        let same = await h.coordinator.movePlacement(recordID: record.id, slot: record.placement.slot, frac: record.placement.frac)
        #expect(same)
        #expect(try savedRecords(h)[0] == record)
    }

    @Test("Экран нового места сейчас не подключён: доли берутся как есть, размер экрана остаётся прежним")
    func slotNotInTheEpochKeepsTheDisplaySize() async throws {
        let h = try Harness(mode: .shadow)
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1, slots: [Fixture.laptop, Fixture.left, Fixture.middle])))
        let record = try savedRecords(h)[0]  // левая
        let moved = await h.coordinator.movePlacement(recordID: record.id, slot: Fixture.right, frac: frac)
        #expect(moved)
        let placement = try savedRecords(h)[0].placement
        let left = Fixture.bounds[Fixture.left]!.size
        #expect(placement.slot == Fixture.right && placement.frac == frac)
        #expect(placement.displaySize == record.placement.displaySize && placement.displaySize == left)
        #expect(near(placement.rel, CGRect(x: 0.25 * left.width, y: 0.1 * left.height, width: 0.5 * left.width, height: 0.4 * left.height)))
    }

    @Test("Следующий возврат целится в новое место")
    func nextRestoreAimsAtTheNewPlace() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let record = try savedRecords(h)[0]  // левая
        let wanted = CGRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5)
        let moved = await h.coordinator.movePlacement(recordID: record.id, slot: Fixture.middle, frac: wanted)
        #expect(moved)
        let plan = try #require(await h.coordinator.restoreNow(dryRun: true).plan)
        let move = try #require(plan.moves.first { $0.recordID == record.id })
        let middle = Fixture.bounds[Fixture.middle]!
        let expected = CGRect(x: middle.minX + 0.5 * middle.width, y: middle.minY + 0.25 * middle.height, width: 0.25 * middle.width, height: 0.5 * middle.height)
        #expect(near(move.to, expected))
    }

    @Test("Окно стояло на месте, призрака перенесли — теперь «сдвинет», остальные не меняются")
    func movedGhostOfAWindowInPlaceWillMove() async throws {
        let h = try Harness(mode: .shadow, windows: arranged)
        await h.verify()
        let planned = await h.coordinator.ghosts()
        #expect(planned.allSatisfy { $0.state == .inPlace })
        let moved = await h.coordinator.movePlacement(recordID: UUID(uuidString: planned[0].id)!, slot: Fixture.left, frac: frac)
        #expect(moved)
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.map(\.state) == [.willMove, .inPlace, .inPlace])
    }

    @Test("Запись в файл не удалась: перенос и удаление отказывают и ничего не меняют в памяти")
    func failedWriteRollsBack() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        let id = try savedRecords(h)[0].id
        let ghostsBefore = await h.coordinator.ghosts()
        // Файл окон подменён папкой: временный файл рядом создаётся, а переименовать его в файл нельзя — запись не удаётся.
        try FileManager.default.removeItem(at: h.storeURL)
        try FileManager.default.createDirectory(at: h.storeURL, withIntermediateDirectories: false)

        let moved = await h.coordinator.movePlacement(recordID: id, slot: Fixture.right, frac: frac)
        #expect(!moved)
        let deleted = await h.coordinator.deleteProfile(fingerprint: "set-A")
        #expect(!deleted)
        let ghostsAfter = await h.coordinator.ghosts()
        #expect(ghostsAfter == ghostsBefore, "в памяти прежнее")
        let status = await h.coordinator.status()
        #expect(status.profileRecords == 3)
        #expect(h.events(of: "window.store_error").count == 2)
    }

    @Test("Файл записан более новой версией: перенос и удаление отказывают, файл и память не тронуты")
    func readOnlyStoreRefusesEdits() async throws {
        let foreign = #"{"schemaVersion":2,"profiles":{},"extra":[1,2,3]}"#
        let h = try Harness(mode: .shadow, document: nil, windows: arranged, rawStoreContents: foreign)
        await h.verify()
        for _ in 0..<15 { await h.tickAfter() }  // в памяти снимки идут
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.count == 3)
        let id = try #require(UUID(uuidString: ghosts[0].id))
        let moved = await h.coordinator.movePlacement(recordID: id, slot: Fixture.left, frac: frac)
        #expect(!moved)
        let deleted = await h.coordinator.deleteProfile(fingerprint: "set-A")
        #expect(!deleted)
        let ghostsAfter = await h.coordinator.ghosts()
        #expect(ghostsAfter == ghosts)
        #expect(try String(contentsOf: h.storeURL, encoding: .utf8) == foreign, "файл остался как был")
    }

    // MARK: Удаление профиля

    private func twoProfiles() -> WindowsDocument {
        var document = Scenario.document(fingerprint: "set-A")
        document.withProfile(for: "set-B") { $0.updateLastGood(Scenario.records(), at: Harness.startDate) }
        return document
    }

    @Test("Удаление убирает профиль и из памяти, и из файла; профиль другого набора и текущее состояние не затрагиваются")
    func deleteProfileRemovesFromMemoryAndFile() async throws {
        let h = try Harness(mode: .shadow, document: twoProfiles())
        await h.verify()
        let ghostsBefore = await h.coordinator.ghosts()
        let deleted = await h.coordinator.deleteProfile(fingerprint: "set-B")
        #expect(deleted)
        #expect(h.savedDocument().profile(for: "set-B") == nil)
        #expect(h.savedDocument().profile(for: "set-A") != nil)
        let status = await h.coordinator.status()
        #expect(status.profileRecords == 3 && status.epoch == 1)
        let ghostsAfter = await h.coordinator.ghosts()
        #expect(ghostsAfter == ghostsBefore, "чужой профиль текущее состояние не трогает")
        #expect(h.events(of: "window.profile_deleted").first?.fields["current"] == .bool(false))

        // Координатор перезаписывает файл целиком из памяти: удалённый профиль не воскресает.
        let save = await h.coordinator.saveNow(pinned: true)
        #expect(save.outcome == .saved)
        #expect(h.savedDocument().profile(for: "set-B") == nil)
        let again = await h.coordinator.deleteProfile(fingerprint: "set-B")
        #expect(!again, "второго такого профиля нет")
    }

    @Test("Почему профиль нельзя убрать из файла снаружи: следующая запись координатора вернула бы его из памяти")
    func deletingInTheFileFromOutsideDoesNotSurvive() async throws {
        let h = try Harness(mode: .shadow, document: twoProfiles())
        await h.verify()
        var outside = h.savedDocument()
        outside.profiles["set-B"] = nil
        try WindowsStore(url: h.storeURL).save(outside)
        #expect(h.savedDocument().profile(for: "set-B") == nil)
        let save = await h.coordinator.saveNow(pinned: true)
        #expect(save.outcome == .saved)
        #expect(h.savedDocument().profile(for: "set-B") != nil, "координатор держит документ в памяти и пишет его целиком")
    }

    @Test("Удаление профиля ТЕКУЩЕГО набора сбрасывает связанное: призраки, отложенные, журнал отмены, статус")
    func deleteCurrentProfileResetsRelatedState() async throws {
        let late = Fixture.record("com.example.late", title: "Позже", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 50, y: 60, width: 700, height: 500))
        let h = try Harness(mode: .active, document: Scenario.document(lastGood: Scenario.records() + [late]))
        await h.verify()
        let before = await h.coordinator.status()
        #expect(before.canUndo && before.pendingCount == 1 && before.profileRecords == 4)
        let ghosts = await h.coordinator.ghosts()
        #expect(ghosts.count == 4)

        let deleted = await h.coordinator.deleteProfile(fingerprint: "set-A")
        #expect(deleted)
        let status = await h.coordinator.status()
        #expect(status.profileRecords == 0 && !status.hasPinned)
        #expect(status.pendingCount == 0, "очередь отложенных относилась к удалённому профилю")
        #expect(!status.canUndo, "журнал отмены относился к удалённому профилю")
        #expect(status.restoring == nil)
        #expect(status.epoch == 1 && status.mode == .active, "набор экранов и режим прежние")
        let afterGhosts = await h.coordinator.ghosts()
        #expect(afterGhosts.isEmpty)
        #expect(await h.coordinator.ghostStateCount == 0)
        #expect(h.savedDocument().profile(for: "set-A") == nil)
        #expect(h.events(of: "window.profile_deleted").first?.fields["current"] == .bool(true))

        let restore = await h.coordinator.restoreNow(dryRun: true)
        #expect(restore.outcome == .noProfile)
        let undo = await h.coordinator.undoLastRestore()
        #expect(undo.outcome == .nothingToUndo)
    }

    @Test("Удаление текущего профиля посреди возврата прерывает проход: остальные окна не двигаются, журнал отмены не пополняется")
    func deleteCurrentProfileAbortsTheRunningPass() async throws {
        let h = try Harness(mode: .active)
        await h.desktop.moveLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        await h.desktop.moveLatch.waitForArrival()  // первое перемещение началось и ждёт
        let deleted = await h.coordinator.deleteProfile(fingerprint: "set-A")
        #expect(deleted)
        await h.desktop.moveLatch.open()
        await h.coordinator.waitForIdle()
        #expect(h.desktop.moveCalls.count == 1, "второе и третье окно не тронуты")
        #expect(h.events(of: "window.restore").first?.fields["aborted"] == .bool(true))
        let status = await h.coordinator.status()
        #expect(!status.canUndo && status.restoring == nil && status.profileRecords == 0)
    }
}
