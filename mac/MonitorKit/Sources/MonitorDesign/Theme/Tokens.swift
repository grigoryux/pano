import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Размеры и шрифты. Шрифт — системный SF Pro, числа — SF Pro Rounded с моноширинными цифрами (не «прыгают»
// при обновлении). Текст не мельче 11 pt (HIG). Скругления непрерывные (`.continuous`).
// По мотивам `LimitsDesign/Theme/Tokens.swift` (DeskOS, коммит 0e5337c), без масштаба виджетов.
// ═══════════════════════════════════════════════════════════════════════════════

public enum Metrics {
    /// Скругление панели окна.
    public static let panelRadius: CGFloat = 18
    /// Скругление подложки карточки на странице.
    public static let plateRadius: CGFloat = 18
    /// Поле страницы окна.
    public static let pageMargin: CGFloat = 24
    /// Скругление группы строк.
    public static let groupRadius: CGFloat = 12
    /// Поле внутри панели.
    public static let panelPadding: CGFloat = 14
    /// Зазор между панелями.
    public static let gap: CGFloat = 16
}

public enum Typo {
    /// Заголовок панели.
    public static let title = Font.system(size: 13, weight: .semibold)
    /// Строка списка: имя экрана, профиля, права.
    public static let row = Font.system(size: 12, weight: .medium)
    /// Подпись: подробности, время, причина.
    public static let caption = Font.system(size: 11, weight: .regular)

    /// Число: секунды ожидания, «3 из 4».
    public static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}
