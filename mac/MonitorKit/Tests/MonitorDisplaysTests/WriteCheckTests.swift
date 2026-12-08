import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

@Suite("Проверка записи: сдвиг на сеанс и возврат", .timeLimit(.hangGuard(minutes: 2)))
struct WriteCheckTests {
    private func settledHarness(_ displays: [ObservedDisplay] = Fixture.good().displays) throws -> Harness {
        try Harness(displays: displays, autoApply: false)
    }

    /// Запускает проверку параллельно с ходом ручных часов; когда отчёт готов, часы останавливаются.
    private func run(_ h: Harness, _ kind: WriteCheckKind, hold: Duration = .seconds(20)) async -> WriteCheckReport {
        let done = Locked(false)
        let task = Task { () -> WriteCheckReport in
            let report = await h.coordinator.runWriteCheck(kind, hold: hold)
            done.withLock { $0 = true }
            return report
        }
        for _ in 0..<400 {
            if done.withLock({ $0 }) { break }
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
        }
        return await task.value
    }

    @Test("Обмен левой и средней: сдвиг принят и удержался, возврат вернул всё как было")
    func swapWorksAndRestores() async throws {
        let h = try settledHarness()
        await h.start()
        let originalL = h.origin(of: "TriFold-L")
        let originalM = h.origin(of: "TriFold-M")
        let report = await run(h, .swap("левая", "средняя"))
        #expect(report.outcome == .works, "\(report.outcome)")
        #expect(!report.runtimeIDsChanged)
        #expect(h.origin(of: "TriFold-L") == originalL && h.origin(of: "TriFold-M") == originalM, "возвращено")
        #expect(h.world.commits.count == 2, "сдвиг и возврат")
        #expect(h.world.commits.allSatisfy { $0.option == .forSession }, "только на сеанс: постоянная раскладка системы не трогается")
        #expect(h.log.kinds().contains("write_check.start") && h.log.kinds().contains("write_check.done"))
    }

    @Test("Система вернула своё сразу после записи: отчёт «система отменила», возврат не нужен")
    func systemOverrides() async throws {
        let h = try settledHarness()
        await h.start()
        h.world.macOSRevertsAfterCommit(to: Fixture.good().displays, times: 1)
        let report = await run(h, .swap("левая", "средняя"))
        #expect(report.outcome == .overriddenBySystem, "\(report.outcome)")
        #expect(h.world.commits.count == 1, "возвращать нечего: положения и так исходные")
    }

    @Test("Система отказала на записи: отчёт «отказ», ничего не сдвинуто")
    func writeRefused() async throws {
        let h = try settledHarness()
        await h.start()
        h.world.failNextCommits(1)
        let report = await run(h, .swap("левая", "средняя"))
        #expect(report.outcome == .failed(.cg(step: "origin", code: 1001)))
        #expect(h.world.commits.isEmpty)
    }

    @Test("Пока идёт проверка, слой окон заморожен: сразу «неустойчиво» (окна поедут вместе с экранами), после — набор подтверждён заново")
    func windowsLayerIsFrozenDuringCheck() async throws {
        let h = try settledHarness()
        await h.start()
        await h.drive(8)
        let before = h.phases.count
        let report = await run(h, .swap("левая", "средняя"))
        #expect(report.outcome == .works, "\(report.outcome)")
        await h.drive(8)
        let during = Array(h.phases.dropFirst(before))
        #expect(during.first == DisplayPhase.unstable(since: Date(timeIntervalSince1970: 1_760_000_000)), "первое — «неустойчиво»: \(during)")
        #expect(during.filter { if case .unstable = $0 { true } else { false } }.count == 1, "«неустойчиво» один раз, без повторов")
        guard case .verified(let epoch)? = during.last else {
            Issue.record("после проверки набор должен быть подтверждён заново: \(during)")
            return
        }
        #expect(epoch.isComplete && epoch.slots["левая"]?.bounds.origin == CGPoint(x: -2048, y: -1280), "экраны на исходных местах")
    }

    @Test("Сдвиг панели DisplayLink на 24 точки вниз: держится, возвращается; расстановка остаётся допустимой")
    func nudgeDisplayLinkPanel() async throws {
        let h = try settledHarness()
        await h.start()
        let report = await run(h, .nudge("правая", dy: 24))
        #expect(report.outcome == .works, "\(report.outcome)")
        #expect(h.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421))
    }

    @Test("Панель пересоздана при записи: отчёт «номера сменились», возврат идёт по ключу, а не по старому номеру")
    func recreatedPanelIsRestoredByKey() async throws {
        let h = try settledHarness()
        await h.start()
        // «Система» пересоздаёт правую панель сразу после записи: новый номер, прежнее положение не сохраняется.
        let recreated = [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right(id: 77, origin: CGPoint(x: 2056, y: -1397))]
        h.world.macOSRevertsAfterCommit(to: recreated, times: 1)
        let report = await run(h, .nudge("правая", dy: 24))
        #expect(report.runtimeIDsChanged)
        #expect(report.outcome != .works)
        #expect(h.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421), "возвращена на исходное место по имени, несмотря на новый номер")
    }

    @Test("Нет нужного экрана или расстановка недопустима — отказ до записи")
    func preconditions() async throws {
        let h = try settledHarness([Fixture.builtin(), Fixture.left(), Fixture.middle()])
        await h.start()
        let missing = await h.coordinator.runWriteCheck(.nudge("правая", dy: 24))
        #expect(missing.outcome == .failed(.precondition("нет экрана «правая» среди активных")))
        // Сдвиг левой на 4000 точек вниз ломает соседство со средней.
        let invalid = await h.coordinator.runWriteCheck(.nudge("левая", dy: 4000))
        guard case .failed(.planInvalid) = invalid.outcome else {
            Issue.record("ожидался отказ из-за недопустимой расстановки: \(invalid.outcome)")
            return
        }
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Во время проверки колбэки игнорируются и не запускают применение: все записи — только на сеанс, ровно сдвиг и возврат")
    func hintsAreIgnoredDuringCheck() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: true)
        await h.start()  // автоприменение включено, набор «неправильный»: без проверки оно бы применило постоянную запись
        let done = Locked(false)
        let task = Task { () -> WriteCheckReport in
            let report = await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(10))
            done.withLock { $0 = true }
            return report
        }
        var step = 0
        while !done.withLock({ $0 }) && step < 200 {
            await h.settle()
            if step == 4 { await h.reconfigure(10) }
            await h.clock.advance(by: .milliseconds(500))
            step += 1
        }
        let report = await task.value
        #expect(report.outcome == .works, "\(report.outcome)")
        #expect(h.world.commits.count == 2)
        #expect(h.world.commits.allSatisfy { $0.option == .forSession })
    }
}
