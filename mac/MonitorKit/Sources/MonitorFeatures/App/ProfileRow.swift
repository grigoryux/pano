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

    /// «4 монитора».
    public var title: String { RussianText.monitors(screens.count) }

    /// Одной строкой (владелец 22.10.2026: меньше текста): «Запомнено сегодня в 15:30 · 9 окон» (окна выбранной расстановки, запомненные
    /// кнопкой); без неё — «… · 4 окна, запомнила сама» (последняя удачная расстановка, которую программа запоминает сама); окон нет —
    /// «… · окна не запомнены».
    public func summaryLine(now: Date, timeZone: TimeZone = .current) -> String {
        let when = savedAt.map { "Запомнено " + RussianText.dayAndClock($0, now: now, timeZone: timeZone) } ?? "Запомнено"
        if let count = windows?.pinnedCount, windows?.pinnedAt != nil { return when + " · " + RussianText.windows(count) }
        if let count = windows?.lastGoodCount, windows?.lastGoodAt != nil { return when + " · " + RussianText.windows(count) + ", запомнила сама" }
        return when + " · окна не запомнены"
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
