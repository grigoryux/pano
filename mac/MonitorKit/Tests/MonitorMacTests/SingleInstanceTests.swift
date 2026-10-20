import Testing
@testable import MonitorMac

@Suite("Одна копия за раз: остаётся старшая")
struct SingleInstanceTests {
    @Test("Свой процесс, уже вышедшие и более молодые копии не мешают: считаются только старшие живые")
    func filtersSelfDeadAndYounger() {
        let alive: Set<Int32> = [10, 20, 40, 50]
        #expect(SingleInstance.olderOthers(among: [10, 20, 30, 40, 50], me: 40, isAlive: { alive.contains($0) }) == [10, 20])
    }

    @Test("Одна своя копия — других нет")
    func aloneIsAlone() {
        #expect(SingleInstance.olderOthers(among: [20], me: 20, isAlive: { _ in true }).isEmpty)
        #expect(SingleInstance.olderOthers(among: [], me: 20, isAlive: { _ in true }).isEmpty)
    }

    @Test("Две копии стартовали разом и видят друг друга: уходит ровно одна — младшая, остаётся старшая")
    func exactlyOneSurvives() {
        let both: [Int32] = [100, 101]
        let olderMustLeave = !SingleInstance.olderOthers(among: both, me: 100, isAlive: { _ in true }).isEmpty
        let youngerMustLeave = !SingleInstance.olderOthers(among: both, me: 101, isAlive: { _ in true }).isEmpty
        #expect(!olderMustLeave, "старшая остаётся")
        #expect(youngerMustLeave, "младшая уходит")
    }
}
