import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Цвета. Текст — системные иерархические стили (.primary/.secondary/.tertiary): на стекле macOS сама делает
// их «живыми». Свои цвета — только по смыслу (состояние). Оттенки — из AlignUI владельца, подстроенные под
// светлое и тёмное стекло.
//
// Перенесено из DeskOS (`LimitsDesign/Theme/Palette.swift`, коммит 0e5337c): без цветов сервисов и полос лимитов.
// ═══════════════════════════════════════════════════════════════════════════════

/// Цвет со своим значением для светлой и тёмной темы. Работает и в `ImageRenderer`
/// (разрешается по `colorScheme` окружения, а не по системному оформлению).
public struct Tone: ShapeStyle, Sendable, Hashable {
    public let light: Color
    public let dark: Color

    public init(light: Color, dark: Color) {
        self.light = light
        self.dark = dark
    }

    public init(_ light: UInt32, dark: UInt32? = nil, opacity: Double = 1, darkOpacity: Double? = nil) {
        self.light = Color(hex: light).opacity(opacity)
        self.dark = Color(hex: dark ?? light).opacity(darkOpacity ?? opacity)
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? dark : light
    }

    public func color(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? dark : light
    }

    public func opacity(_ value: Double) -> Tone {
        Tone(light: light.opacity(value), dark: dark.opacity(value))
    }
}

public extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

public enum Palette {
    // MARK: Состояния (AlignUI: success / warning / error / information)
    public static let green = Tone(0x14A85A, dark: 0x3DD68C)
    public static let orange = Tone(0xF07A1F, dark: 0xFF9F45)
    public static let red = Tone(0xE5303D, dark: 0xFF5C66)
    public static let blue = Tone(0x335CFF, dark: 0x6E8BFF)
    /// Цвет акцента системы (выбранное: выбранная расстановка — тем же цветом, что её капсула и отметка).
    public static let accent = Tone(light: .accentColor, dark: .accentColor)

    // MARK: Текст цветом состояния
    /// Яркие цвета состояний хороши для значков и точек, а для СЛОВ на светлой подложке слишком бледны (2–2,8:1): у текста в
    /// светлой теме — тёмные оттенки (≈ 5:1), в тёмной — те же, что у значков.
    public static let greenText = Tone(0x1A7F37, dark: 0x3DD68C)
    public static let orangeText = Tone(0xB54708, dark: 0xFF9F45)
    public static let redText = Tone(0xC4232F, dark: 0xFF5C66)
    public static let blueText = Tone(0x2348D9, dark: 0x6E8BFF)

    /// Оттенок для текста по цвету состояния; прочие цвета — как есть.
    public static func text(_ tone: Tone) -> Tone {
        switch tone {
        case green: greenText
        case orange: orangeText
        case red: redText
        case blue: blueText
        default: tone
        }
    }

    // MARK: Нейтральные
    /// Спокойное состояние: «выключено», подсказки и пометки без тревоги.
    public static let neutral = Tone(light: Color.black.opacity(0.5), dark: Color.white.opacity(0.58))
    /// Дорожка шкалы.
    public static let track = Tone(light: Color.black.opacity(0.075), dark: Color.white.opacity(0.13))
    /// Тонкие разделители.
    public static let hairline = Tone(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.09))
    /// Подложка чипов и мелких плашек.
    public static let chip = Tone(light: Color.black.opacity(0.05), dark: Color.white.opacity(0.08))
}
