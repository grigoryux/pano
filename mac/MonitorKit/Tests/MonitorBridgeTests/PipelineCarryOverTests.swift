import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

// ═══════════════════════════════════════════════════════════════════════════════
// Сквозной сценарий владельца 07.11.2026: у прежнего тройного монитора — «Первая» и «Вторая»; подключён новый тройной с теми же
// именами панелей (другие производитель, серийные, номера экранов и столы; столы прежних панелей macOS слила в ноутбук). Новый набор
// — свой («Мониторы ещё не запомнены»), а расстановки прежнего переносятся одной кнопкой: настоящие координаторы и оба переводчика.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Сквозной сценарий: новые мониторы перенимают расстановки прежних", .timeLimit(.minutes(1)))
struct PipelineCarryOverTests {
    private typealias Desk = PipelineDesktop.Desk

    /// Новый тройной монитор (второй вход средней не подключён — о нём здесь речи нет).
    private static func newPanels() -> [ObservedDisplay] {
        [Screens.builtin(), Screens.newMiddle(), Screens.newLeft(), Screens.newRight()]
    }

    /// Столы при новых панелях: у каждой свой, а столы прежних панелей — в ноутбуке.
    private static let newDesks: [PipelineDesktop.Screen] = [
        (1, Screens.builtin().bounds, [Desk.builtin1, Desk.left1, Desk.left2, Desk.middle1, Desk.middle2, Desk.right1, Desk.right2]),
        (3, Screens.newLeft().bounds, ["desk-uuid-NL1"]),
        (2, Screens.newMiddle().bounds, ["desk-uuid-NM1"]),
        (6, Screens.newRight().bounds, ["desk-uuid-NR1"]),
    ]

    /// Где окна стоят во «Второй»: те же панели, на 200 пт правее.
    private static func secondPlaces() -> [UInt64: CGRect] {
        Dictionary(uniqueKeysWithValues: Pipeline.arranged.map { ($0.handle.token, $0.frame.offsetBy(dx: 200, dy: 0)) })
    }

