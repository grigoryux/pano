import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Подложка модуля на стеклянном окне — ровная полупрозрачная плашка, без обводки, блика, тени и градиентов: край виден по самой заливке.
// Рамка вокруг каждой плашки и плашки внутри плашек превращали страницу в чертёж. Не стекло: стекло на стекле окна не кладём (у шапки,
// кнопок и правой панели стекло рисует система, а стеклу нечего «видеть» сквозь другое стекло).
// «Уменьшить прозрачность» — плотная подложка; «Увеличить контрастность» — край всё-таки обведён.
// ═══════════════════════════════════════════════════════════════════════════════

/// На чём лежит плашка: от этого, чем её видно в светлой теме.
public enum PlateGround: Sendable {
    /// Стекло окна — серее плашки: плашка белая.
    case window
    /// Системная панель — из строки меню или правая панель окна: она сама почти белая, белая плашка на ней пропала бы; плашка чуть темнее.
    case panel
}

public struct Plate: ViewModifier {
    private let cornerRadius: CGFloat
    private let highlighted: Bool
    private let ground: PlateGround
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    public init(cornerRadius: CGFloat, highlighted: Bool = false, ground: PlateGround = .window) {
        self.cornerRadius = cornerRadius
        self.highlighted = highlighted
        self.ground = ground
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
        switch (scheme == .dark, ground) {
        case (true, _):
            reduceTransparency ? Color(hex: highlighted ? 0x36373C : 0x2A2B2F) : Color.white.opacity(highlighted ? 0.11 : 0.065)
        case (false, .window):
            reduceTransparency ? Color(hex: highlighted ? 0xF4F4F6 : 0xFFFFFF) : Color.white.opacity(highlighted ? 0.95 : 0.72)
        case (false, .panel):
            reduceTransparency ? Color(hex: highlighted ? 0xE8E8EB : 0xF1F1F3) : Color.black.opacity(highlighted ? 0.08 : 0.045)
        }
    }
}

public extension View {
    /// Подложка модуля.
    func plate(cornerRadius: CGFloat = Metrics.plateRadius, highlighted: Bool = false, on ground: PlateGround = .window) -> some View {
        modifier(Plate(cornerRadius: cornerRadius, highlighted: highlighted, ground: ground))
    }
}
