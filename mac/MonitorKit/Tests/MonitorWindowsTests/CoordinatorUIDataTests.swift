import CoreGraphics
import Foundation
import Testing
@testable import MonitorWindows

@Suite("Координатор окон: данные для окна программы", .timeLimit(.minutes(1)))
struct CoordinatorUIDataTests {
    @Test("После опроса в статусе видно, сколько окон видит Accessibility и сколько знает оконный сервер; до опроса — ничего")
    func scanCounts() async throws {
        let h = try Harness(mode: .shadow)
        let before = await h.coordinator.status()
        #expect(before.seenWindows == nil && before.knownWindows == nil)
        h.desktop.setCGOnly([
            CGOnlyWindow(number: 900, pid: 9, bundleID: "com.other", bounds: .zero, classification: .otherSpace),
            CGOnlyWindow(number: 901, pid: 9, bundleID: "com.other", bounds: .zero, classification: .nonStandard),
        ])
        await h.verify()  // режим тени: проход всё равно опрашивает окна
        let after = await h.coordinator.status()
        #expect(after.seenWindows == 3, "три окна видит Accessibility")
        #expect(after.knownWindows == 5, "оконный сервер знает ещё два: другой стол и служебное")
    }

    @Test("«Есть что отменять»: после настоящего возврата — да, после отмены — нет; сухой прогон журнала не создаёт")
    func canUndoFollowsTheJournal() async throws {
        let h = try Harness(mode: .shadow)
        await h.verify()
        #expect(await h.coordinator.status().canUndo == false, "тень ничего не двигала")
        _ = await h.coordinator.restoreNow(dryRun: true)
        #expect(await h.coordinator.status().canUndo == false, "сухой прогон журнала не ведёт")
        let restore = await h.coordinator.restoreNow(dryRun: false)
        #expect(restore.outcome == .applied && restore.moved == 3)
        #expect(await h.coordinator.status().canUndo)
        let undo = await h.coordinator.undoLastRestore()
        #expect(undo.outcome == .undone)
        #expect(await h.coordinator.status().canUndo == false)
    }

    @Test("Итог возврата несёт причины по числам: приложение не запущено, другой стол, свёрнуто")
    func restoreSummaryCarriesReasons() async throws {
        var windows = Scenario.dumped()
        windows[2].isMinimized = true
        let h = try Harness(mode: .active, windows: windows)
        // Окно второй записи ушло на другой стол: Accessibility его не видит, оконный сервер знает.
        let gone = windows[1]
        h.desktop.remove(gone.handle.token)
        h.desktop.setCGOnly([CGOnlyWindow(number: Int(gone.handle.token), pid: gone.handle.pid, bundleID: gone.bundleID, bounds: gone.frame, classification: .otherSpace)])
        await h.verify()
        let summary = try #require(await h.coordinator.status().lastRestore)
        #expect(summary.moved == 1)
        #expect(summary.skippedReasons == [.minimized: 1], "\(summary.skippedReasons)")
        #expect(summary.pendingReasons == [.windowNotVisible: 1], "\(summary.pendingReasons)")
        #expect(summary.pending == 1 && summary.skipped == 1)
    }
}
