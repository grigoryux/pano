import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: приложения по экранам", .timeLimit(.minutes(1)))
struct CoordinatorScreenAppsTests {
    private let arranged = Scenario.arranged()
    private let other = "com.example.other"

    /// Настройки, при которых возврат после подтверждения набора сам не стартует (долгая пауза на ручных часах): окна опрашивает
    /// только то, что заказал тест.
    private func slowStart() -> WindowSettings {
        var settings = Harness.settings()
        settings.restoreSettleDelay = .seconds(600)
        return settings
    }

    private func notes(_ count: Int = 1) -> [AppCount] { [AppCount(bundleID: Scenario.app, windows: count)] }

    /// Сводки по всем экранам набора по порядку места: у названных — заданные, у остальных — пустые.
    private func summaries(
        _ filled: [ScreenAppsSummary], slots: [SlotID] = [Fixture.laptop, Fixture.left, Fixture.middle, Fixture.right]
    ) -> [ScreenAppsSummary] {
        slots.sorted().map { slot in filled.first { $0.slot == slot } ?? ScreenAppsSummary(slot: slot) }
    }

    /// По одному окну заметок на левой, средней и правой панелях, как их расставил владелец.
    private var onePerPanel: [ScreenAppsSummary] {
        [Fixture.left, Fixture.middle, Fixture.right].map { ScreenAppsSummary(slot: $0, here: notes()) }
    }

    private func serverWindow(_ number: Int, _ slot: SlotID, _ classification: CGOnlyClassification, bundleID: String? = "com.example.other") -> CGOnlyWindow {
        CGOnlyWindow(
            number: number, pid: 900, bundleID: bundleID,
            bounds: Fixture.frame(on: slot, x: 50 + CGFloat(number % 7) * 10, y: 60, width: 700, height: 500), classification: classification)
    }

    // MARK: Откуда берётся сводка

    @Test("После опроса при подтверждении набора: окна по экранам, где они стоят; все три сгребены на ноутбук — все три на ноутбуке")
    func summaryFollowsTheScanOfTheRestorePass() async throws {
        let spread = try Harness(mode: .shadow, windows: arranged)
        await spread.verify()
        #expect(await spread.coordinator.screenApps() == summaries(onePerPanel))

        let dumped = try Harness(mode: .shadow)  // окна сгребены на ноутбук
        await dumped.verify()
        #expect(await dumped.coordinator.screenApps() == summaries([ScreenAppsSummary(slot: Fixture.laptop, here: notes(3))]))
    }

