import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Условия снимка: CaptureGate")
struct CaptureGateTests {
    /// Всё выполнено: право есть, система бодрствует с 0 с, набор подтверждён и полон с 10 с; сейчас 100 с.
    private func openGate() -> CaptureGate {
        var gate = CaptureGate()
        gate.setPermission(true)
        gate.systemAwake(since: .zero)
        gate.displaysVerified(epoch: 1, complete: true, at: .seconds(10))
        return gate
    }

    private let now: Duration = .seconds(100)

    @Test("Когда выполнено всё, снимок разрешён")
    func opensWhenEverythingHolds() {
        #expect(openGate().status(at: now) == .open)
    }

    @Test("Свежий затвор закрыт: ни права, ни экранов ещё нет")
    func freshGateIsClosed() {
        let blocks = CaptureGate().status(at: now).blocks
        #expect(blocks.contains(.noPermission) && blocks.contains(.displaysUnknown) && blocks.contains(.asleep))
    }

    @Test("Нет права Accessibility — закрыто")
    func noPermissionBlocks() {
        var gate = openGate()
        gate.setPermission(false)
        #expect(gate.status(at: now) == .closed([.noPermission]))
    }

    @Test("Слой экранов сообщил «нестабильно» — снимки замораживаются сразу, пока не подтверждён новый набор")
    func unstableBlocksImmediately() {
        var gate = openGate()
        gate.displaysUnstable()
        #expect(gate.status(at: now) == .closed([.displaysUnstable]))
        // Подтверждение возвращает отсчёт «набор полон 20 с» с нуля.
        gate.displaysVerified(epoch: 2, complete: true, at: .seconds(101))
        #expect(gate.status(at: .seconds(110)) == .closed([.displaysSettling]))
        #expect(gate.status(at: .seconds(121)) == .open)
    }

    @Test("Раскладку подтвердить не удалось — закрыто")
    func degradedBlocks() {
        var gate = openGate()
        gate.displaysDegraded()
        #expect(gate.status(at: now) == .closed([.displaysDegraded]))
    }

    @Test("Неполный набор экранов — закрыто, как бы давно он ни стоял")
    func incompleteSetBlocks() {
        var gate = openGate()
        gate.displaysVerified(epoch: 2, complete: false, at: .seconds(10))
        #expect(gate.status(at: .seconds(500)) == .closed([.displaysIncomplete]))
    }

    @Test("Набор полон меньше 20 с — закрыто; ровно 20 с — открыто")
    func completeSetMustSettle() {
        var gate = openGate()
        gate.displaysVerified(epoch: 2, complete: true, at: .seconds(100))
        #expect(gate.status(at: .seconds(119)) == .closed([.displaysSettling]))
        #expect(gate.status(at: .seconds(120)) == .open)
    }

    @Test("Повтор той же эпохи отсчёт не сбрасывает, а новая эпоха сбрасывает")
    func sameEpochDoesNotResetTimer() {
        var gate = openGate()
        gate.displaysVerified(epoch: 1, complete: true, at: .seconds(99))
        #expect(gate.status(at: now) == .open)
        gate.displaysVerified(epoch: 2, complete: true, at: .seconds(99))
        #expect(gate.status(at: now) == .closed([.displaysSettling]))
    }

    @Test("Пока идёт восстановление — закрыто; после окончания ещё 10 с")
    func restoreBlocksThenCoolsDown() {
        var gate = openGate()
        gate.restoreStarted()
        #expect(gate.status(at: now) == .closed([.restoring]))
        gate.restoreFinished(at: .seconds(100))
        #expect(gate.status(at: .seconds(109)) == .closed([.restoreCooldown]))
        #expect(gate.status(at: .seconds(110)) == .open)
    }

    @Test("Система спит — закрыто; после пробуждения ещё 30 с")
    func sleepAndWake() {
        var gate = openGate()
        gate.systemWillSleep()
        #expect(gate.status(at: now) == .closed([.asleep]))
        gate.systemAwake(since: .seconds(200))
        #expect(gate.status(at: .seconds(229)) == .closed([.awakeSettling]))
        #expect(gate.status(at: .seconds(230)) == .open)
    }

