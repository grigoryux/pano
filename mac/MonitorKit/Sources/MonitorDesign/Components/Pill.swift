import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Капсула значков в углу окна — как у DeskOS: несколько квадратных кнопок-значков в одной стеклянной капсуле. Выбранная
// подсвечена, у кнопки может гореть точка «нужно внимание». Нарисована на SwiftUI (одинаково в окне и на листах).
// ═══════════════════════════════════════════════════════════════════════════════

public struct IconPillItem: Identifiable {
    public let id: String
    public let symbol: String
    public let label: String
    public var isSelected = false
    /// Точка «нужно внимание» на значке.
    public var needsAttention = false
    /// Сочетание клавиш с ⌘ (работает, пока капсула на экране).
    public var shortcut: Character?
    public let action: () -> Void

    public init(
        id: String, symbol: String, label: String, isSelected: Bool = false, needsAttention: Bool = false,
        shortcut: Character? = nil, action: @escaping () -> Void
    ) {
        self.id = id
        self.symbol = symbol
        self.label = label
        self.isSelected = isSelected
        self.needsAttention = needsAttention
        self.shortcut = shortcut
        self.action = action
    }
}

public struct IconPill: View {
    private let items: [IconPillItem]

    public init(_ items: [IconPillItem]) {
        self.items = items
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                IconPillButton(item: item)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        // Обводка лежит поверх кнопок и без этого глотала бы нажатия на них.
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}

private struct IconPillButton: View {
    let item: IconPillItem
    @State private var hovering = false

    var body: some View {
        Button(action: item.action) {
            Image(systemName: item.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(item.isSelected ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.secondary))
                .frame(width: 36, height: 30)
                .background(Capsule().fill(Color.primary.opacity(item.isSelected ? 0.12 : (hovering ? 0.07 : 0))))
                .overlay(alignment: .topTrailing) {
                    if item.needsAttention {
                        StateDot(Palette.orange, size: 7)
                            .padding(.top, 4)
                            .padding(.trailing, 8)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.shortcut.map { "\(item.label) (⌘\(String($0).uppercased()))" } ?? item.label)
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .modifier(OptionalShortcut(key: item.shortcut))
        .registerFrame("pill.\(item.id)")
    }
}

private struct OptionalShortcut: ViewModifier {
    let key: Character?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        } else {
            content
        }
    }
}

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
