import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Свои элементы управления. Системные переключатель, пикер и шаговик стоят на AppKit, а `ImageRenderer` рисует
// такое «запрещающим знаком» — поэтому кнопки, переключатель и шаговик нарисованы на SwiftUI: они одинаково
// выглядят в окне и на листах состояний, а в тестах их можно нажать настоящим событием мыши.
// ═══════════════════════════════════════════════════════════════════════════════

/// Кнопка на стекле: скруглённая, с тонким краем. `prominent` — главное действие (синяя), `destructive` — удаление.
public struct GlassButtonStyle: ButtonStyle {
    public enum Emphasis: Sendable {
        case regular
        case prominent
        case destructive
        case quiet
    }

    private let emphasis: Emphasis
    private let large: Bool

    /// - Parameter large: главная кнопка страницы (крупнее, жирнее шрифт).
    public init(_ emphasis: Emphasis = .regular, large: Bool = false) {
        self.emphasis = emphasis
        self.large = large
    }

    public func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(configuration: configuration, emphasis: emphasis, large: large)
    }
}

private struct GlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let emphasis: GlassButtonStyle.Emphasis
    let large: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: large ? 12 : 9, style: .continuous)
        let pressed = configuration.isPressed
        configuration.label
            .font(large ? .system(size: 13, weight: .semibold) : Typo.row)
            .foregroundStyle(foreground)
            .padding(.horizontal, large ? 18 : 12)
            .padding(.vertical, large ? 10 : 7)
            .frame(minHeight: large ? 38 : 28)
            .background(shape.fill(fill(pressed: pressed)))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(pressed ? 0.985 : 1)
            .motion(Motion.press, value: pressed)
            .contentShape(shape)
    }

    private var foreground: AnyShapeStyle {
        switch emphasis {
        case .regular: AnyShapeStyle(.primary)
        case .prominent: AnyShapeStyle(Color.white)
        case .destructive: AnyShapeStyle(Palette.red)
        case .quiet: AnyShapeStyle(.secondary)
        }
    }

    private func fill(pressed: Bool) -> AnyShapeStyle {
        switch emphasis {
        case .regular: AnyShapeStyle(Color.primary.opacity(pressed ? 0.13 : 0.07))
        case .prominent: AnyShapeStyle(Palette.blue.opacity(pressed ? 0.82 : 1))
        case .destructive: AnyShapeStyle(Palette.red.opacity(pressed ? 0.22 : 0.13))
        case .quiet: AnyShapeStyle(Color.primary.opacity(pressed ? 0.08 : 0))
        }
    }

    private var stroke: AnyShapeStyle {
        switch emphasis {
        case .regular: AnyShapeStyle(Palette.hairline)
        case .prominent: AnyShapeStyle(Color.white.opacity(0.25))
        case .destructive: AnyShapeStyle(Palette.red.opacity(0.25))
        case .quiet: AnyShapeStyle(Color.clear)
        }
    }
}

/// Переключатель-«капсула»: дорожка зеленеет при включении, ползунок едет пружиной. Нажимается всей строкой.
public struct GlassSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        GlassSwitchBody(configuration: configuration)
    }
}

private struct GlassSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                track
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityValue(configuration.isOn ? "включено" : "выключено")
        .accessibilityAddTraits(.isToggle)
    }

    private var track: some View {
        ZStack {
            Capsule().fill(configuration.isOn ? AnyShapeStyle(Palette.green) : AnyShapeStyle(Palette.track))
            Capsule().strokeBorder(Color.primary.opacity(configuration.isOn ? 0 : 0.1), lineWidth: 1)
            Circle()
                .fill(Color.white)
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                .padding(2)
                .offset(x: configuration.isOn ? 8 : -8)
        }
        .frame(width: 38, height: 22)
        .motion(Motion.spring, value: configuration.isOn)
    }
}

/// Значение с кнопками «−» и «+»: паузы ожидания в настройках.
public struct ValueStepper: View {
    private let text: String
    private let canDecrease: Bool
    private let canIncrease: Bool
    private let decrease: () -> Void
    private let increase: () -> Void

    public init(
        _ text: String,
        canDecrease: Bool = true,
        canIncrease: Bool = true,
        decrease: @escaping () -> Void,
        increase: @escaping () -> Void
    ) {
        self.text = text
        self.canDecrease = canDecrease
        self.canIncrease = canIncrease
        self.decrease = decrease
        self.increase = increase
    }

    public var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", label: "Меньше", enabled: canDecrease, action: decrease)
            Text(text)
                .font(Typo.number(13))
                .contentTransition(.numericText())
                .frame(minWidth: 84)
            stepButton("plus", label: "Больше", enabled: canIncrease, action: increase)
        }
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        // Рамка — только украшение и нажатий не ловит: у капсулы по горизонтальной оси совпадают вершины дуг, и перехват
        // нажатия ровно по центру строки (замерено в невидимом окне) гасил «−» и «+» в одной строке пикселей.
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1).allowsHitTesting(false))
        .motion(Motion.number, value: text)
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