    @Test("Признак схлопывания запирает на 120 с и отпускает по истечении")
    func collapseLocksFor120Seconds() {
        var gate = openGate()
        gate.collapseDetected(at: .seconds(100))
        #expect(gate.status(at: .seconds(100)) == .closed([.collapseLocked]))
        #expect(gate.status(at: .seconds(219)) == .closed([.collapseLocked]))
        #expect(gate.status(at: .seconds(220)) == .open)
        // Повторный признак продлевает запрет.
        gate.collapseDetected(at: .seconds(200))
        #expect(gate.status(at: .seconds(300)) == .closed([.collapseLocked]))
        #expect(gate.status(at: .seconds(320)) == .open)
    }

    @Test("Несколько причин перечисляются вместе")
    func severalReasons() {
        var gate = openGate()
        gate.setPermission(false)
        gate.displaysUnstable()
        gate.systemWillSleep()
        let blocks = gate.status(at: now).blocks
        #expect(Set(blocks) == [.noPermission, .displaysUnstable, .asleep])
    }
}

@Suite("Ритм снимков и признак схлопывания")
struct CaptureCadenceTests {
    @Test("Полный опрос — только после 5 секунд без изменений сводки")
    func scanAfterFiveQuietSeconds() {
        var cadence = CaptureCadence()
        cadence.observe(digest: 1, at: .seconds(0))
        #expect(!cadence.shouldScan(at: .seconds(0), secondsSinceLastDrag: 100))
        cadence.observe(digest: 1, at: .seconds(2))
        cadence.observe(digest: 1, at: .seconds(4))
        #expect(!cadence.shouldScan(at: .seconds(4), secondsSinceLastDrag: 100))
        cadence.observe(digest: 1, at: .seconds(5))
        #expect(cadence.shouldScan(at: .seconds(5), secondsSinceLastDrag: 100))
    }

    @Test("Изменение сводки сбрасывает затишье")
    func changeResetsQuiet() {
        var cadence = CaptureCadence()
        cadence.observe(digest: 1, at: .seconds(0))
        cadence.observe(digest: 2, at: .seconds(4))
        cadence.observe(digest: 2, at: .seconds(8))
        #expect(!cadence.shouldScan(at: .seconds(8), secondsSinceLastDrag: 100))
        cadence.observe(digest: 2, at: .seconds(9))
        #expect(cadence.shouldScan(at: .seconds(9), secondsSinceLastDrag: 100))
    }

    @Test("Пока идёт перетаскивание, опроса нет, даже если сводка давно не менялась")
    func dragBlocksScan() {
        var cadence = CaptureCadence()
        cadence.observe(digest: 1, at: .seconds(0))
        #expect(!cadence.shouldScan(at: .seconds(30), secondsSinceLastDrag: 0))
        #expect(!cadence.shouldScan(at: .seconds(30), secondsSinceLastDrag: 1.9))
        #expect(cadence.shouldScan(at: .seconds(30), secondsSinceLastDrag: 2))
    }

    @Test("Для одной сводки опрос один; сброс заставляет опросить снова")
    func oneScanPerDigest() {
        var cadence = CaptureCadence()
        cadence.observe(digest: 7, at: .seconds(0))
        #expect(cadence.shouldScan(at: .seconds(10), secondsSinceLastDrag: 100))
        cadence.didScan()
        #expect(!cadence.shouldScan(at: .seconds(20), secondsSinceLastDrag: 100))
        cadence.invalidate()
        #expect(cadence.shouldScan(at: .seconds(20), secondsSinceLastDrag: 100))
        cadence.didScan()
        cadence.observe(digest: 8, at: .seconds(21))
        #expect(!cadence.shouldScan(at: .seconds(22), secondsSinceLastDrag: 100))
        #expect(cadence.shouldScan(at: .seconds(26), secondsSinceLastDrag: 100))
    }

    // MARK: Признак схлопывания

    private let bounds = Fixture.slotBounds()

