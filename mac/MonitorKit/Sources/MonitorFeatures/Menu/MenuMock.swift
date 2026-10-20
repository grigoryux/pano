import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макеты для листов состояний: как выглядят системное меню и строка меню. Меню рисуется по тому же `MenuSpec`, по
// которому строится живое, а значок — та же шаблонная картинка, что стоит в строке меню. Настоящее меню нарисует
// система; макет нужен, чтобы глазами проверить тексты, порядок и что выключено в каждом состоянии.
// ═══════════════════════════════════════════════════════════════════════════════

/// Системное меню по описанию: строка состояния, пункты, переключатель, разделители.
public struct MenuMock: View {
    private let spec: MenuSpec
    private let width: CGFloat

    /// - Parameter width: настоящее меню подгоняет ширину под самую длинную строку; макету её задают (строка «Последнее действие» длиннее).
    public init(spec: MenuSpec, width: CGFloat = 292) {
        self.spec = spec
        self.width = width
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(spec.items) { item in
                rowView(item)
            }
        }
        .padding(6)
        .frame(width: width)
        .tileSurface(cornerRadius: 12)
    }

    @ViewBuilder
    private func rowView(_ item: MenuSpec.Item) -> some View {
        switch item {
        case .status(let title, let symbol, _):
            row(symbol: symbol, title: title, enabled: false, shortcut: nil)
        case .lastAction(let title, let symbol, _):
            row(symbol: symbol, title: title, enabled: false, shortcut: nil)
        case .command(let command):
            row(symbol: command.symbol, title: command.title, enabled: command.enabled, shortcut: command.shortcut)
        case .autoRestore(let isOn, let enabled):
            row(symbol: isOn ? "checkmark" : nil, title: "Автовосстановление", enabled: enabled, shortcut: nil)
        case .divider:
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
                .padding(.vertical, 5)
                .padding(.horizontal, 4)
        }
    }

    private func row(symbol: String?, title: String, enabled: Bool, shortcut: Character?) -> some View {
        HStack(spacing: 8) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                } else {
                    Color.clear
                }
            }
            .frame(width: 16)
            Text(title)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer(minLength: 12)
            if let shortcut {
                Text("⌘\(String(shortcut).uppercased())")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .opacity(enabled ? 1 : 0.38)
    }
}

/// Кусок строки меню со значком программы: так значок выглядит на светлой и тёмной строке.
public struct MenuBarMock: View {
    private let glyph: MenuBarGlyph
    @Environment(\.colorScheme) private var scheme

    public init(glyph: MenuBarGlyph) {
        self.glyph = glyph
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi").font(.system(size: 12, weight: .medium)).opacity(0.85)
            Image(nsImage: MenuBarGlyphRenderer.image(for: glyph))
                .renderingMode(.template)
            Image(systemName: "battery.75percent").font(.system(size: 14, weight: .regular)).opacity(0.85)
            Text("Пн 15:32")
                .font(.system(size: 13, weight: .medium))
                .opacity(0.85)
        }
        .foregroundStyle(.primary)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Capsule().fill(scheme == .dark ? Color.black.opacity(0.42) : Color.white.opacity(0.55)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Строка меню: \(glyph.symbol)")
    }
}
