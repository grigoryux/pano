import Foundation
import Testing
import MonitorWindows
@testable import MonitorMac

@Suite("Самопроверка окон: зависание — красное, а не «пропущено»", .timeLimit(.minutes(1)))
struct SelfChecksWindowsTests {
    @Test("Опрос завис и не уложился в сторожевой срок: код 1 (ошибка программы), а не 75 («проверить нельзя»)")
    func hungProbeIsRedNotSkipped() {
        let code = SelfChecks.windowsReport(timeout: 0.2, verbose: false) {
            try? await Task.sleep(for: .seconds(60))  // сторожевой срок отменит эту работу
            return (true, WindowScan())
        }
        #expect(code == 1)
    }

    @Test("Сторожевой срок опроса больше суммы его собственных потолков (проба права ~8 с + опрос 12 с)")
    func watchdogLeavesRoomForTheProbeCeilings() {
        #expect(SelfChecks.windowsWatchdog >= 2 * (8 + 12))
    }

    @Test("Нет права Accessibility — по-прежнему «пропущено» (75): это не вина программы")
    func missingPermissionIsStillSkipped() {
        let code = SelfChecks.windowsReport(timeout: 5, verbose: false) { (false, nil) }
        #expect(code == SelfChecks.skipped)
    }

    @Test("Опрос прошёл — код 0")
    func healthyProbeIsGreen() {
        let code = SelfChecks.windowsReport(timeout: 5, verbose: false) { (true, WindowScan()) }
        #expect(code == 0)
    }
}
