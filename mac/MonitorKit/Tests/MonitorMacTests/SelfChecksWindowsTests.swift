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

    @Test("Сторожевой срок опроса вдвое больше суммы его собственных потолков: пробы права и опроса приложений")
    func watchdogLeavesRoomForTheProbeCeilings() {
        let probe = AXPermissionProbe.worstCaseSeconds
        let scan = Double(BoundedFanOut.defaultDeadline.components.seconds)
        #expect(probe > 0 && scan > 0)
        #expect(SelfChecks.windowsWatchdog >= 2 * (probe + scan), "здоровый, но медленный опрос не должен выглядеть зависшим")
    }

    @Test("Заблокированный экран сеанса распознаётся по ключу сеанса; нет ключа, ноль или нет сеанса — не заблокирован")
    func lockedScreenIsRecognizedFromTheSession() {
        #expect(SelfChecks.screenIsLocked(session: ["CGSSessionScreenIsLocked": 1]))
        #expect(!SelfChecks.screenIsLocked(session: ["CGSSessionScreenIsLocked": 0]))
        #expect(!SelfChecks.screenIsLocked(session: ["kCGSSessionOnConsoleKey": 1]))
        #expect(!SelfChecks.screenIsLocked(session: [:]))
        #expect(!SelfChecks.screenIsLocked(session: nil))
    }

    @Test("Нет права Accessibility — по-прежнему «пропущено» (75): это не вина программы")
    func missingPermissionIsStillSkipped() {
        let code = SelfChecks.windowsReport(timeout: 30, verbose: false) { (false, nil) }
        #expect(code == SelfChecks.skipped)
    }

    @Test("Опрос прошёл — код 0")
    func healthyProbeIsGreen() {
        let code = SelfChecks.windowsReport(timeout: 30, verbose: false) { (true, WindowScan()) }
        #expect(code == 0)
    }
}
