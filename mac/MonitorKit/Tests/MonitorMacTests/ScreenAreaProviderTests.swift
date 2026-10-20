import CoreGraphics
import Foundation
import Synchronization
import Testing
import MonitorCore
import MonitorWindows
@testable import MonitorMac

/// Подставное чтение экранов: сколько раз его позвали и с какого раза `NSScreen` «догнал» CoreGraphics.
private final class ScriptedScreens: Sendable {
    private let calls = Mutex(0)
    private let convergesAtCall: Int?

    /// - Parameter convergesAtCall: с этого чтения области настоящие (с запасом на строку меню); `nil` — не догоняет никогда.
    init(convergesAtCall: Int?) {
        self.convergesAtCall = convergesAtCall
    }

    var callCount: Int { calls.withLock { $0 } }

    func read(_ epoch: DisplayEpoch) async -> ScreenAreaProvider.Reading {
        let call = calls.withLock { count -> Int in
            count += 1
            return count
        }
        let converged = convergesAtCall.map { call >= $0 } ?? false
        var areas: [SlotID: DisplayArea] = [:]
        for (slot, geometry) in epoch.slots {
            let bounds = geometry.bounds
            let visible = CGRect(x: bounds.minX, y: bounds.minY + ScreenFixture.menuBar, width: bounds.width, height: bounds.height - ScreenFixture.menuBar)
            areas[slot] = converged ? DisplayArea(bounds: bounds, visibleFrame: visible) : DisplayArea(bounds: bounds)
        }
        return (areas, !converged)
    }
}

enum ScreenFixture {
    static let menuBar: CGFloat = 38
    static let slot: SlotID = "левая"
    static let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    static func epoch(_ number: Int = 7) -> DisplayEpoch {
        DisplayEpoch(number: number, fingerprint: "набор", isComplete: true, slots: [slot: DisplayGeometry(runtimeID: 1, bounds: bounds)])
    }
}

/// Ждёт условия, уступая очередь другим задачам. Время самих проверок — ручные часы; настоящее время здесь лишь потолок
/// на случай, когда условие не наступит (тогда следом упадёт само утверждение), а не счёт уступок: под нагрузкой он не врёт.
private func waitUntil(timeout: Duration = .seconds(30), _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while !condition(), ContinuousClock.now < deadline { await Task.yield() }
}

@Suite("Видимые области экранов: ожидание, пока NSScreen догонит CoreGraphics", .timeLimit(.minutes(1)))
struct ScreenAreaProviderTests {
    @Test("Отмена прерывает ожидание сразу: ни пятнадцати мгновенных чтений, ни записи эпохи в «сдались»")
    func cancellationStopsTheWaitAndDoesNotGiveUpOnTheEpoch() async {
        let clock = ManualClock()
        let screens = ScriptedScreens(convergesAtCall: 3)
        let provider = ScreenAreaProvider(clock: clock, reader: screens.read)
        let epoch = ScreenFixture.epoch()

        let cancelled = Task { await provider.areas(for: epoch) }
        await waitUntil { clock.sleeperCount == 1 }
        #expect(screens.callCount == 1)
        cancelled.cancel()
        _ = await cancelled.value
        #expect(screens.callCount == 1, "отмена не вызвала ни одного нового чтения (раньше их было пятнадцать подряд)")

        // Эпоха не записана в безнадёжные: следующий вызов ждёт по-настоящему и дожидается, когда экраны догонят.
        let next = Task { await provider.areas(for: epoch) }
        await waitUntil { clock.sleeperCount == 1 }
        await clock.advance(by: ScreenAreaProvider.catchUpStep)
        let areas = await next.value
        let area = areas[ScreenFixture.slot]
        #expect(area?.visibleFrame.minY == ScreenFixture.menuBar, "получены настоящие области с запасом на строку меню, а не целые границы")
    }

    @Test("Не дождались за все попытки: эпоха записывается в «сдались», повторно по полторы секунды не ждём")
    func givesUpAfterAllAttemptsAndDoesNotWaitAgain() async {
        let clock = ManualClock()
        let screens = ScriptedScreens(convergesAtCall: nil)
        let provider = ScreenAreaProvider(clock: clock, reader: screens.read)
        let epoch = ScreenFixture.epoch()

        let waiting = Task { await provider.areas(for: epoch) }
        for _ in 0..<ScreenAreaProvider.catchUpAttempts {
            await waitUntil { clock.sleeperCount == 1 }
            await clock.advance(by: ScreenAreaProvider.catchUpStep)
        }
        let areas = await waiting.value
        #expect(screens.callCount == 1 + ScreenAreaProvider.catchUpAttempts)
        #expect(areas[ScreenFixture.slot]?.visibleFrame == ScreenFixture.bounds, "целые границы экрана, без выдуманного запаса")

        let again = await provider.areas(for: epoch)
        #expect(screens.callCount == 2 + ScreenAreaProvider.catchUpAttempts, "второй вызов прочитал экраны один раз и не ждал")
        #expect(clock.sleeperCount == 0)
        #expect(again[ScreenFixture.slot]?.visibleFrame == ScreenFixture.bounds)

        // Другая эпоха — другой разговор: ждать снова можно.
        let other = Task { await provider.areas(for: ScreenFixture.epoch(8)) }
        await waitUntil { clock.sleeperCount == 1 }
        #expect(clock.sleeperCount == 1)
        other.cancel()
        _ = await other.value
    }

    @Test("Если экраны уже совпали с CoreGraphics, ожидания нет: одно чтение")
    func convergedScreensAreReadOnce() async {
        let clock = ManualClock()
        let screens = ScriptedScreens(convergesAtCall: 1)
        let provider = ScreenAreaProvider(clock: clock, reader: screens.read)
        let areas = await provider.areas(for: ScreenFixture.epoch())
        #expect(screens.callCount == 1 && clock.sleeperCount == 0)
        #expect(areas[ScreenFixture.slot]?.visibleFrame.minY == ScreenFixture.menuBar)
    }
}
