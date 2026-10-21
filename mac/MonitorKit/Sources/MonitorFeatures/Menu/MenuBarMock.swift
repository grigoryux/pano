import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макеты для листов состояний: как выглядят строка меню со значком и панель из неё. Панель рисуется тем же `MenuPopover`, что
// стоит в программе, а значок — та же шаблонная картинка, что в строке меню; макет добавляет только рамку, которую в программе
// рисует система (скругление, тень, подложка).
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамка панели из строки меню для листов: системную стеклянную подложку панели рисует macOS, листу она не видна — здесь её
/// имитация (полупрозрачная, как стекло над «рабочим столом»), скругление и тень.
public struct PopoverMock<Content: View>: View {
    private let content: Content
    @Environment(\.colorScheme) private var scheme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content
            .background(shape.fill(scheme == .dark ? Color(hex: 0x26282D).opacity(0.92) : Color(hex: 0xF4F5F7).opacity(0.90)))
            .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 1))
            // Один слой: тень — от панели целиком, а не от каждой плитки и кнопки внутри неё.
            .compositingGroup()
            .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.20), radius: 18, y: 8)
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
