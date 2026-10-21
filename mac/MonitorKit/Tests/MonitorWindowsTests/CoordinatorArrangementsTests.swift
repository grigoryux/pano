import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: несколько расстановок на набор экранов", .timeLimit(.minutes(1)))
struct CoordinatorArrangementsTests {
    private typealias D = DesksFixture
    private let notes = "com.example.notes"
    /// Где окно заметок стоит в «Работе», в «Монтаже» и в «последнем хорошем» (средняя панель).
    private let placeA = Fixture.frame(on: Fixture.middle, x: 100, y: 100, width: 900, height: 700)
    private let placeB = Fixture.frame(on: Fixture.middle, x: 1000, y: 400, width: 900, height: 700)
    private let placeLastGood = Fixture.frame(on: Fixture.middle, x: 500, y: 250, width: 900, height: 700)
    /// Куда окно сгребла macOS.
    private let dumped = Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 900, height: 700)

    private func notesRecord(_ frame: CGRect) -> WindowRecord {
        Fixture.record(notes, title: "Заметки", slot: Fixture.middle, frame: frame)
    }

    private func notesWindow(_ frame: CGRect) -> LiveWindow {
        Fixture.live(1, notes, title: "Заметки", frame: frame, pid: 501)
    }

    /// Набор с двумя расстановками «Работа» (окно в A) и «Монтаж» (окно в B); выбрана `selected`; «последнее хорошее» — по желанию.
    private struct World {
        var document: WindowsDocument
        var work: String
        var edit: String
        var workRecord: WindowRecord
        var editRecord: WindowRecord
    }

    private func world(selected: Int = 0, lastGood: [WindowRecord] = []) -> World {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.updateLastGood(lastGood, at: Harness.startDate)
        let workRecord = notesRecord(placeA)
        let editRecord = notesRecord(placeB)
        let work = profile.addArrangement(named: "Работа", records: [workRecord], at: Harness.startDate)!
        let edit = profile.addArrangement(named: "Монтаж", records: [editRecord], at: Harness.startDate)!
        profile.selectArrangement(selected == 0 ? work : edit)
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        return World(document: document, work: work, edit: edit, workRecord: workRecord, editRecord: editRecord)
    }

    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    private func saved(_ h: Harness) throws -> WindowProfile {
        try #require(h.savedDocument().profile(for: "set-A"))
    }

    // MARK: «Запомнить» и «Запомнить как новую»

    @Test("«Запомнить» обновляет ВЫБРАННУЮ расстановку и не трогает другую")
    func saveUpdatesTheSelectedOnly() async throws {
        let w = world(selected: 1)
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeLastGood)], settings: slowStart())
        await h.verify()
        let report = await h.coordinator.saveNow(pinned: true)
        #expect(report.outcome == .saved && report.records == 1)
        let profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Работа", "Монтаж"])
        #expect(profile.activeArrangementID == w.edit, "выбранная та же")
        #expect(profile.arrangements[0].records == [w.workRecord], "«Работа» не тронута")
        #expect(profile.arrangements[1].records.map(\.placement.rel.origin) == [notesRecord(placeLastGood).placement.rel.origin], "«Монтаж» — снимок")
    }

    @Test("«Запомнить» без расстановок создаёт первую — «Расстановка 1», выбранную")
    func firstSaveCreatesTheFirstArrangement() async throws {
        let h = try Harness(mode: .shadow, document: nil, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        #expect(await h.coordinator.saveNow(pinned: true).outcome == .saved)
        let profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Расстановка 1"])
        #expect(profile.activeArrangementID == profile.arrangements.first?.id)
    }

    @Test("«Запомнить как новую» — новая расстановка в конце списка и выбрана; прежние целы; в журнале — числа, без имён")
    func saveAsNewAddsAndSelects() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeLastGood)], settings: slowStart())
        await h.verify()
        let report = await h.coordinator.saveNewArrangement(named: "  Вечер  ")
        #expect(report.outcome == .saved && report.records == 1)
        let profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Работа", "Монтаж", "Вечер"])
        #expect(profile.activeArrangement?.name == "Вечер")
        #expect(profile.arrangements[0].records == [w.workRecord] && profile.arrangements[1].records == [w.editRecord], "прежние целы")
        let event = try #require(h.events(of: "window.arrangement_saved").last)
        #expect(event.fields["arrangements"] == .int(3) && event.fields["records"] == .int(1))
    }

    @Test("«Как новую» выбирает новую — отложенные прежней сброшены (в новой этой записи нет)")
    func saveAsNewResetsThePreviousPending() async throws {
        let w = world()
        // Заметки не запущены, а окно другого приложения на экране: запись «Работы» отложена, снимок новой — без неё.
        let other = Fixture.live(5, "com.example.mail", title: "Почта", frame: placeB, pid: 600)
        let h = try Harness(mode: .shadow, document: w.document, windows: [other])
        await h.verify()
        #expect(await h.coordinator.status().pendingCount == 1)
        #expect(await h.coordinator.saveNewArrangement(named: "Вечер").outcome == .saved)
        #expect(await h.coordinator.status().pendingCount == 0)
    }

    @Test("Файл окон не записался: выбор, переименование и удаление — отказ, и в памяти всё как было (следующая запись файла не уносит несостоявшееся)")
    func unwritableFileChangesNothing() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        try FileManager.default.removeItem(at: h.storeURL)
        try FileManager.default.createDirectory(at: h.storeURL, withIntermediateDirectories: false)
        #expect(await h.coordinator.selectArrangement(w.edit) == .notWritten)
        #expect(await h.coordinator.ghosts().map(\.id) == [w.workRecord.id.uuidString], "выбрана по-прежнему «Работа»")
        #expect(await h.coordinator.renameArrangement(w.work, to: "Не сохранилось") == .notWritten)
        #expect(await h.coordinator.deleteArrangement(w.edit) == .notWritten)
        try FileManager.default.removeItem(at: h.storeURL)
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)  // файл снова пишется: документ целиком
        let profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Работа", "Монтаж"], "несостоявшиеся переименование и удаление не записаны")
    }

    @Test("«Как новую» без имени — «Расстановка N»; имя длиннее 40 знаков — отказ до опроса окон; набор не подтверждён — отказ")
    func saveAsNewRefusals() async throws {
        let none = try Harness(mode: .shadow, document: nil, windows: [notesWindow(placeA)], settings: slowStart())
        #expect(await none.coordinator.saveNewArrangement(named: "Вечер").outcome == .displaysNotVerified)

        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        let scans = h.desktop.scanCount
        #expect(await h.coordinator.saveNewArrangement(named: String(repeating: "ж", count: 41)).outcome == .nameTooLong)
        #expect(h.desktop.scanCount == scans, "окна не опрашивались")
        #expect(try saved(h).arrangements.count == 2)
        #expect(await h.coordinator.saveNewArrangement(named: "   ").outcome == .saved)
        #expect(try saved(h).activeArrangement?.name == "Расстановка 3", "без имени — по порядковому номеру новой")
    }

    @Test("«Как новую»: окна неоткрытого стола переносятся из ВЫБРАННОЙ расстановки копиями (свои номера), выбранная цела; стол сменился посреди опроса — отказ")
    func saveAsNewCarriesHiddenDesktopsAsCopies() async throws {
        let desktops = FakeDesktops()
        let chat = "com.example.chat"
        let chatPlace = Fixture.frame(on: Fixture.right, x: 50, y: 100, width: 1280, height: 785)
        var onSecond = Fixture.record(chat, title: "Чат", volatile: true, slot: Fixture.right, frame: chatPlace)
        onSecond.desktopID = D.right2
        var profile = WindowProfile(fingerprint: "set-A")
        let selected = profile.addArrangement(named: "Работа", records: [onSecond], at: Harness.startDate)!
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        let twin = Fixture.live(1, chat, title: "Чат", frame: Fixture.frame(on: Fixture.right, x: 1000, y: 600, width: 1280, height: 785), pid: 300)
        let h = try Harness(mode: .shadow, document: document, windows: [twin], settings: slowStart(), desktops: desktops)
        h.desktop.setCGOnly([CGOnlyWindow(number: 50, pid: 300, bundleID: chat, bounds: chatPlace, classification: .otherSpace)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.verify()
        #expect(await h.coordinator.saveNewArrangement(named: "Вечер").outcome == .saved)
        let stored = try saved(h)
        let fresh = try #require(stored.activeArrangement)
        #expect(fresh.records.count == 2, "снимок открытого стола + запись неоткрытого")
        let carried = try #require(fresh.records.first { $0.desktopID == D.right2 })
        #expect(carried.id != onSecond.id, "копия под своим номером")
        #expect(stored.arrangements.first { $0.id == selected }?.records == [onSecond], "выбранная прежде — цела")

        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNewArrangement(named: "Ночь") }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))
        await h.desktop.scanLatch.open()
        let refused = await saving.value
        #expect(refused.outcome == .aborted && refused.desktopChanged)
        #expect(try saved(h).arrangements.count == 2, "новой расстановки нет")
    }

    @Test("«Как новую»: неоткрытые столы переносятся из расстановки, выбранной, когда нажали кнопку, даже если посреди опроса выбрали другую")
    func saveAsNewCarriesFromTheArrangementSelectedAtTheStart() async throws {
        let desktops = FakeDesktops()
        let chat = "com.example.chat"
        let chatPlace = Fixture.frame(on: Fixture.right, x: 50, y: 100, width: 1280, height: 785)
        var onSecond = Fixture.record(chat, title: "Чат", volatile: true, slot: Fixture.right, frame: chatPlace)
        onSecond.desktopID = D.right2
        var profile = WindowProfile(fingerprint: "set-A")
        let work = profile.addArrangement(named: "Работа", records: [onSecond], at: Harness.startDate)!
        let edit = profile.addArrangement(named: "Монтаж", records: [notesRecord(placeB)], at: Harness.startDate)!
        profile.selectArrangement(work)
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        let twin = Fixture.live(1, chat, title: "Чат", frame: Fixture.frame(on: Fixture.right, x: 1000, y: 600, width: 1280, height: 785), pid: 300)
        let h = try Harness(mode: .shadow, document: document, windows: [twin], settings: slowStart(), desktops: desktops)
        h.desktop.setCGOnly([CGOnlyWindow(number: 50, pid: 300, bundleID: chat, bounds: chatPlace, classification: .otherSpace)])
        desktops.setAnswers([1: [D.right1], 50: [D.right2]])
        await h.verify()
        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNewArrangement(named: "Вечер") }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.selectArrangement(edit) == .done)  // посреди опроса выбрали «Монтаж» — в нём стола 2 нет
        await h.desktop.scanLatch.open()
        #expect(await saving.value.outcome == .saved)
        let fresh = try #require(try saved(h).activeArrangement)
        #expect(fresh.name == "Вечер")
        #expect(fresh.records.contains { $0.desktopID == D.right2 }, "окно стола 2 перенесено из «Работы»")
    }

    // MARK: Выбор

    @Test("Выбор другой расстановки окна НЕ двигает; «Вернуть» ставит окна выбранной; после переподключения автовозврат ставит выбранную")
    func selectionDrivesRestoreAndAutoRestore() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(placeA)])
        await h.verify()
        #expect(h.desktop.moveCalls.isEmpty, "окно уже на месте «Работы»")
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        #expect(h.desktop.moveCalls.isEmpty, "выбор окна не двигает")
        #expect(try saved(h).activeArrangementID == w.edit, "выбор записан в файл")
        _ = await h.coordinator.restoreNow(dryRun: false)
        #expect(near(try #require(h.desktop.frame(1)), placeB), "«Вернуть» поставил окно «Монтажа»")

        #expect(await h.coordinator.selectArrangement(w.work) == .done)
        await h.coordinator.handle(phase: .unstable(since: Harness.startDate))
        h.desktop.setFrame(1, dumped)
        await h.verify(2)
        #expect(near(try #require(h.desktop.frame(1)), placeA), "после переподключения вернулась выбранная «Работа»")
    }

    @Test("Выбор, пока ждёт проверка прежнего возврата: проверка отменена — окна по новой расстановке сами не едут")
    func selectionCancelsThePendingVerification() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)])
        await h.verify()
        #expect(h.desktop.moveCalls.count == 1, "возврат «Работы»")
        #expect(await h.coordinator.placedHandleCount == 1)
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        #expect(await h.coordinator.placedHandleCount == 0, "«поставлено нами» прежней забыто")
        let scans = h.desktop.scanCount
        await h.advance(.seconds(5))  // проверка через 3 с отменена
        #expect(h.desktop.scanCount == scans, "проверка отменена, а не прервана после опроса")
        #expect(h.desktop.moveCalls.count == 1)
        #expect(near(try #require(h.desktop.frame(1)), placeA))
    }

    @Test("Выбор во время идущего «Вернуть»: проверка прежнего возврата, отложенная до конца прохода, выброшена — по новой расстановке окна сами не едут")
    func selectionDropsADeferredVerification() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)])
        await h.verify()  // автовозврат «Работы»; проверка — через 3 с
        #expect(h.desktop.moveCalls.count == 1)
        h.desktop.setFrame(1, dumped)  // окно снова съехало
        await h.desktop.moveLatch.close()
        let manual = Task { await h.coordinator.restoreNow(dryRun: false) }
        #expect(await h.desktop.moveLatch.held(within: .seconds(10)), "«Вернуть» встал на перемещении")
        await h.clock.advance(by: .seconds(3))  // срок проверки: проход идёт — проверка откладывается до его конца
        let deadline = Date().addingTimeInterval(10)
        while h.events(of: "window.restore_busy").isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!h.events(of: "window.restore_busy").isEmpty, "проверка пришла во время прохода и отложена")
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        let scans = h.desktop.scanCount
        await h.desktop.moveLatch.open()
        _ = await manual.value
        await h.coordinator.drain()
        await h.advance(.seconds(5))  // дольше срока проверки (3 с), в том числе той, что назначил бы конец «Вернуть»
        #expect(h.desktop.moveCalls.count == 2, "ни отложенная, ни новая проверка не двинули окно по «Монтажу»")
        #expect(near(try #require(h.desktop.frame(1)), placeA))
        #expect(h.desktop.scanCount == scans, "отложенная проверка выброшена, а не прервана после опроса")
    }

    // MARK: Проход, шедший в момент смены выбранной (проверка П1–П3)

    @Test("П1: «Вернуть» двигает окна, владелец выбирает «Монтаж» — через 5 с окна НЕ встают по «Монтажу» (проверка «Работы» не назначена); «поставлено нами» прежней не остаётся")
    func selectionDuringManualRestore() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)], settings: slowStart())
        await h.verify()
        await h.desktop.moveLatch.close()
        let manual = Task { await h.coordinator.restoreNow(dryRun: false) }
        #expect(await h.desktop.moveLatch.held(within: .seconds(10)), "«Вернуть» двигает окно «Работы»")
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        await h.desktop.moveLatch.open()
        _ = await manual.value
        let scans = h.desktop.scanCount
        await h.advance(.seconds(5))
        #expect(h.desktop.moveCalls.count == 1, "после выбора окна сами не ехали")
        #expect(h.desktop.scanCount == scans, "проверка «Работы» даже не назначена — окна не опрашивались")
        #expect(near(try #require(h.desktop.frame(1)), placeA))
        #expect(await h.coordinator.placedHandleCount == 0, "окно, вставшее уже после выбора, — не «поставлено нами» для записи прежней")
    }

    @Test("П2: автовозврат после пробуждения двигает окна, владелец удаляет выбранную — через 5 с окна НЕ встают по соседней")
    func deletionDuringAutoRestore() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)])
        await h.desktop.moveLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))  // автовозврат «Работы»
        #expect(await h.desktop.moveLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.deleteArrangement(w.work) == .done)
        await h.desktop.moveLatch.open()
        await h.coordinator.drain()
        let scans = h.desktop.scanCount
        await h.advance(.seconds(5))
        #expect(h.desktop.scanCount == scans, "проверка удалённой «Работы» не назначена")
        #expect(h.desktop.moveCalls.count == 1, "соседняя «Монтаж» выбрана, но окна сами по ней не ехали")
        #expect(try saved(h).activeArrangementID == w.edit)
    }

    @Test("П3: выбор, пока проверка прежнего возврата опрашивает окна, — проверка окна по новой расстановке не ставит")
    func selectionDuringVerificationScan() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)])
        await h.verify()  // автовозврат «Работы»; проверка — через 3 с
        #expect(h.desktop.moveCalls.count == 1)
        await h.desktop.scanLatch.close()
        await h.clock.advance(by: .seconds(3))
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)), "проверка опрашивает окна")
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        await h.desktop.scanLatch.open()
        // Таймер проверки снят выбором, и `drain` её проход уже не ждёт: ждём сам проход (со сроком).
        let finished = await finishes(within: 10) { await h.coordinator.waitForIdle() }
        #expect(finished, "проход проверки закончился")
        await h.advance(.seconds(5))
        #expect(h.desktop.moveCalls.count == 1, "проверка «Работы» окна по «Монтажу» не двигала")
        #expect(near(try #require(h.desktop.frame(1)), placeA))
        #expect(h.events(of: "window.restore_skipped").contains { $0.fields["reason"] == .string("arrangement_changed") })
    }

    @Test("Автовозврат, отложенный из-за смены стола посреди опроса, переживает выбор другой расстановки и возвращает выбранную")
    func postponedAutoRestoreSurvivesSelection() async throws {
        let desktops = FakeDesktops()
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)], desktops: desktops)
        await h.desktop.scanLatch.close()
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        desktops.set(D.reading(currents: [Fixture.right: D.right2]))  // стол сменился посреди опроса
        await h.desktop.scanLatch.open()
        await h.coordinator.drain()
        #expect(h.events(of: "window.restore_postponed").last?.fields["retry"] == .bool(true))
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        await h.advance(.milliseconds(500))
        #expect(near(try #require(h.desktop.frame(1)), placeB), "отложенный автовозврат вернул выбранную «Монтаж»")
    }

    // MARK: «Запомнить» и «как новую»: файл и выбранная до опроса

    @Test("Файл окон не записался: «Запомнить» и «как новую» — «не записано», в памяти всё как было (выбрана прежняя, её записи прежние, привязанное не сброшено)")
    func unwritableFileSavesNothing() async throws {
        let w = world()
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(dumped)], settings: slowStart())
        await h.verify()
        _ = await h.coordinator.restoreNow(dryRun: false)  // окно «Работы» на месте, «поставлено нами»
        #expect(await h.coordinator.placedHandleCount == 1)
        h.desktop.setFrame(1, placeLastGood)
        try FileManager.default.removeItem(at: h.storeURL)
        try FileManager.default.createDirectory(at: h.storeURL, withIntermediateDirectories: false)
        #expect(await h.coordinator.saveNewArrangement(named: "Вечер").outcome == .notWritten)
        #expect(await h.coordinator.ghosts().map(\.id) == [w.workRecord.id.uuidString], "выбрана по-прежнему «Работа»")
        #expect(await h.coordinator.placedHandleCount == 1, "привязанное к «Работе» не сброшено")
        #expect(await h.coordinator.saveNow(pinned: true).outcome == .notWritten)
        #expect(await h.coordinator.ghosts().map(\.id) == [w.workRecord.id.uuidString], "записи «Работы» прежние")
        try FileManager.default.removeItem(at: h.storeURL)
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)  // файл снова пишется: документ целиком
        let profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Работа", "Монтаж"], "несостоявшаяся новая не записана")
        #expect(profile.arrangements[0].records == [w.workRecord], "несостоявшееся «Запомнить» не записано")
    }

    @Test("«Запомнить» пишет в расстановку, выбранную, когда нажали кнопку, даже если посреди опроса выбрали другую; её удалили посреди опроса — ничего не запомнено")
    func saveTargetsTheArrangementSelectedAtTheStart() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeLastGood)], settings: slowStart())
        await h.verify()
        await h.desktop.scanLatch.close()
        let saving = Task { await h.coordinator.saveNow(pinned: true) }
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.selectArrangement(w.edit) == .done)
        await h.desktop.scanLatch.open()
        #expect(await saving.value.outcome == .saved)
        var profile = try saved(h)
        #expect(profile.activeArrangementID == w.edit, "выбор владельца не тронут")
        #expect(profile.arrangements[1].records == [w.editRecord], "«Монтаж» не тронут")
        #expect(profile.arrangements[0].records.map(\.placement.rel.origin) == [notesRecord(placeLastGood).placement.rel.origin], "запомнена «Работа»")

        await h.desktop.scanLatch.close()
        let gone = Task { await h.coordinator.saveNow(pinned: true) }  // запоминаем «Монтаж»
        #expect(await h.desktop.scanLatch.held(within: .seconds(10)))
        #expect(await h.coordinator.deleteArrangement(w.edit) == .done)
        await h.desktop.scanLatch.open()
        #expect(await gone.value.outcome == .arrangementGone)
        profile = try saved(h)
        #expect(profile.arrangements.map(\.name) == ["Работа"], "удалённая не воскресла, в другую не записано")
        #expect(profile.arrangements[0].records.map(\.placement.rel.origin) == [notesRecord(placeLastGood).placement.rel.origin])
    }

    @Test("Выбор сбрасывает привязанное к прежней: отложенные, рамки «не на месте», «поставлено нами»; призраки и рамки — новой")
    func selectionResetsThePreviousArrangement() async throws {
        let desktops = FakeDesktops()
        let chat = "com.example.chat"
        let chatPlace = Fixture.frame(on: Fixture.right, x: 50, y: 100, width: 1280, height: 785)
        var chatOnSecond = Fixture.record(chat, title: "Чат", volatile: true, slot: Fixture.right, frame: chatPlace)
        chatOnSecond.desktopID = D.right2
        var notesHere = notesRecord(placeA)
        notesHere.desktopID = D.middle1
        var notesThere = notesRecord(placeB)
        notesThere.desktopID = D.middle1
        var profile = WindowProfile(fingerprint: "set-A")
        let work = profile.addArrangement(named: "Работа", records: [chatOnSecond, notesHere], at: Harness.startDate)!
        let edit = profile.addArrangement(named: "Монтаж", records: [notesThere], at: Harness.startDate)!
        profile.selectArrangement(work)
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        let twin = Fixture.live(2, chat, title: "Чат", frame: Fixture.frame(on: Fixture.right, x: 1000, y: 600, width: 1280, height: 785), pid: 300)
        let h = try Harness(mode: .shadow, document: document, windows: [notesWindow(placeB), twin], desktops: desktops)
        h.desktop.setCGOnly([CGOnlyWindow(number: 50, pid: 300, bundleID: chat, bounds: chatPlace, classification: .otherSpace)])
        desktops.setAnswers([1: [D.middle1], 2: [D.right1], 50: [D.right2]])
        await h.coordinator.setDesksWatched(true)
        await h.verify()
        await h.coordinator.refreshDesks()
        #expect(await h.coordinator.status().pendingCount == 1, "чат «Работы» ждёт стол 2")
        #expect(await h.coordinator.desks().windows.first { $0.number == 1 }?.misplacedGhostID == notesHere.id.uuidString, "заметки не на месте «Работы»")
        #expect(await h.coordinator.pairedWindowNumber(for: notesHere.id) == 1, "окно заметок — «то же окно» записи «Работы»")

        #expect(await h.coordinator.selectArrangement(edit) == .done)
        #expect(await h.coordinator.status().pendingCount == 0, "отложенные прежней сброшены")
        #expect(await h.coordinator.pairedWindowNumber(for: notesHere.id) == nil, "«то же окно» прежней забыто")
        #expect(await h.coordinator.pairedWindowNumber(for: notesThere.id) == 1, "и найдено для новой — по последнему опросу")
        #expect(await h.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil }, "окно на месте «Монтажа» — рамки нет")
        #expect(await h.coordinator.ghosts().map(\.id) == [notesThere.id.uuidString])
        #expect(await h.coordinator.ghosts().first?.state == .inPlace, "призрак новой — по последнему опросу, без нового")
        #expect(h.desktop.moveCalls.isEmpty)
    }

    @Test("Выбор после сна (свежего опроса в этом поколении нет): рамки прежней расстановки не остаются")
    func selectionWithoutAFreshScanDropsOldFrames() async throws {
        let desktops = FakeDesktops()
        var here = notesRecord(placeA)
        here.desktopID = D.middle1
        var profile = WindowProfile(fingerprint: "set-A")
        let work = profile.addArrangement(named: "Работа", records: [here], at: Harness.startDate)!
        let edit = profile.addArrangement(named: "Монтаж", records: [notesRecord(placeB)], at: Harness.startDate)!
        profile.selectArrangement(work)
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        let h = try Harness(mode: .shadow, document: document, windows: [notesWindow(placeB)], desktops: desktops)
        desktops.setAnswers([1: [D.middle1]])
        await h.coordinator.setDesksWatched(true)
        await h.verify()
        await h.coordinator.refreshDesks()
        #expect(await h.coordinator.desks().windows.first?.misplacedGhostID == here.id.uuidString)
        await h.coordinator.handle(trigger: .willSleep)
        #expect(await h.coordinator.selectArrangement(edit) == .done)
        #expect(await h.coordinator.desks().windows.allSatisfy { $0.misplacedGhostID == nil })
    }

    @Test("Выбор: уже выбранная — менять нечего; такой нет — отказ; выбор у другого набора экранов — только запись, текущий не трогается")
    func selectionEdges() async throws {
        var w = world()
        var other = WindowProfile(fingerprint: "set-B")
        let x = other.addArrangement(named: "Дом", records: [notesRecord(placeA)], at: Harness.startDate)!
        let y = other.addArrangement(named: "Гости", records: [notesRecord(placeB)], at: Harness.startDate)!
        other.selectArrangement(x)
        w.document.profiles["set-B"] = other
        let h = try Harness(mode: .shadow, document: w.document, windows: [])  // заметки не запущены: запись текущего набора отложена
        await h.verify()
        #expect(await h.coordinator.status().pendingCount == 1)
        #expect(await h.coordinator.selectArrangement(w.work) == .unchanged)
        #expect(await h.coordinator.selectArrangement("нет-такой") == .notFound)
        #expect(await h.coordinator.selectArrangement(y) == .done)
        let document = h.savedDocument()
        #expect(await h.coordinator.status().pendingCount == 1, "выбор у другого набора отложенные текущего не трогает")
        #expect(document.profile(for: "set-B")?.activeArrangementID == y)
        #expect(document.profile(for: "set-A")?.activeArrangementID == w.work)
        #expect(h.events(of: "window.arrangement_selected").last?.fields["current"] == .bool(false))
    }

    // MARK: Переименование и удаление

    @Test("Переименование: имя обрезается и пишется в файл; пустое, длиннее 40 знаков, то же и неизвестная — отказы, файл не меняется")
    func renaming() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        #expect(await h.coordinator.renameArrangement(w.edit, to: "  Видео ") == .done)
        #expect(try saved(h).arrangements.map(\.name) == ["Работа", "Видео"])
        #expect(await h.coordinator.renameArrangement(w.edit, to: "  ") == .emptyName)
        #expect(await h.coordinator.renameArrangement(w.edit, to: String(repeating: "я", count: 41)) == .nameTooLong)
        #expect(await h.coordinator.renameArrangement(w.edit, to: "Видео") == .unchanged)
        #expect(await h.coordinator.renameArrangement("нет-такой", to: "Дом") == .notFound)
        #expect(try saved(h).arrangements.map(\.name) == ["Работа", "Видео"])
    }

    @Test("Удаление выбранной — выбрана соседняя, «Вернуть» ставит её окна; удаление последней — возврат по «последнему хорошему»")
    func deletingTheSelected() async throws {
        let w = world(selected: 1, lastGood: [notesRecord(placeLastGood)])
        let h = try Harness(mode: .active, document: w.document, windows: [notesWindow(placeB)], settings: slowStart())
        await h.verify()
        #expect(await h.coordinator.deleteArrangement(w.edit) == .done)
        #expect(try saved(h).activeArrangementID == w.work, "у «Монтажа» нет следующей — выбрана предыдущая")
        _ = await h.coordinator.restoreNow(dryRun: false)
        #expect(near(try #require(h.desktop.frame(1)), placeA))
        #expect(await h.coordinator.placedHandleCount == 1)
        #expect(await h.coordinator.deleteArrangement(w.work) == .done)
        #expect(await h.coordinator.placedHandleCount == 0, "удалили выбранную — привязанное к её записям забыто")
        let profile = try saved(h)
        #expect(profile.arrangements.isEmpty && profile.activeLayer == .lastGood)
        _ = await h.coordinator.restoreNow(dryRun: false)
        #expect(near(try #require(h.desktop.frame(1)), placeLastGood), "расстановок нет — возврат по «последнему хорошему»")
        #expect(await h.coordinator.deleteArrangement(w.work) == .notFound)
        #expect(h.events(of: "window.arrangement_deleted").map { $0.fields["arrangements"] } == [.int(1), .int(0)])
    }

    @Test("Перенос призрака правит запись ВЫБРАННОЙ расстановки; другая не меняется, время запоминания прежнее")
    func ghostMoveEditsTheSelected() async throws {
        let w = world(selected: 1)
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        #expect(await h.coordinator.movePlacement(recordID: w.editRecord.id, slot: Fixture.left, frac: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4)))
        let profile = try saved(h)
        #expect(profile.arrangements[1].records.first?.placement.slot == Fixture.left)
        #expect(profile.arrangements[1].savedAt == Harness.startDate)
        #expect(profile.arrangements[0].records == [w.workRecord])
        #expect(await h.coordinator.movePlacement(recordID: w.workRecord.id, slot: Fixture.left, frac: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4)) == false,
                "запись невыбранной — не призрак холста")
    }

    // MARK: Приватность

    @Test("Имена расстановок — текст владельца: в файле окон есть, в журнале нет ни в одном поле")
    func namesNeverReachTheJournal() async throws {
        let w = world()
        let h = try Harness(mode: .shadow, document: w.document, windows: [notesWindow(placeA)], settings: slowStart())
        await h.verify()
        #expect(await h.coordinator.saveNewArrangement(named: "Секретный проект").outcome == .saved)
        let id = try #require(try saved(h).activeArrangementID)
        #expect(await h.coordinator.renameArrangement(id, to: "Тайная встреча") == .done)
        #expect(await h.coordinator.selectArrangement(w.work) == .done)
        #expect(await h.coordinator.deleteArrangement(id) == .done)
        #expect(await h.coordinator.renameArrangement(w.edit, to: "Личное дело") == .done)
        let journal = h.events.events.map { "\($0.kind) \($0.fields)" }.joined(separator: "\n")
        for name in ["Секретный", "Тайная", "Личное", "Работа", "Монтаж"] {
            #expect(!journal.contains(name), "имя «\(name)» в журнале")
        }
        let file = try String(contentsOf: h.storeURL, encoding: .utf8)
        #expect(file.contains("Личное дело") && file.contains("Работа"))
    }
}
