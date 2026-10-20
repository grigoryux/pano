import Foundation
import Testing
@testable import MonitorWindows

@Suite("Гонка «кто первый»", .timeLimit(.minutes(1)))
struct FirstResultTests {
    @Test("Берётся первое предложенное значение, позднее игнорируется")
    func firstOfferWins() async {
        let race = FirstResult<Int>()
        race.offer(1)
        race.offer(2)
        #expect(await race.value() == 1)
    }

    @Test("Ожидающий получает значение, предложенное позже")
    func waiterIsResumedByLaterOffer() async {
        let race = FirstResult<String>()
        let waiter = Task { await race.value() }
        for _ in 0..<20 { await Task.yield() }
        race.offer("готово")
        race.offer("поздно")
        #expect(await waiter.value == "готово")
    }

    @Test("Несколько ожидающих и состязание двух предложений не теряют ни одного пробуждения")
    func manyOffersNeverLoseTheWakeup() async {
        for _ in 0..<200 {
            let race = FirstResult<Int>()
            let waiter = Task { await race.value() }
            async let first: Void = race.offer(1)
            async let second: Void = race.offer(2)
            _ = await (first, second)
            let value = await waiter.value
            #expect(value == 1 || value == 2)
        }
    }
}
