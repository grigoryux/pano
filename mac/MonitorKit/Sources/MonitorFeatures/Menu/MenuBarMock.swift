import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макеты для листов состояний: как выглядят строка меню со значком и панель из неё. Панель рисуется тем же `MenuPopover`, что
// стоит в программе, а значок — та же шаблонная картинка, что в строке меню; макет добавляет только рамку, которую в программе
// рисует система (скругление, тень, подложка).
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамка панели из строки меню для листов: подложка, скругление, тень.
public struct PopoverMock<Content: View>: View {
    private let content: Content
    @Environment(\.colorScheme) private var scheme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(scheme == .dark ? Color(hex: 0x1F2024) : Color(hex: 0xF6F6F8)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.30), radius: 16, y: 7)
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
