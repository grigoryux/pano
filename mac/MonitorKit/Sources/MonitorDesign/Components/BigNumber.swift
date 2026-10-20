import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Крупное число с мелкой единицей. Капсулы значков в углу окна больше нет: шапка — системная полоса инструментов.
// ═══════════════════════════════════════════════════════════════════════════════

/// Крупное число с мелкой единицей («80 %», «9 окон»): цифры моноширинные, не прыгают при смене.
public struct BigNumber: View {
    private let number: String
    private let unit: String?
    private let size: CGFloat

    public init(_ number: String, unit: String? = nil, size: CGFloat = 34) {
        self.number = number
        self.unit = unit
        self.size = size
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(number)
                .font(.system(size: size, weight: .light, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            if let unit {
                Text(unit)
                    .font(.system(size: max(12, size * 0.4), weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
