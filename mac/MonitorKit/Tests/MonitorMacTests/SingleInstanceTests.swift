import Testing
@testable import MonitorMac

@Suite("Одна копия за раз: чужие живые процессы")
struct SingleInstanceTests {
    @Test("Свой процесс и уже вышедшие не считаются: остаются только чужие живые")
    func filtersSelfAndDead() {
        let alive: Set<Int32> = [10, 20, 40]
        #expect(SingleInstance.others(among: [10, 20, 30, 40], me: 20, isAlive: { alive.contains($0) }) == [10, 40])
    }

    @Test("Одна своя копия — других нет")
    func aloneIsAlone() {
        #expect(SingleInstance.others(among: [20], me: 20, isAlive: { _ in true }).isEmpty)
        #expect(SingleInstance.others(among: [], me: 20, isAlive: { _ in true }).isEmpty)
    }
}
