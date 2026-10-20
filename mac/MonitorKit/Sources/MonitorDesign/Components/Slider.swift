import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Ползунок на SwiftUI. Системный `Slider` стоит на AppKit, а `ImageRenderer` рисует такое «запрещающим знаком», поэтому свой:
// одинаково выглядит в окне и на листах состояний, в тестах нажимается настоящим событием мыши. Значение меняется на каждом
// движении, а `onEditingChanged(false)` говорит, что палец отпущен (тогда можно записать в файл).
// ═══════════════════════════════════════════════════════════════════════════════

public struct GlassSlider: View {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let tint: Tone
    private let isEnabled: Bool
    private let accessibilityLabel: String
    private let valueText: (Double) -> String
    private let onEditingChanged: (Bool) -> Void

    @State private var isDragging = false

    private static let thumb: CGFloat = 20
    private static let track: CGFloat = 6

    public init(
        value: Binding<Double>,
        in range: ClosedRange<Double> = 0...1,
        step: Double = 0.01,
        tint: Tone = Palette.blue,
        isEnabled: Bool = true,
        accessibilityLabel: String,
        valueText: @escaping (Double) -> String = { "\(Int($0.rounded()))" },
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.tint = tint
        self.isEnabled = isEnabled
        self.accessibilityLabel = accessibilityLabel
        self.valueText = valueText
        self.onEditingChanged = onEditingChanged
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let travel = max(1, width - Self.thumb)
            let fraction = (clamped(value) - range.lowerBound) / (range.upperBound - range.lowerBound)
            let x = Self.thumb / 2 + travel * fraction
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.track)
                    .frame(height: Self.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(Self.track, x), height: Self.track)
                    .opacity(isEnabled ? 1 : 0.4)
                Circle()
                    .fill(Color.white)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .shadow(color: .black.opacity(0.28), radius: isDragging ? 4 : 2, y: 1)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .scaleEffect(isDragging ? 1.08 : 1)
                    .position(x: x, y: proxy.size.height / 2)
            }
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let ratio = min(max((drag.location.x - Self.thumb / 2) / travel, 0), 1)
                        let raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                        let snapped = (raw / step).rounded() * step
                        let next = clamped(snapped)
                        if next != value { value = next }
                    }
                    .onEnded { _ in
                        guard isDragging else { return }
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : 0.55)
        .animation(.easeOut(duration: 0.12), value: isDragging)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let delta = direction == .increment ? step : -step
            value = clamped(value + delta)
            onEditingChanged(false)
        }
    }

    private func clamped(_ number: Double) -> Double {
        min(max(number, range.lowerBound), range.upperBound)
    }
}