    /// День на прежних мониторах: «Первый» (окна как расставлены) и «Второй» (правее) — имена по умолчанию; выбран «Первый». Затем подключён
    /// новый тройной:
    /// новый набор ещё не запомнен. Возвращает набор прежних мониторов и номера их расстановок.
    /// Окна несут номера оконного сервера (как у настоящей склейки описи): по ним источник столов говорит, на каком столе окно, и у
    /// записей прежних мониторов — столы прежних панелей.
    private func oldDayThenNewPanels(_ p: Pipeline) async throws -> (oldSet: String, first: String, second: String) {
        for window in Pipeline.arranged {
            var numbered = window
            numbered.windowNumber = Int(window.handle.token)
            p.desktop.add(numbered)
        }
        try await p.prepareSavedDay()
        for (token, frame) in Self.secondPlaces() { p.desktop.setFrame(token, frame) }
        let added = await p.call { await p.windowAdapter.saveNewArrangement(named: "") }
        try #require(added == .done(count: 3), "\(added)")
        let old = try #require(await p.windowAdapter.profileInfo().first { $0.isCurrent })
        try #require(old.arrangements.map(\.name) == ["Первый", "Второй"])
        let first = old.arrangements[0].id
        #expect(await p.windowAdapter.selectArrangement(first) == .done())

        p.world.set(Self.newPanels())
        p.desktop.setScreens(Self.newDesks)
        await p.displayCoordinator.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: 3))
        await p.drive(14)
        #expect(p.display?.status == .noProfile, "новый тройной — новый набор: \(p.display as Any)")
        return (old.setID, first, old.arrangements[1].id)
    }

    private func windowsFile(_ p: Pipeline) -> WindowsDocument {
        WindowsStore(url: p.dir.file("windows.json")).load().document
    }

    /// Куда встанет окно по записи расстановки на новом мониторе своего места (по долям: размер панелей другой).
    private func target(_ record: WindowRecord) -> CGRect {
        let panels: [SlotID: CGRect] = [
            "левая": Screens.newLeft().bounds, "средняя": Screens.newMiddle().bounds, "правая": Screens.newRight().bounds,
        ]
        return record.placement.target(onDisplay: panels[record.placement.slot]!)
    }

    @Test("★ Новые мониторы перенимают «Первый» и «Второй»: те же места на холсте → «Запомнить только мониторы» → «Взять» — окна не двигаются, столы прежних панелей сброшены; «Вернуть» ставит окна на новые панели по долям; в журнале — числа, без имён")
    func newMonitorsTakeOverTheArrangements() async throws {
        let p = Pipeline()
        let (oldSet, _, _) = try await oldDayThenNewPanels(p)
        let slots = await p.displayAdapter.currentMonitors().monitors.filter(\.isConnected).map(\.slot.rawValue).sorted()
        #expect(slots == ["левая", "ноутбук", "правая", "средняя"], "те же места, без «2» и «3»: \(slots)")
        let oldRecords = try #require(windowsFile(p).profile(for: oldSet)?.arrangements.first?.records)
        #expect(oldRecords.allSatisfy { $0.desktopID != nil }, "у прежних записей были столы прежних панелей")

        await p.displayAdapter.setAutoApply(true)  // «Возвращать после сна»: автовозврат новых окон не двигает
        let saved = await p.call { await p.displayAdapter.saveCurrentLayout() }
        #expect(saved == .done(count: 4), "\(saved)")
        await p.drive(8)
        let newSet = try #require(p.windows?.confirmedSetID, "слой окон подтвердил новый набор")
        #expect(newSet != oldSet)

        let moves = p.desktop.moves.count
        let adopted = await p.call { await p.windowAdapter.adoptArrangements(from: oldSet, selecting: nil) }
        #expect(adopted == .done(count: 2), "\(adopted)")
        await p.drive(10)
        #expect(p.desktop.moves.count == moves, "перенос окна не двигает")

        let copies = try #require(windowsFile(p).profile(for: newSet))
        #expect(copies.arrangements.map(\.name) == ["Первый", "Второй"] && copies.activeArrangement?.name == "Первый")
        #expect(copies.arrangements.allSatisfy { $0.records.allSatisfy { $0.desktopID == nil } }, "столы прежних панелей сброшены")
        #expect(windowsFile(p).profile(for: oldSet)?.arrangements.map(\.name) == ["Первый", "Второй"], "прежний набор остался")
        let info = try #require(await p.windowAdapter.profileInfo().first { $0.isCurrent })
        #expect(info.setID == newSet && info.arrangements.map(\.name) == ["Первый", "Второй"])

        let restored = await p.call { await p.windowAdapter.restoreNow(dryRun: false) }
        #expect(restored.refusal == nil && restored.moved == 3, "\(restored)")
        for record in try #require(copies.activeArrangement).records {
            let token = UInt64(record.ordinal + 1)
            let frame = try #require(p.desktop.frame(token))
            #expect(near(frame, target(record)), "окно \(token) на «\(record.placement.slot.rawValue)» по долям: \(frame) вместо \(target(record))")
        }

        let event = try #require(p.log.events.last { $0.kind == "window.arrangements_adopted" })
        #expect(event.fields["count"] == .int(2) && event.fields["desktops_dropped"] == .int(6), "\(event.fields)")
        let journal = p.log.events.map { "\($0.kind) \($0.fields)" }.joined(separator: "\n")
        let states = p.shownStates.joined(separator: "\n")
        for name in ["Первый", "Второй", "Заметка"] {
            #expect(!journal.contains(name), "«\(name)» в журнале")
            #expect(!states.contains(name), "«\(name)» в состояниях окна")
        }
    }

    @Test("Перенос с выбором «Второй» (слой это умеет): мониторы запомнены, оба профиля перенесены, выбран «Второй», окна встали по нему")
    func greyChipAdoptsSelectsAndApplies() async throws {
        let p = Pipeline()
        let (oldSet, _, second) = try await oldDayThenNewPanels(p)
        // То же, что делает окно программы по нажатию серой капсулы: мониторы → покой и подтверждение → перенос → «Вернуть».
        let saved = await p.call { await p.displayAdapter.saveCurrentLayout() }
        #expect(saved.kind == .done, "\(saved)")
        await p.drive(8)
        let newSet = try #require(p.windows?.confirmedSetID)
        let adopted = await p.call { await p.windowAdapter.adoptArrangements(from: oldSet, selecting: second) }
        #expect(adopted == .done(count: 2), "\(adopted)")
        let info = try #require(await p.windowAdapter.profileInfo().first { $0.isCurrent })
        #expect(info.setID == newSet && info.activeArrangement?.name == "Второй", "выбрана копия выбранной")

        let restored = await p.call { await p.windowAdapter.restoreNow(dryRun: false) }
        #expect(restored.refusal == nil && restored.moved == 3, "\(restored)")
        let active = try #require(windowsFile(p).profile(for: newSet)?.activeArrangement)
        #expect(active.name == "Второй")
        for record in active.records {
            let token = UInt64(record.ordinal + 1)
            #expect(near(try #require(p.desktop.frame(token)), target(record)), "окно \(token) — по «Второму»")
        }
        #expect(windowsFile(p).profile(for: oldSet)?.activeArrangement?.name == "Первый", "у прежнего набора выбор прежний")
    }
}

/// Рамки совпадают с точностью до пары точек (система и планировщик округляют по-своему).
private func near(_ a: CGRect, _ b: CGRect, _ epsilon: CGFloat = 2) -> Bool {
    abs(a.minX - b.minX) <= epsilon && abs(a.minY - b.minY) <= epsilon && abs(a.width - b.width) <= epsilon && abs(a.height - b.height) <= epsilon
}
