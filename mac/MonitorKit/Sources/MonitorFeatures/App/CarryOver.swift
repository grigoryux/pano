import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Чьи расстановки предложить новым мониторам («Перенести»): новый тройной монитор с теми же именами панелей — другой набор, его
// капсулы пусты, а «Первая» и «Вторая» остались у прежнего набора. Чистая функция от холста и окон по наборам.
//
//   • внешние мониторы сейчас — подключённые и включённые, не встроенный, с именем (у безымянного «не узнан» место не настоящее) и не
//     второй вход (ни подозреваемый, ни спрятанный, которого macOS показала снова: это та же панель);
//   • годится набор — не текущий, с расстановками, и общих мест его окон с подключёнными внешними не меньше двух: общий экран ноутбука
//     не считается, а одна общая панель — ещё не «те же мониторы»;
//   • лучший — больше общих мест, затем меньше мест его окон, которых сейчас нет, затем самая свежая расстановка, затем номер набора
//     (при каждом расчёте одно и то же решение).
// ═══════════════════════════════════════════════════════════════════════════════

/// Прежние мониторы, чьи расстановки можно перенести.
public struct CarryOverSource: Sendable, Equatable {
    /// Набор прежних мониторов (ключ слоя окон).
    public var setID: String
    /// Его расстановки по порядку создания; выбранная у него — `isActive`.
    public var arrangements: [ArrangementInfo]
    /// Сколько мест его окон совпадает с подключёнными внешними мониторами.
    public var sharedScreens: Int

    public init(setID: String, arrangements: [ArrangementInfo], sharedScreens: Int) {
        self.setID = setID
        self.arrangements = arrangements
        self.sharedScreens = sharedScreens
    }
}

public enum CarryOver {
    /// Меньше стольких общих внешних мест — расстановки не подойдут.
    public static let minimumSharedScreens = 2

    /// Чьи расстановки предложить: лучший из наборов `candidates` (кроме `current`) для мониторов `connected`; `nil` — некого.
    public static func source(connected: [CanvasMonitor], candidates: [WindowProfileInfo], excluding current: String?) -> CarryOverSource? {
        let present = connected.filter { $0.presence == .active && $0.duplicateOf == nil }
        let external = Set(present.filter { !$0.isBuiltIn && !$0.nameless }.map(\.slot))
        let all = Set(present.map(\.slot))
        struct Ranked {
            var source: CarryOverSource
            var missing: Int
            var newest: Date
        }
        let ranked = candidates.compactMap { info -> Ranked? in
            guard info.setID != current, !info.arrangements.isEmpty else { return nil }
            let places = Set(info.slots)
            let shared = places.intersection(external).count
            guard shared >= minimumSharedScreens else { return nil }
            return Ranked(
                source: CarryOverSource(setID: info.setID, arrangements: info.arrangements, sharedScreens: shared),
                missing: places.subtracting(all).count,
                newest: info.arrangements.compactMap(\.savedAt).max() ?? .distantPast)
        }
        return ranked.min { lhs, rhs in
            if lhs.source.sharedScreens != rhs.source.sharedScreens { return lhs.source.sharedScreens > rhs.source.sharedScreens }
            if lhs.missing != rhs.missing { return lhs.missing < rhs.missing }
            if lhs.newest != rhs.newest { return lhs.newest > rhs.newest }
            return lhs.source.setID < rhs.source.setID
        }?.source
    }
}
