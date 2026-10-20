import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панорама. Три панели стоят в ряд как одно широкое окно в сумерки: одна картинка течёт через все экраны и режется рамками.
// Это единственное «яркое» место в оформлении (на нём держится имя PANO); всё вокруг — спокойное стекло. Цвета приглушены,
// чтобы значки приложений и призраки окон читались поверх.
// ═══════════════════════════════════════════════════════════════════════════════

public enum Panorama {
    private static let dusk: [Color] = [
        Color(hex: 0x14254E), Color(hex: 0x27296A), Color(hex: 0x472D70), Color(hex: 0x7B3A66), Color(hex: 0xAA5A52),
    ]
    private static let dawn: [Color] = [
        Color(hex: 0xC9DCFF), Color(hex: 0xD6CFFF), Color(hex: 0xEBD0F4), Color(hex: 0xFFD8D6), Color(hex: 0xFFE4C6),
    ]

    /// Цвета картинки слева направо.
    public static func gradient(_ scheme: ColorScheme) -> Gradient {
        let colors = scheme == .dark ? dusk : dawn
        let last = Double(colors.count - 1)
        return Gradient(stops: colors.enumerated().map { Gradient.Stop(color: $0.element, location: Double($0.offset) / last) })
    }

    /// Заливка экрана, лежащего в `rect`, когда вся картинка растянута на `span` (горизонтально): соседние экраны продолжают друг друга.
    public static func fill(for rect: CGRect, span: CGRect, scheme: ColorScheme) -> LinearGradient {
        let width = max(rect.width, 1)
        let spanWidth = max(span.width, 1)
        return LinearGradient(
            gradient: gradient(scheme),
            startPoint: UnitPoint(x: (span.minX - rect.minX) / width, y: 0.5),
            endPoint: UnitPoint(x: (span.minX + spanWidth - rect.minX) / width, y: 0.5)
        )
    }

    /// Свет сверху и тень снизу: экран выглядит объёмным, а не плоской заливкой.
    public static func depth(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: scheme == .dark
                ? [Color.white.opacity(0.10), Color.clear, Color.black.opacity(0.30)]
                : [Color.white.opacity(0.35), Color.clear, Color.black.opacity(0.08)],
            startPoint: .top, endPoint: .bottom
        )
    }
}
