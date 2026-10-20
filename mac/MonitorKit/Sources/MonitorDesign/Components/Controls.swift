import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Шаговик «− значение +» — свой: системный `Stepper` стоит на AppKit (на листе состояний — «запрещающий знак»), а его
// кнопки в тестах нажимаются настоящим событием мыши. Кнопки, переключатель и ползунок — системные (`NativeControls.swift`).
// ═══════════════════════════════════════════════════════════════════════════════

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
