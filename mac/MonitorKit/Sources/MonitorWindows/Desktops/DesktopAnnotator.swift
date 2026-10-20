import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Разметка окон оконного сервера по рабочим столам. ОДНА на всю программу: ею пользуются и координатор окон, и сухой прогон
// (`LiveWindowDryRun`), и самопроверки — иначе `--dry-run-plan` и проверки разошлись бы с живым слоем.
//
//   • ответ источника → стол окна: нет ответа — «неизвестно»; `[]` — ни на одном столе (окно закрыто, но живо в памяти
//     приложения — не считается нигде); один стол — на нём; два и больше — «на всех столах»;
//   • видимое окно лежит на ОТКРЫТОМ столе своего экрана. Точному источнику верим и для видимых окон (он отвечает сразу), а там,
//     где он промолчал или сказал «ни на одном», и всегда у файла (он отстаёт на минуты) видимое окно относится к открытому столу;
//   • кэш по номеру окна: источник спрашивается только о новых окнах, «неизвестных» и тех, чей запомненный стол противоречит
//     видимости (запомнен открытый стол, а окна на экране нет; запомнен закрытый, а окно на экране). Сброс кэша — забота
//     координатора: смена набора экранов, пробуждение, смена раскладки столов.
// ═══════════════════════════════════════════════════════════════════════════════

public enum DesktopAnnotator {
    /// Ответ источника о столах окна → стол окна.
    public static func desktop(answer: [String]?) -> WindowDesktop {
        guard let answer else { return .unknown }
        var unique: [String] = []
        for id in answer where !unique.contains(id) { unique.append(id) }
        switch unique.count {
        case 0: return .none
        case 1: return .on(unique[0])
        default: return .all
        }
    }

    /// Кого спросить у источника. Без источника столов — никого.
    public static func numbersToAsk(_ windows: [CGWindowEntry], layout: DesktopLayout, cache: [Int: WindowDesktop]) -> [Int] {
        guard layout.source != .none else { return [] }
        return windows.compactMap { window -> Int? in
            switch cache[window.number] {
            case nil, .unknown?:
                return window.number
            case .none?:
                return window.isOnScreen ? window.number : nil  // закрытое живое окно снова показали
            case .all?:
                return nil
            case .on(let id)?:
                return !layout.contains(id) || layout.isOpen(id) != window.isOnScreen ? window.number : nil
            }
        }
    }

    /// Столы всех окон: ответы для спрошенных, запомненное для остальных, видимые — на открытом столе своего экрана. Вместе с
    /// новым кэшем (только окна, которые есть сейчас; в нём ответы источника, а не выводы по видимости).
    public static func annotate(
        _ windows: [CGWindowEntry], layout: DesktopLayout, slotBounds: [SlotID: CGRect],
        cache: [Int: WindowDesktop], asked: Set<Int>, answers: [Int: [String]]
    ) -> (desktops: [Int: WindowDesktop], cache: [Int: WindowDesktop]) {
        var desktops: [Int: WindowDesktop] = [:]
        var fresh: [Int: WindowDesktop] = [:]
        for window in windows {
            let base = asked.contains(window.number) ? desktop(answer: answers[window.number]) : (cache[window.number] ?? .unknown)
            if layout.source != .none { fresh[window.number] = base }
            desktops[window.number] = resolve(base, window: window, layout: layout, slotBounds: slotBounds)
        }
        return (desktops, fresh)
    }

    /// Стол окна с поправкой на видимость.
    static func resolve(_ base: WindowDesktop, window: CGWindowEntry, layout: DesktopLayout, slotBounds: [SlotID: CGRect]) -> WindowDesktop {
        guard window.isOnScreen else { return layout.source == .none ? .unknown : base }
        if base == .all { return .all }
        if layout.source == .exact, case .on = base { return base }
        guard let slot = SlotLookup.slot(containingCenterOf: window.bounds, in: slotBounds),
              let current = layout.screen(slot)?.current else { return base }
        return .on(current.id)
    }

    /// Видимые окна по ответу системы — проверка живых данных в самопроверке (только числа): ответ — открытый стол экрана под центром
    /// окна, открытый стол ДРУГОГО экрана (окно на стыке панелей), неоткрытый стол, «на всех столах», ответа нет или «ни на одном».
    public struct VisibleAnswers: Sendable, Equatable {
        public var ownScreenOpen = 0
        public var otherScreenOpen = 0
        public var closed = 0
        public var all = 0
        public var missing = 0
        /// Промахи правила «стол — открытый стол экрана под центром»: ответ не он и не «на всех столах».
        public var misses: Int { otherScreenOpen + closed + missing }

        public init() {}
    }

    /// Видимые окна по ответу системы. Окна вне экранов набора не считаются.
    public static func visibleAnswers(
        _ windows: [CGWindowEntry], layout: DesktopLayout, slotBounds: [SlotID: CGRect], answers: [Int: [String]]
    ) -> VisibleAnswers {
        var result = VisibleAnswers()
        for window in windows {
            guard window.isOnScreen, let slot = SlotLookup.slot(containingCenterOf: window.bounds, in: slotBounds) else { continue }
            switch desktop(answer: answers[window.number]) {
            case .all: result.all += 1
            case .on(let id) where layout.screen(slot)?.current?.id == id: result.ownScreenOpen += 1
            case .on(let id) where layout.isOpen(id): result.otherScreenOpen += 1
            case .on: result.closed += 1
            case .none, .unknown: result.missing += 1
            }
        }
        return result
    }

    /// Сколько видимых окон источник отнёс НЕ к открытому столу их экрана (и не «на все столы»).
    public static func visibilityMisses(
        _ windows: [CGWindowEntry], layout: DesktopLayout, slotBounds: [SlotID: CGRect], answers: [Int: [String]]
    ) -> Int {
        visibleAnswers(windows, layout: layout, slotBounds: slotBounds, answers: answers).misses
    }
}
