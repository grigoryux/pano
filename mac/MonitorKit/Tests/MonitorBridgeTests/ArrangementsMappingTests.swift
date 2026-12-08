import CoreGraphics
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

@Suite("Перевод расстановок для окна программы", .timeLimit(.hangGuard))
struct ArrangementsMappingTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private func record(desktop: String?, x: CGFloat = 0) -> WindowRecord {
        var record = WindowRecord(
            bundleID: "app.test", title: "t", ordinal: 0,
            placement: Placement(frame: CGRect(x: x, y: 0, width: 500, height: 400), slot: "левая", displayBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000)))
        record.desktopID = desktop
        return record
    }

    @Test("Список профилей: расстановки по порядку создания, выбранная отмечена, у каждой — окна, столы и время; «закреплено» — выбранной")
    func profileInfosCarryArrangements() throws {
        var profile = WindowProfile(fingerprint: "set-1")
        let workRecords = [record(desktop: "d1"), record(desktop: "d2", x: 600)]
        let editRecords = [record(desktop: nil)]
        let workID = profile.addArrangement(named: "Работа", records: workRecords, at: t0)
        let editID = profile.addArrangement(named: "Монтаж", records: editRecords, at: t0.addingTimeInterval(60))
        let work = try #require(workID)
        let edit = try #require(editID)
        profile.selectArrangement(work)
        let infos = WindowMapping.profileInfos(WindowsDocument(profiles: ["set-1": profile]))
        #expect(infos.count == 1)
        let info = try #require(infos.first)
        #expect(info.arrangements.map(\.id) == [work, edit] && info.arrangements.map(\.name) == ["Работа", "Монтаж"])
        #expect(info.arrangements.map(\.windowCount) == [2, 1] && info.arrangements.map(\.desktops) == [2, nil])
        #expect(info.arrangements.map(\.savedAt) == [t0, t0.addingTimeInterval(60)] && info.arrangements.map(\.isActive) == [true, false])
        #expect(info.pinnedCount == 2 && info.pinnedAt == t0 && info.pinnedDesktops == 2, "«закреплено» — выбранной «Работы»")
        #expect(info.activeArrangement?.id == work)
    }

    @Test("Окна профиля для картинки карточки: номер записи, место, доли экрана — как у призрака, приложение, во весь экран, свёрнуто, стол")
    func profileInfosCarryWindowsForThePicture() throws {
        var full = record(desktop: "d1")
        full.bundleID = "com.example.player"
        full.isFullScreen = true
        var hidden = record(desktop: nil, x: 600)
        hidden.isMinimized = true
        var profile = WindowProfile(fingerprint: "set-1")
        profile.addArrangement(named: "Вечер", records: [full, hidden], at: t0)
        let windows = try #require(WindowMapping.profileInfos(WindowsDocument(profiles: ["set-1": profile])).first?.arrangements.first).windows
        #expect(windows == [
            ArrangementWindow(
                id: full.id.uuidString, slot: "левая", fraction: full.placement.frac, bundleID: "com.example.player", isFullScreen: true,
                isMinimized: false, desktopID: "d1"),
            ArrangementWindow(
                id: hidden.id.uuidString, slot: "левая", fraction: hidden.placement.frac, bundleID: "app.test", isFullScreen: false,
                isMinimized: true, desktopID: nil),
        ])
        #expect(windows[1].fraction == CGRect(x: 0.3, y: 0, width: 0.25, height: 0.4), "доли своего экрана (2000×1000), ось Y вниз — как у призрака")
        let ghost = WindowMapping.ghost(GhostRecord(
            id: hidden.id.uuidString, slot: hidden.placement.slot, frac: hidden.placement.frac, isPinned: true, state: .waiting, bundleID: "app.test"))
        #expect(ghost.fraction == windows[1].fraction, "та же математика, что у призрака на схеме")
    }

    @Test("Места окон расстановок набора — все расстановки вместе, без повторов, по порядку мест; у набора без расстановок мест нет")
    func profileInfosListArrangementSlots() throws {
        func placed(_ slot: SlotID) -> WindowRecord {
            WindowRecord(
                bundleID: "app.test", title: "t", ordinal: 0,
                placement: Placement(frame: CGRect(x: 0, y: 0, width: 500, height: 400), slot: slot, displayBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000)))
        }
        var profile = WindowProfile(fingerprint: "set-1")
        profile.addArrangement(named: "Первая", records: [placed("средняя"), placed("левая")], at: t0)
        profile.addArrangement(named: "Вторая", records: [placed("правая"), placed("левая"), placed("ноутбук")], at: t0)
        var onlyLastGood = WindowProfile(fingerprint: "set-2")
        onlyLastGood.updateLastGood([placed("левая")], at: t0)
        let infos = WindowMapping.profileInfos(WindowsDocument(profiles: ["set-1": profile, "set-2": onlyLastGood]))
        #expect(infos.map(\.slots) == [["левая", "ноутбук", "правая", "средняя"], []])
    }

    @Test("Итоги «Перенести»: перенесено — сколько расстановок; отказы — коротко словами, у неудачи — «ничего не перенесено» или «повторите»")
    func adoptionResults() {
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .adopted, arrangements: 2, selectedID: "x")) == .done(count: 2))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .displaysNotVerified)) == .refused("мониторы ещё меняются — повторите через несколько секунд"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .sameSet)) == .nothingToDo)
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .targetHasArrangements)) == .refused("у этих мониторов уже есть свои профили"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .placesDoNotMatch))
            == .refused("мониторы не совпадают с прежними — профили не подойдут"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .sourceNotFound)) == .failed("профили прежних мониторов не найдены"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .readOnlyStore)) == .failed("файл окон записан более новой версией PANO"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .notWritten)) == .failed("не удалось записать файл окон — ничего не перенесено"))
        #expect(WindowMapping.adoptionResult(AdoptReport(outcome: .aborted)) == .failed("мониторы изменились — повторите"))
        for text in ["у этих мониторов уже есть свои профили", "мониторы не совпадают с прежними — профили не подойдут"] {
            #expect(!text.contains("раскладк") && !text.contains("расстановк") && !text.contains("экран"), "слова для человека: \(text)")
        }
    }

    @Test("Мост передаёт «Перенести» слою окон (набор и нажатая капсула), сразу отдаёт окну свежее состояние и итог словами")
    func adapterForwardsAdoption() async {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        #expect(await adapter.adoptArrangements(from: "set-old", selecting: "arr-2") == .done(count: 2))
        backend.set(adopt: AdoptReport(outcome: .targetHasArrangements))
        #expect(await adapter.adoptArrangements(from: "set-old", selecting: nil) == .refused("у этих мониторов уже есть свои профили"))
        #expect(backend.calls == ["adoptArrangements(set-old, arr-2)", "adoptArrangements(set-old, nil)"])
    }

    @Test("Итоги выбора, переименования и удаления — коротко по-русски")
    func arrangementResults() {
        #expect(WindowMapping.arrangementResult(.done) == .done())
        #expect(WindowMapping.arrangementResult(.unchanged) == .nothingToDo)
        #expect(WindowMapping.arrangementResult(.notFound) == .failed("профиль не найден"))
        #expect(WindowMapping.arrangementResult(.emptyName) == .refused("имя пустое"))
        #expect(WindowMapping.arrangementResult(.nameTooLong) == .refused("имя длиннее 40 знаков"))
        #expect(WindowMapping.arrangementResult(.readOnlyStore) == .failed("файл окон записан более новой версией PANO"))
        #expect(WindowMapping.arrangementResult(.notWritten) == .failed("не удалось записать файл окон — ничего не изменилось"))
    }

    @Test("«Запомнить как новую»: запомнено — число окон; длинное имя, смена стола посреди опроса, набор не подтверждён — отказ словами")
    func newArrangementResults() {
        #expect(WindowMapping.newArrangementResult(SaveReport(outcome: .saved, records: 6)) == .done(count: 6))
        #expect(WindowMapping.newArrangementResult(SaveReport(outcome: .nameTooLong)) == .refused("имя длиннее 40 знаков"))
        #expect(WindowMapping.newArrangementResult(SaveReport(outcome: .aborted, desktopChanged: true))
            == .failed("рабочий стол сменился, пока окна запоминались — повторите"))
        #expect(WindowMapping.newArrangementResult(SaveReport(outcome: .displaysNotVerified)) == .refused("мониторы ещё меняются — повторите через несколько секунд"))
    }

    @Test("Файл окон не записался или расстановку удалили посреди опроса — «ничего не запомнено», и у «Запомнить», и у «как новую»")
    func nothingSavedResults() {
        let notWritten = ActionResult.failed("не удалось записать файл окон — ничего не запомнено")
        #expect(WindowMapping.saveResult(SaveReport(outcome: .notWritten)) == notWritten)
        #expect(WindowMapping.newArrangementResult(SaveReport(outcome: .notWritten)) == notWritten)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .arrangementGone))
            == .failed("профиль удалили, пока окна запоминались — ничего не запомнено"))
    }

    @Test("Мост передаёт действия с расстановками слою окон и отдаёт итоги словами; имя в журнал вызовов стенда не идёт")
    func adapterForwards() async {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        #expect(await adapter.saveNewArrangement(named: "Вечер") == .done(count: 5))
        backend.set(newArrangement: SaveReport(outcome: .nameTooLong))
        #expect(await adapter.saveNewArrangement(named: String(repeating: "ж", count: 41)) == .refused("имя длиннее 40 знаков"))
        #expect(await adapter.selectArrangement("arr-2") == .done())
        backend.set(arrangementOutcome: .notFound)
        #expect(await adapter.renameArrangement("arr-2", to: "Видео") == .failed("профиль не найден"))
        backend.set(arrangementOutcome: .done)
        #expect(await adapter.deleteArrangement("arr-2") == .done())
        #expect(backend.calls == ["saveNewArrangement", "saveNewArrangement", "selectArrangement(arr-2)", "renameArrangement(arr-2)", "deleteArrangement(arr-2)"])
    }
}

