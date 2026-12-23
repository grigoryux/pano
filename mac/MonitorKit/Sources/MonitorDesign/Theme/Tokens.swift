import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Размеры и шрифты. Шрифт — системный SF Pro, числа — SF Pro Rounded с моноширинными цифрами (не «прыгают»
// при обновлении). Текст не мельче 11 pt (HIG). Скругления непрерывные (`.continuous`).
// По мотивам `LimitsDesign/Theme/Tokens.swift` (DeskOS, коммит 0e5337c), без масштаба виджетов.
// ═══════════════════════════════════════════════════════════════════════════════

public enum Metrics {
    /// Скругление панели окна.
    public static let panelRadius: CGFloat = 18
    /// Скругление модуля на странице (монитор, список «Не вернула N окон»).
    public static let plateRadius: CGFloat = 20
    /// Скругление картинки профиля.
    public static let pictureRadius: CGFloat = 16
    /// Поле страницы окна.
    public static let pageMargin: CGFloat = 24
    /// Скругление группы строк в «Настройках» и плашек панели из строки меню.
    public static let groupRadius: CGFloat = 16
    /// Поле строки внутри группы слева и справа.
    public static let rowMargin: CGFloat = 16
    /// Поле внутри панели.
    public static let panelPadding: CGFloat = 14
    /// Зазор между панелями.
    public static let gap: CGFloat = 16
}

public enum Typo {
    /// Состояние — самое крупное на странице: «Всё на месте».
    public static func headline(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold) }
    /// Заголовок раздела страницы.
    public static let section = Font.system(size: 15, weight: .semibold)
    /// Заголовок панели.
    public static let title = Font.system(size: 13, weight: .semibold)
    /// Строка группы: название настройки, запомненные мониторы — кеглем системы.
    public static let row = Font.system(size: 13, weight: .regular)
    /// Подпись: подробности, время, причина.
    public static let caption = Font.system(size: 11, weight: .regular)

    /// Число: секунды ожидания, «3 из 4».
    public static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}
