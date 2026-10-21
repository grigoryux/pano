import Foundation

/// Строка списка профилей: раскладка набора экранов (из слоя экранов) плюс окна того же набора (из слоя окон).
/// Слои склеиваются по отпечатку набора.
public struct ProfileRow: Sendable, Equatable, Identifiable {
    public var id: String
    public var screens: [DisplayProfileSummary.Screen]
    public var savedAt: Date?
    /// Набор, подключённый сейчас, — ровно один: тот, по которому работает слой окон; пока набор не подтверждён — подходящий (все его
    /// экраны подключены) с наибольшим числом экранов. Других «подходящих» может быть несколько (меньший набор на большом), у них `false`.
    public var isCurrent: Bool
    public var windows: WindowProfileInfo?

    public init(id: String, screens: [DisplayProfileSummary.Screen], savedAt: Date?, isCurrent: Bool, windows: WindowProfileInfo?) {
        self.id = id
        self.screens = screens
        self.savedAt = savedAt
        self.isCurrent = isCurrent
        self.windows = windows
    }

    /// «4 экрана».
    public var title: String { RussianText.screens(screens.count) }

    /// «Раскладка запомнена сегодня в 15:30».
    public func layoutLine(now: Date, timeZone: TimeZone = .current) -> String {
        guard let savedAt else { return "Раскладка запомнена" }
        return "Раскладка запомнена \(RussianText.dayAndClock(savedAt, now: now, timeZone: timeZone))"
    }

    /// «Окна: 9, закреплены сегодня в 15:31» / «Окна: 4 (последний удачный снимок), вчера в 12:00» / «Окон нет».
    public func windowsLine(now: Date, timeZone: TimeZone = .current) -> String {
        if let count = windows?.pinnedCount, let at = windows?.pinnedAt {
            return "Окна: \(count), закреплены \(RussianText.dayAndClock(at, now: now, timeZone: timeZone))"
        }
        if let count = windows?.lastGoodCount, let at = windows?.lastGoodAt {
            return "Окна: \(count) (последний удачный снимок), \(RussianText.dayAndClock(at, now: now, timeZone: timeZone))"
        }
        return "Окон нет"
    }

    /// Склеивает раскладки и окна по отпечатку набора. Порядок: набор, подключённый сейчас, первым, дальше — от свежих к старым.
    public static func merge(display: [DisplayProfileSummary], windows: [WindowProfileInfo]) -> [ProfileRow] {
        let byID = Dictionary(windows.map { ($0.setID, $0) }, uniquingKeysWith: { first, _ in first })
        // Слой окон знает подтверждённый набор точно; без него — из подходящих тот, у кого экранов больше (при равенстве — свежее).
        let current = windows.first(where: \.isCurrent)?.setID
            ?? display.filter(\.isCurrent).max { lhs, rhs in
                (lhs.screens.count, lhs.savedAt ?? .distantPast) < (rhs.screens.count, rhs.savedAt ?? .distantPast)
            }?.id
        return display
            .map { ProfileRow(id: $0.id, screens: $0.screens, savedAt: $0.savedAt, isCurrent: $0.id == current, windows: byID[$0.id]) }
            .sorted { lhs, rhs in
                if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
                return (lhs.savedAt ?? .distantPast) > (rhs.savedAt ?? .distantPast)
            }
    }
}
