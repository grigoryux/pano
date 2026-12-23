import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Настоящее «жидкое стекло» macOS 26 — у плавающих над страницей элементов (сообщение об итоге внизу окна); стеклянные кнопки —
// `PanoGlassButtonStyle`. На листе состояний стекло пропадает целиком вместе с надписью (замер 20.10), на снимке настоящего окна его не
// видно: там — плотная плашка того же размера.
// ═══════════════════════════════════════════════════════════════════════════════

public struct FloatingGlass: ViewModifier {
    private let cornerRadius: CGFloat
    @Environment(\.staticRender) private var staticRender
    @Environment(\.drawnGlass) private var drawnGlass
    @Environment(\.colorScheme) private var scheme

    public init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if staticRender || drawnGlass {
            content
                .background(shape.fill(scheme == .dark ? Color(hex: 0x2C2D31).opacity(0.96) : Color.white.opacity(0.94)))
                .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 1))
                // Один слой: тень — от плашки целиком, а не от значка и каждой строки текста.
                .compositingGroup()
                .shadow(color: .black.opacity(scheme == .dark ? 0.40 : 0.14), radius: 14, y: 5)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

public extension View {
    /// Плавающее стекло (сообщение об итоге).
    func floatingGlass(cornerRadius: CGFloat = 16) -> some View {
        modifier(FloatingGlass(cornerRadius: cornerRadius))
    }
}