    @Test("Окна другого стола берутся из описи оконного сервера и ложатся на свой экран; свёрнутое, скрытое и служебное не считаются")
    func otherDesktopsComeFromTheServerInventory() async throws {
        let h = try Harness(mode: .shadow, windows: arranged)
        h.desktop.setCGOnly([
            serverWindow(901, Fixture.middle, .otherSpace), serverWindow(902, Fixture.middle, .otherSpace),
            serverWindow(903, Fixture.right, .minimized), serverWindow(904, Fixture.left, .hidden),
            serverWindow(905, Fixture.left, .nonStandard, bundleID: nil),
        ])
        await h.verify()
        #expect(await h.coordinator.screenApps() == summaries([
            ScreenAppsSummary(slot: Fixture.left, here: notes()),
            ScreenAppsSummary(slot: Fixture.middle, here: notes(), otherDesktops: [AppCount(bundleID: other, windows: 2)]),
            ScreenAppsSummary(slot: Fixture.right, here: notes()),
        ]))
    }

    @Test("Пока набор экранов не подтверждён, приложений по экранам нет, даже когда окна на столе есть: ничего и не опрашивается")
    func emptyUntilTheSetIsConfirmed() async throws {
        let h = try Harness(mode: .shadow, windows: arranged)
        #expect(await h.coordinator.screenApps().isEmpty)
        await h.tickAfter()
        #expect(await h.coordinator.screenApps().isEmpty)
        #expect(h.desktop.scanCount == 0)
    }

    @Test("Первый запуск без профиля: при подтверждении набора возврата и опроса нет, зато первый снимок профиля наполняет сводку, а следующий её обновляет")
    func captureFeedsTheSummary() async throws {
        let h = try Harness(mode: .shadow, document: nil, windows: arranged)
        await h.verify()
        #expect(await h.coordinator.screenApps().isEmpty, "профиля нет: возврат окон ничего не опрашивает")
        #expect(h.desktop.scanCount == 0)
        for _ in 0..<16 { await h.tickAfter() }  // 32 с: условия снимка открылись, первый снимок
        #expect(await h.coordinator.screenApps() == summaries(onePerPanel))

        // Окно с левой панели переехало на среднюю; сводка изменилась, 5 с покоя — следующий снимок.
        h.desktop.setFrame(1, Fixture.frame(on: Fixture.middle, x: 500, y: 300, width: 800, height: 600))
        for _ in 0..<5 { await h.tickAfter() }
        #expect(await h.coordinator.screenApps() == summaries([
            ScreenAppsSummary(slot: Fixture.middle, here: notes(2)),
            ScreenAppsSummary(slot: Fixture.right, here: notes()),
        ]))
    }

    @Test("«Сохранить окна» опрашивает окна и тоже наполняет сводку")
    func savingTheWindowsFeedsTheSummary() async throws {
        let h = try Harness(mode: .shadow, document: nil, windows: arranged, settings: slowStart())
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        #expect(await h.coordinator.screenApps().isEmpty)
        let saved = await h.coordinator.saveNow(pinned: true)
        #expect(saved.outcome == .saved)
        #expect(await h.coordinator.screenApps() == summaries(onePerPanel))
    }

    @Test("«Отменить» тоже опрашивает окна: то, что оно увидело, попадает в сводку")
    func undoScanFeedsTheSummary() async throws {
        let h = try Harness(mode: .active)  // окна сгребены на ноутбук, возврат расставит их по панелям
        await h.verify()
        let before = await h.coordinator.screenApps()
        #expect(!before.contains { $0.here.contains { $0.bundleID == other } })
        // Появилось окно другого приложения на средней панели; опрос при «Отменить» его видит.
        h.desktop.add(Fixture.live(9, other, title: "Новое", frame: Fixture.frame(on: Fixture.middle, x: 50, y: 50, width: 700, height: 500), pid: 900))
        let report = await h.coordinator.undoLastRestore()
        #expect(report.outcome == .undone && report.restored == 3)
        let middle = try #require(await h.coordinator.screenApps().first { $0.slot == Fixture.middle })
        #expect(middle.here.contains(AppCount(bundleID: other, windows: 1)), "\(middle)")
    }

    @Test("Окна вернули на места: проверка через 3 секунды опрашивает их заново, и сводка догоняет — по окну на панель")
    func theVerificationScanCatchesUpAfterTheRestore() async throws {
        let h = try Harness(mode: .active)
        await h.verify()
        await h.advance(.seconds(3))
        #expect(await h.coordinator.screenApps() == summaries(onePerPanel))
    }

    // MARK: Когда память сбрасывается

    @Test("Новая эпоха экранов сбрасывает память: до следующего опроса пусто, затем считается по границам новой эпохи; то же подтверждение ещё раз память не трогает")
    func aNewEpochResetsTheMemory() async throws {
        let h = try Harness(mode: .shadow, windows: arranged, settings: slowStart())
        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
        _ = await h.coordinator.restoreNow(dryRun: true)
        let first = await h.coordinator.screenApps()
        #expect(first == summaries(onePerPanel))

        await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))  // та же эпоха ещё раз
        #expect(await h.coordinator.screenApps() == first, "повторное подтверждение той же эпохи память не сбрасывает")

        // Новая эпоха без «нестабильно» между ними: левая панель ушла из набора.
        let withoutLeft = [Fixture.laptop, Fixture.middle, Fixture.right]
        await h.coordinator.handle(phase: .verified(Fixture.epoch(2, slots: withoutLeft)))
        #expect(await h.coordinator.screenApps().isEmpty, "сводка прежней эпохи новой не годится")
        _ = await h.coordinator.restoreNow(dryRun: true)
        #expect(await h.coordinator.screenApps() == summaries(
            [ScreenAppsSummary(slot: Fixture.middle, here: notes()), ScreenAppsSummary(slot: Fixture.right, here: notes())], slots: withoutLeft),
            "окно левой панели в набор не входит и пропущено")
    }

    @Test("Экраны поплыли («неустойчиво») или набор не удалось подтвердить («вырожден»): приложений по экранам нет")
    func unstableAndDegradedPhasesClearTheMemory() async throws {
        for phase in [DisplayPhase.unstable(since: Harness.startDate), DisplayPhase.degraded(reason: "x")] {
            let h = try Harness(mode: .shadow, windows: arranged, settings: slowStart())
            await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
            _ = await h.coordinator.restoreNow(dryRun: true)
            #expect(await h.coordinator.screenApps() == summaries(onePerPanel))
            await h.coordinator.handle(phase: phase)
            #expect(await h.coordinator.screenApps().isEmpty, "\(phase)")
        }
    }

    @Test("Опрос, начатый при одном наборе экранов и законченный при другом (или когда экраны поплыли), в сводку не попадает: окна в нём стоят по прежним границам")
    func aScanThatOutlivesItsPhaseIsNotStored() async throws {
        let withoutLeft = Fixture.epoch(2, slots: [Fixture.laptop, Fixture.middle, Fixture.right])
        for next in [DisplayPhase.verified(withoutLeft), DisplayPhase.unstable(since: Harness.startDate)] {
            let h = try Harness(mode: .shadow, windows: arranged, settings: slowStart())
            await h.coordinator.handle(phase: .verified(Fixture.epoch(1)))
            await h.desktop.scanLatch.close()
            let restore = Task { await h.coordinator.restoreNow(dryRun: true) }
            await h.desktop.scanLatch.waitForArrival()  // опрос идёт и стоит
            await h.coordinator.handle(phase: next)
            await h.desktop.scanLatch.open()
            _ = await restore.value
            await h.coordinator.waitForIdle()
            #expect(await h.coordinator.screenApps().isEmpty, "\(next)")
        }
    }

    // MARK: Чтение

    @Test("Сводка читает память: сто вызовов не делают ни опроса окон, ни сводки оконного сервера, ни перемещений")
    func readingTheSummaryIsCheap() async throws {
        let h = try Harness(mode: .shadow, windows: arranged)
        await h.verify()
        let scans = h.desktop.scanCount
        let snapshots = h.desktop.snapshotCount
        for _ in 0..<100 { _ = await h.coordinator.screenApps() }
        #expect(h.desktop.scanCount == scans && h.desktop.snapshotCount == snapshots && h.desktop.moveCalls.isEmpty)
    }
}
