import Foundation
import Testing
@testable import MonitorWindows

@Suite("Отложенные записи: повтор по событиям")
struct PendingLedgerTests {
    private let notVisible = PendingRecord(recordID: UUID(), bundleID: "com.example.a", reason: .windowNotVisible)
    private let notRunning = PendingRecord(recordID: UUID(), bundleID: "com.example.b", reason: .appNotRunning)
    private let absentDisplay = PendingRecord(recordID: UUID(), bundleID: "com.example.c", reason: .displayMissing)

    private func makeLedger(_ records: PendingRecord...) -> PendingLedger {
        var ledger = PendingLedger()
        ledger.replace(with: records)
        return ledger
    }

    @Test("Смена рабочего стола: повтор через 400 мс")
    func spaceChange() {
        var ledger = makeLedger(notVisible)
        let scheduled = ledger.trigger(.activeSpaceChanged, at: .seconds(10))
        #expect(scheduled)
        #expect(!ledger.isDue(at: .milliseconds(10_399)))
        #expect(ledger.isDue(at: .milliseconds(10_400)))
        let due = ledger.takeDue(at: .milliseconds(10_400))
        #expect(due == [notVisible])
        let again = ledger.takeDue(at: .seconds(20))
        #expect(again == nil, "повтор назначен один раз")
        #expect(ledger.count == 1, "запись остаётся отложенной, пока план не скажет иного")
    }

    @Test("Запуск приложения: повтор через 1,5 с, только если в очереди есть записи этого приложения")
    func appLaunch() {
        var ledger = makeLedger(notRunning)
        let foreign = ledger.trigger(.appLaunched(bundleID: "com.example.other"), at: .seconds(5))
        #expect(!foreign, "чужое приложение очередь не касается")
        #expect(ledger.retryAt == nil)
        let own = ledger.trigger(.appLaunched(bundleID: "com.example.b"), at: .seconds(5))
        #expect(own)
        #expect(!ledger.isDue(at: .milliseconds(6_499)))
        #expect(ledger.isDue(at: .milliseconds(6_500)))
    }

    @Test("Пробуждение: повтор через 3 с, если есть что повторять")
    func wake() {
        var ledger = makeLedger(notVisible)
        let scheduled = ledger.trigger(.wake, at: .seconds(100))
        #expect(scheduled)
        #expect(ledger.retryAt == .seconds(103))
        var onlyDisplay = makeLedger(absentDisplay)
        let hopeless = onlyDisplay.trigger(.wake, at: .seconds(100))
        #expect(!hopeless, "нет экрана — пробуждение его не вернёт")
    }

    @Test("Не запущенное приложение и отсутствующий экран смена стола не повторяет")
    func spaceChangeSkipsHopelessReasons() {
        var ledger = makeLedger(notRunning, absentDisplay)
        let hopeless = ledger.trigger(.activeSpaceChanged, at: .seconds(1))
        #expect(!hopeless)
        ledger.replace(with: [notRunning, absentDisplay, notVisible])
        let useful = ledger.trigger(.activeSpaceChanged, at: .seconds(1))
        #expect(useful)
    }

    @Test("Серия событий склеивается в один повтор, но не откладывается дольше 5 с от первого")
    func burstIsDebounced() {
        var ledger = makeLedger(notVisible)
        _ = ledger.trigger(.activeSpaceChanged, at: .milliseconds(10_000))
        _ = ledger.trigger(.activeSpaceChanged, at: .milliseconds(10_300))
        _ = ledger.trigger(.activeSpaceChanged, at: .milliseconds(10_600))
        #expect(ledger.retryAt == .milliseconds(11_000), "повтор сдвигается за последним событием серии")
        // Бесконечная серия упирается в предел.
        for step in 0..<40 {
            _ = ledger.trigger(.activeSpaceChanged, at: .milliseconds(10_700 + step * 200))
        }
        #expect(ledger.retryAt == .seconds(15))
    }

    @Test("Новое событие не приближает уже назначенный повтор: запуск приложения (+1,5 с), затем смена стола раньше срока не вызывает")
    func laterEventDoesNotPullRetryEarlier() {
        var ledger = makeLedger(notRunning, notVisible)
        _ = ledger.trigger(.appLaunched(bundleID: "com.example.b"), at: .seconds(10))
        #expect(ledger.retryAt == .milliseconds(11_500))
        _ = ledger.trigger(.activeSpaceChanged, at: .milliseconds(10_100))
        #expect(ledger.retryAt == .milliseconds(11_500), "окна запущенного приложения могут появиться позже смены стола")
    }

    @Test("Записи не отвечающих приложений повторяются по таймеру через 35 с (пауза приложения 30 с), но не больше трёх раз; другие причины таймер не заводят")
    func unresponsiveRetriesByTimer() {
        let frozen = PendingRecord(recordID: UUID(), bundleID: "com.example.frozen", reason: .appUnresponsive)
        var ledger = makeLedger(frozen)
        let first = ledger.scheduleUnresponsiveRetry(at: .seconds(100))
        #expect(first && ledger.retryAt == .seconds(135))
        _ = ledger.takeDue(at: .seconds(135))
        let second = ledger.scheduleUnresponsiveRetry(at: .seconds(136))
        #expect(second && ledger.retryAt == .seconds(171))
        _ = ledger.takeDue(at: .seconds(171))
        let third = ledger.scheduleUnresponsiveRetry(at: .seconds(172))
        #expect(third)
        _ = ledger.takeDue(at: .seconds(207))
        let fourth = ledger.scheduleUnresponsiveRetry(at: .seconds(208))
        #expect(!fourth, "четвёртого повтора по таймеру нет")

        var other = makeLedger(notVisible)
        let none = other.scheduleUnresponsiveRetry(at: .seconds(1))
        #expect(!none)
    }

    @Test("Повтор для молчащего приложения назначен ПОЗЖЕ, чем кончается его пауза: первый из трёх повторов не пропадает впустую")
    func unresponsiveRetryComesAfterTheAppPause() {
        let delay = PendingLedger.Policy().unresponsiveDelay
        #expect(delay > AppReading.unresponsivePause, "повтор внутри паузы получил бы тот же отказ")
        #expect(AppReading.unresponsivePause == .seconds(30) && delay == .seconds(35))
        // Пауза начинается внутри опроса, а повтор назначается после плана — то есть не раньше начала паузы.
        var ledger = makeLedger(PendingRecord(recordID: UUID(), bundleID: "com.example.frozen", reason: .appUnresponsive))
        let pauseStart = Duration.seconds(100)
        _ = ledger.scheduleUnresponsiveRetry(at: pauseStart)
        #expect(ledger.retryAt.map { $0 > pauseStart + AppReading.unresponsivePause } == true)
    }

    @Test("Засыпание отменяет назначенный повтор")
    func sleepCancels() {
        var ledger = makeLedger(notVisible)
        _ = ledger.trigger(.activeSpaceChanged, at: .seconds(1))
        let scheduled = ledger.trigger(.willSleep, at: .seconds(1))
        #expect(!scheduled)
        #expect(ledger.retryAt == nil)
    }

    @Test("Новый план заменяет очередь; пустой план отменяет повтор")
    func replaceAndResolve() {
        var ledger = makeLedger(notVisible, notRunning)
        _ = ledger.trigger(.activeSpaceChanged, at: .seconds(1))
        ledger.resolve([notVisible.recordID])
        #expect(ledger.count == 1 && ledger.entries[notRunning.recordID] != nil)
        ledger.replace(with: [])
        #expect(ledger.isEmpty && ledger.retryAt == nil)
    }
}
