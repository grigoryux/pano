import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Подложка карточки — как у системных панелей macOS 26: жидкое стекло с тонким светлым краем. В PNG-снимках
// настоящее стекло не рисуется (ImageRenderer не видит, что под окном), поэтому там — имитация: полупрозрачная
// заливка, блик по краю и мягкая тень. «Уменьшить прозрачность» — плотная подложка.
//
// Перенесено из DeskOS (`LimitsDesign/Surface/TileSurface.swift`, коммит 0e5337c) без наклона плитки.
// ═══════════════════════════════════════════════════════════════════════════════

public enum TileSurfaceStyle: String, Sendable, CaseIterable {
    /// Жидкое стекло (по умолчанию).
    case glass
    /// Плотная подложка.
    case solid
}

public extension EnvironmentValues {
    @Entry var tileSurfaceStyle: TileSurfaceStyle = .glass
}

public struct TileSurface: ViewModifier {
    private let cornerRadius: CGFloat
    private let highlighted: Bool
    @Environment(\.staticRender) private var staticRender
    @Environment(\.tileSurfaceStyle) private var style
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    public init(cornerRadius: CGFloat, highlighted: Bool = false) {
        self.cornerRadius = cornerRadius
        self.highlighted = highlighted
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = scheme == .dark
        // Тень принадлежит подложке, а не содержимому: иначе у яркой кнопки внутри карточки появляется своё свечение.
        if style == .solid || reduceTransparency {
            content
                .clipShape(shape)
                .background {
                    ZStack {
                        outerShadow(shape: shape, opacity: dark ? 0.35 : 0.08, radius: 10, y: 3)
                        shape.fill(dark ? Color(hex: 0x1D1E22) : Color(hex: 0xFFFFFF))
                    }
                }
                .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
        } else if staticRender {
            content
                .clipShape(shape)
                .background {
                    ZStack {
                        outerShadow(shape: shape, opacity: dark ? 0.32 : 0.10, radius: 14, y: 5)
                        simulatedGlass(shape: shape, dark: dark)
                    }
                }
                .overlay(rim(shape: shape, dark: dark))
        } else {
            content
                .clipShape(shape)
                .background { Color.clear.glassEffect(.regular.tint(tint(dark: dark)), in: shape) }
                .overlay(rim(shape: shape, dark: dark).opacity(0.7))
        }
    }

    /// Тень только СНАРУЖИ карточки: стекло полупрозрачное, и тень под ним просвечивала бы тёмным пятном у краёв.
    private func outerShadow(shape: RoundedRectangle, opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        shape.fill(Color.black)
            .shadow(color: .black.opacity(opacity), radius: radius, y: y)
            .mask {
                Rectangle()
                    .padding(-60)
                    .overlay { shape.fill(Color.black).blendMode(.destinationOut) }
                    .compositingGroup()
            }
    }

    private func tint(dark: Bool) -> Color {
        let base = dark ? Color.black.opacity(0.18) : Color.white.opacity(0.28)
        return highlighted ? (dark ? Color.white.opacity(0.06) : Color.white.opacity(0.42)) : base
    }

    /// Имитация стекла для снимков: молочная заливка поверх размытого фона окна.
    private func simulatedGlass(shape: RoundedRectangle, dark: Bool) -> some View {
        ZStack {
            shape.fill(dark ? Color(hex: 0x24262C).opacity(0.72) : Color.white.opacity(0.66))
            shape.fill(LinearGradient(
                colors: [Color.white.opacity(dark ? 0.07 : 0.32), Color.white.opacity(0)],
                startPoint: .top, endPoint: .center
            ))
        }
    }

    /// Светлый край стекла: ярче сверху, гаснет книзу.
    private func rim(shape: RoundedRectangle, dark: Bool) -> some View {
        shape.strokeBorder(
            LinearGradient(
                colors: [Color.white.opacity(dark ? 0.24 : 0.85), Color.white.opacity(dark ? 0.05 : 0.25)],
                startPoint: .top, endPoint: .bottom
            ),
            lineWidth: 1
        )
    }
}

public extension View {
    /// Подложка карточки.
    func tileSurface(cornerRadius: CGFloat, highlighted: Bool = false) -> some View {
        modifier(TileSurface(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}
