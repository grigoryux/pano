import AppKit

// ═══════════════════════════════════════════════════════════════════════════════
// Значок в строке меню: «два экрана» и справа пометка («3/4», галочка, пауза). Рисуется сам, одной шаблонной
// картинкой: macOS красит её под светлую и тёмную строку меню и под обои. Картинка собирается заранее в битовую
// карту (а не ленивой функцией рисования): так её можно показать и в тесте, и на листе состояний, и она не зависит
// от потока, на котором строка меню решит её нарисовать.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public enum MenuBarGlyphRenderer {
    /// Высота значка в точках: строка меню — 24, значок чуть ниже.
    public static let height: CGFloat = 18

    private static var cache: [MenuBarGlyph: NSImage] = [:]

    /// Шаблонная картинка значка. Одинаковые значки берутся из кэша: строка меню перерисовывается часто.
    public static func image(for glyph: MenuBarGlyph) -> NSImage {
        if let cached = cache[glyph] { return cached }
        let image = render(glyph)
        cache[glyph] = image
        return image
    }

    private static func render(_ glyph: MenuBarGlyph) -> NSImage {
        let base = symbol(glyph.symbol, pointSize: 15, weight: .regular)
        let baseSize = base?.size ?? NSSize(width: 20, height: 14)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.black,
        ]
        var badgeText: NSAttributedString?
        var badgeSymbol: NSImage?
        switch glyph.badge {
        case .text(let text): badgeText = NSAttributedString(string: text, attributes: attributes)
        case .symbol(let name): badgeSymbol = symbol(name, pointSize: 11, weight: .bold)
        case nil: break
        }
        let badgeSize = badgeText?.size() ?? badgeSymbol?.size ?? .zero
        let gap: CGFloat = badgeSize.width > 0 ? 3 : 0
        let size = NSSize(width: ceil(baseSize.width + gap + badgeSize.width), height: height)

        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        // Размер в точках — ДО контекста: иначе контекст рисует в пикселях, и всё выходит вдвое мельче.
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return NSImage(size: size) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context

        let baseRect = NSRect(x: 0, y: (size.height - baseSize.height) / 2, width: baseSize.width, height: baseSize.height)
        draw(base, in: baseRect)
        let badgeRect = NSRect(x: baseSize.width + gap, y: (size.height - badgeSize.height) / 2, width: badgeSize.width, height: badgeSize.height)
        if let badgeText {
            badgeText.draw(in: badgeRect)
        } else if let badgeSymbol {
            draw(badgeSymbol, in: badgeRect)
        }

        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    private static func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    /// Рисует знак чёрным по его собственной форме: чёрный с прозрачностью — то, что нужно шаблону.
    private static func draw(_ image: NSImage?, in rect: NSRect) {
        guard let image else { return }
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSColor.black.setFill()
        rect.fill(using: .sourceIn)
    }
}
