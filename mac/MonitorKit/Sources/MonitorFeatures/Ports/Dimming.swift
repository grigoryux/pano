import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Затемнение экранов: тёмный слой поверх экрана (настоящей яркости у панелей владельца нет — запрос яркости не отвечает,
// у правой панели через DisplayLink канала нет). Порт к живому слою (`MonitorMac/Dimming/ScreenDimmer`): окно слоя вешает
// на экраны, не берёт ни фокус, ни мышь. Включает ТОЛЬКО владелец (шаговик в «Настройках»); при нуле окон нет вообще.
// ═══════════════════════════════════════════════════════════════════════════════

/// Правила затемнения: что можно выбрать.
public enum DimmingRules {
    /// Шаг ползунка и кнопок, процентов.
    public static let step = 5
    /// Предел: выше экран перестаёт читаться, и владелец может не найти, как его вернуть.
    public static let maximum = 70

    public static func clamped(_ percent: Int) -> Int {
        let rounded = Int((Double(percent) / Double(step)).rounded()) * step
        return min(max(rounded, 0), maximum)
    }
}

/// Живой слой затемнения.
@MainActor
public protocol DimmingControlling: AnyObject {
    /// Задаёт затемнение по подписям экранов (проценты 0…70). Экраны, которых в словаре нет или у которых 0, не затемняются;
    /// пустой словарь убирает затемнение со всех экранов.
    func apply(levels: [String: Int])
}

/// Подставной слой: запоминает, что у него просили (тесты и листы состояний; на экране ничего не появляется).
@MainActor
public final class FakeDimmer: DimmingControlling {
    public private(set) var applied: [[String: Int]] = []

    public init() {}

    public func apply(levels: [String: Int]) { applied.append(levels) }

    /// Последнее заданное затемнение.
    public var current: [String: Int] { applied.last ?? [:] }
}
