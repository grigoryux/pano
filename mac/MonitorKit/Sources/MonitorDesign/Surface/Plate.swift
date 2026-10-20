import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Подложка карточки на стеклянном окне — ровная полупрозрачная «матовая» плашка с тонким краем (как группы в Системных
// настройках и плитки DeskOS). Не стекло: стекло на стекле окна не кладём (у шапки и правой панели стекло рисует система,
// а стеклу нечего «видеть» сквозь другое стекло). Без градиентов, без блика по краю, без тени.
// «Уменьшить прозрачность» — плотная подложка.
// ═══════════════════════════════════════════════════════════════════════════════

public struct Plate: ViewModifier {
    private let cornerRadius: CGFloat
    private let highlighted: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
            .overlay(shape.strokeBorder(stroke, lineWidth: 1).allowsHitTesting(false))
    }

    private var fill: Color {
        let dark = scheme == .dark
        if reduceTransparency { return dark ? Color(hex: 0x2A2B2F) : Color.white }
        if highlighted { return dark ? Color.white.opacity(0.10) : Color.white.opacity(0.85) }
        return dark ? Color.white.opacity(0.055) : Color.white.opacity(0.58)
    }

    private var stroke: Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.075)
    }
}

public extension View {
    /// Подложка карточки.
    func plate(cornerRadius: CGFloat = Metrics.plateRadius, highlighted: Bool = false) -> some View {
        modifier(Plate(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}
