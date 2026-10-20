import Foundation

/// Время для чистой логики слоя окон: `Duration` от начала работы координатора. Любые часы (`ContinuousClock` в
/// программе, `ManualClock` в тестах) сводятся к этому виду, поэтому чистые типы не знают ни про `Instant`, ни про
/// обобщения.
struct TimeSource: Sendable {
    let now: @Sendable () -> Duration
    let sleepUntil: @Sendable (Duration) async throws -> Void

    init<C: Clock>(_ clock: C) where C.Duration == Duration {
        let origin = clock.now
        now = { origin.duration(to: clock.now) }
        sleepUntil = { target in try await clock.sleep(until: origin.advanced(by: target), tolerance: nil) }
    }
}

extension Duration {
    /// Длительность в секундах (дробные доли сохраняются).
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