@Suite("Сквозной сценарий: несколько расстановок на набор экранов", .timeLimit(.hangGuard(minutes: 2)))
struct PipelineArrangementsTests {
    @Test("Профили сквозь мост: «Запомнить» создаёт «Первый», «Новый профиль» — второй и выбирает его; выбор, переименование и удаление видны в списке профилей; имена — только в файле окон")
    func arrangementsThroughTheBridge() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        var info = try #require(await p.windowAdapter.profileInfo().first)
        #expect(info.arrangements.map(\.name) == ["Первый"] && info.activeArrangement?.windowCount == 3)
        #expect(info.activeArrangement?.windows.allSatisfy { $0.bundleID != nil } == true, "у окон профиля есть приложение — для значка на карточке")
        #expect(info.isCurrent, "набор, по которому работает слой окон, отмечен текущим")

        let created = await p.call { await p.windowAdapter.saveNewArrangement(named: "Секретный монтаж") }
        #expect(created == .done(count: 3), "\(created)")
        info = try #require(await p.windowAdapter.profileInfo().first)
        #expect(info.arrangements.map(\.name) == ["Первый", "Секретный монтаж"])
        #expect(info.activeArrangement?.name == "Секретный монтаж")
        try #require(info.arrangements.count == 2)
        let first = info.arrangements[0].id
        let second = info.arrangements[1].id

