import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Подложка модуля на стеклянном окне — ровная полупрозрачная плашка, без обводки, блика, тени и градиентов: край виден по самой заливке.
// Рамка вокруг каждой плашки и плашки внутри плашек превращали страницу в чертёж. Не стекло: стекло на стекле окна не кладём (у шапки,
// кнопок и правой панели стекло рисует система, а стеклу нечего «видеть» сквозь другое стекло).
// «Уменьшить прозрачность» — плотная подложка; «Увеличить контрастность» — край всё-таки обведён.
// ═══════════════════════════════════════════════════════════════════════════════

public struct Plate: ViewModifier {
    private let cornerRadius: CGFloat
    private let highlighted: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    public init(cornerRadius: CGFloat, highlighted: Bool = false) {
        self.cornerRadius = cornerRadius
        self.highlighted = highlighted
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .background(shape.fill(fill))
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(0.4), lineWidth: 1).allowsHitTesting(false)
                }
            }
    }

    private var fill: Color {
        let dark = scheme == .dark
        if reduceTransparency {
            return dark ? Color(hex: highlighted ? 0x36373C : 0x2A2B2F) : Color(hex: highlighted ? 0xF4F4F6 : 0xFFFFFF)
        }
        return dark ? Color.white.opacity(highlighted ? 0.11 : 0.065) : Color.white.opacity(highlighted ? 0.95 : 0.72)
    }
}

public extension View {
    /// Подложка модуля.
    func plate(cornerRadius: CGFloat = Metrics.plateRadius, highlighted: Bool = false) -> some View {
        modifier(Plate(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}