    private func entry(_ number: Int, on slot: SlotID, offset: CGFloat = 50) -> CGWindowEntry {
        CGWindowEntry(number: number, pid: Int32(number), bounds: Fixture.frame(on: slot, x: offset, y: offset, width: 600, height: 400))
    }

    @Test("Три окна с двух экранов оказались на одном за один шаг — признак найден")
    func collapseDetected() {
        var detector = CollapseDetector()
        let before = CGWindowSnapshot(entries: [
            entry(1, on: Fixture.left), entry(2, on: Fixture.middle), entry(3, on: Fixture.right), entry(4, on: Fixture.laptop),
        ])
        let first = detector.step(before, slotBounds: bounds)
        #expect(first == nil, "первый шаг сравнивать не с чем")
        let after = CGWindowSnapshot(entries: [
            entry(1, on: Fixture.laptop, offset: 10), entry(2, on: Fixture.laptop, offset: 20), entry(3, on: Fixture.laptop, offset: 30),
            entry(4, on: Fixture.laptop),
        ])
        let signature = detector.step(after, slotBounds: bounds)
        #expect(signature == CollapseDetector.Signature(target: Fixture.laptop, windows: 3, sourceDisplays: 3))
    }

    @Test("Три окна с одного экрана — это просто перенос, не схлопывание")
    func singleSourceIsNotCollapse() {
        var detector = CollapseDetector()
        _ = detector.step(CGWindowSnapshot(entries: [entry(1, on: Fixture.left), entry(2, on: Fixture.left), entry(3, on: Fixture.left)]), slotBounds: bounds)
        let moved = CGWindowSnapshot(entries: [entry(1, on: Fixture.laptop), entry(2, on: Fixture.laptop), entry(3, on: Fixture.laptop)])
        let signature = detector.step(moved, slotBounds: bounds)
        #expect(signature == nil)
    }

    @Test("Два окна с двух экранов — ниже порога")
    func twoWindowsAreNotEnough() {
        var detector = CollapseDetector()
        _ = detector.step(CGWindowSnapshot(entries: [entry(1, on: Fixture.left), entry(2, on: Fixture.middle)]), slotBounds: bounds)
        let moved = CGWindowSnapshot(entries: [entry(1, on: Fixture.laptop), entry(2, on: Fixture.laptop)])
        let signature = detector.step(moved, slotBounds: bounds)
        #expect(signature == nil)
    }

    @Test("Окна, которые только появились, признака не дают; сброс стирает память шага")
    func appearingWindowsAreNotMoves() {
        var detector = CollapseDetector()
        _ = detector.step(CGWindowSnapshot(entries: [entry(1, on: Fixture.left)]), slotBounds: bounds)
        let appeared = CGWindowSnapshot(entries: [entry(2, on: Fixture.laptop), entry(3, on: Fixture.laptop), entry(4, on: Fixture.laptop)])
        let fromAppearing = detector.step(appeared, slotBounds: bounds)
        #expect(fromAppearing == nil)

        var other = CollapseDetector()
        _ = other.step(CGWindowSnapshot(entries: [entry(1, on: Fixture.left), entry(2, on: Fixture.middle), entry(3, on: Fixture.right)]), slotBounds: bounds)
        other.reset()
        let after = CGWindowSnapshot(entries: [entry(1, on: Fixture.laptop), entry(2, on: Fixture.laptop), entry(3, on: Fixture.laptop)])
        let afterReset = other.step(after, slotBounds: bounds)
        #expect(afterReset == nil, "после сброса прежнего шага нет")
    }

    @Test("Постепенное переселение по одному окну за шаг признака не даёт")
    func gradualMovesAreNotCollapse() {
        var detector = CollapseDetector()
        var entries = [entry(1, on: Fixture.left), entry(2, on: Fixture.middle), entry(3, on: Fixture.right)]
        _ = detector.step(CGWindowSnapshot(entries: entries), slotBounds: bounds)
        for index in 0..<3 {
            entries[index] = entry(index + 1, on: Fixture.laptop)
            let signature = detector.step(CGWindowSnapshot(entries: entries), slotBounds: bounds)
            #expect(signature == nil)
        }
    }
}