        #expect(await p.windowAdapter.selectArrangement(first) == .done())
        #expect(try #require(await p.windowAdapter.profileInfo().first).activeArrangement?.id == first)
        #expect(await p.windowAdapter.renameArrangement(first, to: "  ") == .refused("имя пустое"))
        #expect(await p.windowAdapter.renameArrangement(first, to: "Тайная работа") == .done())
        #expect(await p.windowAdapter.deleteArrangement("нет-такой") == .failed("профиль не найден"))
        #expect(await p.windowAdapter.deleteArrangement(second) == .done())
        info = try #require(await p.windowAdapter.profileInfo().first)
        #expect(info.arrangements.map(\.name) == ["Тайная работа"] && info.activeArrangement?.id == first)

        let journal = p.log.events.map { "\($0.kind) \($0.fields)" }.joined(separator: "\n")
        let states = p.shownStates.joined(separator: "\n")
        for name in ["Секретный", "Тайная"] {
            #expect(!journal.contains(name), "имя «\(name)» в журнале")
            #expect(!states.contains(name), "имя «\(name)» в состояниях окна")
        }
        let layouts = try String(contentsOf: p.dir.file("layouts.json"), encoding: .utf8)
        #expect(!layouts.contains("Тайная") && !layouts.contains("Секретный"), "в файле раскладок имён нет")
        let windows = try String(contentsOf: p.dir.file("windows.json"), encoding: .utf8)
        #expect(windows.contains("Тайная работа"), "имя живёт в файле окон")
    }
}
