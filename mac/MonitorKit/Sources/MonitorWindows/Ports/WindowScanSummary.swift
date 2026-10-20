import Foundation

/// Сводка опроса окон — одни числа, без имён приложений и заголовков. По ней самопроверка `--smoke-windows` показывает,
/// сколько окон видит Accessibility против оконного сервера и почему остальные не видны.
public struct WindowScanSummary: Sendable, Equatable {
    public var appsScanned: Int
    /// Приложения, которые не ответили в срок или признаны не отвечающими.
    public var unresponsiveApps: Int
    /// Окон знает оконный сервер (слой 0, не меньше 100 пт).
    public var windowServerKnown: Int
    /// Окон видит Accessibility (любой роли).
    public var accessibilityVisible: Int
    public var standard: Int
    /// Обычные и не меньше 120×80: те, что попадают в профили.
    public var tracked: Int
    public var nonStandard: Int
    public var minimizedVisible: Int
    public var fullScreenVisible: Int
    /// Сколько окон не видно Accessibility, по причинам.
    public var invisible: [CGOnlyClassification: Int]
    public var deadlineHit: Bool

    public var invisibleTotal: Int { invisible.values.reduce(0, +) }

    public init(_ scan: WindowScan) {
        appsScanned = scan.appsScanned
        unresponsiveApps = scan.unresponsiveBundleIDs.count
        windowServerKnown = scan.windowServerCount
        accessibilityVisible = scan.windows.count
        standard = scan.windows.filter(\.isStandard).count
        tracked = scan.windows.filter(\.isTracked).count
        nonStandard = scan.windows.count - standard
        minimizedVisible = scan.windows.filter(\.isMinimized).count
        fullScreenVisible = scan.windows.filter(\.isFullScreen).count
        var counts: [CGOnlyClassification: Int] = [:]
        for classification in CGOnlyClassification.allCases { counts[classification] = 0 }
        for window in scan.cgOnly { counts[window.classification, default: 0] += 1 }
        invisible = counts
        deadlineHit = scan.deadlineHit
    }
}

extension WindowScan {
    public var summary: WindowScanSummary { WindowScanSummary(self) }
}
