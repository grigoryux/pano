import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// «Запомненные мониторы» в «Настройках» (бывшие «Наборы мониторов», владелец 09.11.2026: «непонятный блок»): по строке на набор —
// понятное имя (мониторы по именам слева направо, экран ноутбука последним), чем он отличается от похожего (разрешения — только когда
// имя совпало с другой строкой), подключён ли сейчас или когда запомнен и сколько у него профилей. «Забыть» — только у неподключённых.
// Чистая функция от строк наборов (`AppModel.profiles`).
// ═══════════════════════════════════════════════════════════════════════════════

/// Строка «Запомненных мониторов».
public struct RememberedMonitorsRow: Sendable, Equatable, Identifiable {
    /// Набор мониторов (`ProfileRow.id`): его забывает «Забыть» (`requestDeletion(of:)`).
    public var id: String
    /// «TriFold-L, TriFold-M, TriFold-R и экран ноутбука».
    public var title: String
    /// «3 × 2560×1440 · подключены сейчас · 3 профиля», «запомнены 25.10 · 2 профиля».
    public var detail: String
    /// Это мониторы, с которыми PANO работает сейчас.
    public var isConnected: Bool

    public init(id: String, title: String, detail: String, isConnected: Bool) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isConnected = isConnected
    }

    /// «Забыть» — только у неподключённых: подключённые забывать незачем, их профили в работе.
    public var canForget: Bool { !isConnected }
}

public enum RememberedMonitors {
    public static func rows(_ profiles: [ProfileRow], now: Date, timeZone: TimeZone = .current) -> [RememberedMonitorsRow] {
        let titles = profiles.map { title($0.screens) }
        return profiles.enumerated().map { index, row in
            let one = row.screens.count == 1
            var parts: [String] = []
            // Одинаковые имена (новый тройной с теми же именами панелей): различить по разрешениям.
            if titles.enumerated().contains(where: { $0.offset != index && $0.element == titles[index] }),
               let sizes = resolutions(row.screens) {
                parts.append(sizes)
            }
            if row.isCurrent {
                parts.append(one ? "подключён сейчас" : "подключены сейчас")
            } else if let savedAt = row.savedAt {
                let day = RussianText.dayName(savedAt, now: now, timeZone: timeZone).lowercased()
                parts.append((one ? "запомнен " : "запомнены ") + day)
            }
            let count = row.windows?.arrangements.count ?? 0
            parts.append(count > 0 ? RussianText.profiles(count) : "без профилей")
            return RememberedMonitorsRow(
                id: row.id, title: titles[index], detail: parts.joined(separator: " · "), isConnected: row.isCurrent)
        }
    }

    /// Мониторы слева направо (по запомненному месту), экран ноутбука последним: «TriFold-L, TriFold-M, TriFold-R и экран ноутбука».
    static func title(_ screens: [DisplayProfileSummary.Screen]) -> String {
        let names = ordered(screens).enumerated().map { index, screen in
            screen.isBuiltIn && index > 0 ? lowercasedFirst(screen.name) : screen.name
        }
        guard let last = names.last else { return "Мониторы" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " и " + last
    }

    /// Разрешения внешних мониторов слева направо (у набора из одного ноутбука — его): одинаковые — «3 × 2560×1440», разные —
    /// «2048×1280, 2048×1280, 2560×1600». Хоть одно неизвестно — `nil`.
    static func resolutions(_ screens: [DisplayProfileSummary.Screen]) -> String? {
        let external = ordered(screens).filter { !$0.isBuiltIn }
        let shown = external.isEmpty ? screens : external
        let sizes = shown.compactMap { screen in
            screen.frame.map { RussianText.size(Int($0.width.rounded()), Int($0.height.rounded())) }
        }
        guard !sizes.isEmpty, sizes.count == shown.count else { return nil }
        if sizes.count > 1, Set(sizes).count == 1 { return "\(sizes.count) × \(sizes[0])" }
        return sizes.joined(separator: ", ")
    }

    /// Слева направо по запомненному месту (место известно не у всех — как пришли), экран ноутбука последним.
    static func ordered(_ screens: [DisplayProfileSummary.Screen]) -> [DisplayProfileSummary.Screen] {
        let external = screens.filter { !$0.isBuiltIn }
        let builtIn = screens.filter(\.isBuiltIn)
        let places = external.compactMap(\.frame)
        guard places.count == external.count else { return external + builtIn }
        let sorted = zip(external, places).enumerated().sorted { lhs, rhs in
            let (left, right) = (lhs.element.1, rhs.element.1)
            if left.minX != right.minX { return left.minX < right.minX }
            if left.minY != right.minY { return left.minY < right.minY }
            return lhs.offset < rhs.offset
        }
        return sorted.map(\.element.0) + builtIn
    }

    private static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
