import AppKit
import MonitorDesign

// ═══════════════════════════════════════════════════════════════════════════════
// Цвет программы по её значку: строка заголовка окна на макете — приглушённого цвета своего значка, поэтому мессенджер, почта и заметки
// узнаются ещё до того, как глаз доберётся до самого значка. Чёрно-белый и пёстрый значок цвета не даёт — окно остаётся нейтральным.
//
// Чистый расчёт: точки значка раскладываются по кругу оттенков (24 дольки), вес точки — насколько она цветная, яркая и непрозрачная;
// главный цвет — самая тяжёлая долька вместе с соседями. Мало цветного (`minimumShare`) или цветов несколько поровну
// (`minimumFocus`) — цвета нет.
// ═══════════════════════════════════════════════════════════════════════════════

/// Главный цвет значка: оттенок и насыщенность от 0 до 1.
public struct IconTint: Equatable, Sendable {
    public var hue: Double
    public var saturation: Double

    public init(hue: Double, saturation: Double) {
        self.hue = hue
        self.saturation = saturation
    }

    static let slices = 24
    /// Какая часть значка должна быть цветной.
    static let minimumShare = 0.08
    /// Какая часть цветного должна приходиться на главный цвет. Замер по значкам системы и частых программ (24.12.2026): у одноцветных —
    /// от 0,69, у пёстрых (браузер из четырёх цветов, «Фото», «Карты») — до 0,48: взять у такого один цвет значило бы угадывать.
    static let minimumFocus = 0.6

    /// - Parameter pixels: точки значка подряд, по четыре байта: красный, зелёный, синий, непрозрачность (умноженная).
    static func dominant(_ pixels: [UInt8]) -> IconTint? {
        var weights = [Double](repeating: 0, count: slices)
        var vectors = [(x: Double, y: Double, saturation: Double)](repeating: (0, 0, 0), count: slices)
        var opaque = 0.0
        var colourful = 0.0
        for start in stride(from: 0, to: pixels.count - 3, by: 4) {
            let alpha = Double(pixels[start + 3]) / 255
            guard alpha > 0.35 else { continue }
            opaque += alpha
            let red = min(Double(pixels[start]) / 255 / alpha, 1)
            let green = min(Double(pixels[start + 1]) / 255 / alpha, 1)
            let blue = min(Double(pixels[start + 2]) / 255 / alpha, 1)
            let high = max(red, green, blue)
            let chroma = high - min(red, green, blue)
            // Почти серое и почти чёрное цветом не считается: у белого значка на краях всегда есть слабый оттенок.
            guard high > 0.18, chroma > 0.12 else { continue }
            let saturation = chroma / high
            let hue = Self.hue(red: red, green: green, blue: blue, high: high, chroma: chroma)
            let weight = alpha * chroma * (0.4 + 0.6 * high)
            colourful += alpha
            let slice = min(slices - 1, Int(hue * Double(slices)))
            weights[slice] += weight
            // Оттенок усредняется по кругу: красный лежит по обе стороны нуля.
            vectors[slice].x += cos(hue * 2 * .pi) * weight
            vectors[slice].y += sin(hue * 2 * .pi) * weight
            vectors[slice].saturation += saturation * weight
        }
        guard opaque > 0, colourful / opaque >= minimumShare else { return nil }
        func around(_ slice: Int) -> [Int] { [(slice + slices - 1) % slices, slice, (slice + 1) % slices] }
        // Середина группы — сама тяжёлая: иначе красный и жёлтый по краям пустой дольки сложились бы в оранжевый, которого в значке нет.
        let peaks = (0..<slices).filter { slice in weights[slice] > 0 && around(slice).allSatisfy { weights[$0] <= weights[slice] } }
        guard let best = peaks.max(by: { lhs, rhs in
            around(lhs).reduce(0) { $0 + weights[$1] } < around(rhs).reduce(0) { $0 + weights[$1] }
        }) else { return nil }
        let group = around(best)
        let total = group.reduce(0) { $0 + weights[$1] }
        guard total > 0, total / weights.reduce(0, +) >= minimumFocus else { return nil }
        let x = group.reduce(0) { $0 + vectors[$1].x }
        let y = group.reduce(0) { $0 + vectors[$1].y }
        var hue = atan2(y, x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        return IconTint(hue: hue, saturation: min(1, group.reduce(0) { $0 + vectors[$1].saturation } / total))
    }

    private static func hue(red: Double, green: Double, blue: Double, high: Double, chroma: Double) -> Double {
        let sector: Double = if high == red {
            ((green - blue) / chroma).truncatingRemainder(dividingBy: 6)
        } else if high == green {
            (blue - red) / chroma + 2
        } else {
            (red - green) / chroma + 4
        }
        let hue = sector / 6
        return hue < 0 ? hue + 1 : hue
    }

    /// Цвет значка: значок рисуется маленьким (32×32) и считается по точкам.
    @MainActor
    static func of(_ image: NSImage) -> IconTint? {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            var area = CGRect(x: 0, y: 0, width: side, height: side)
            guard let picture = image.cgImage(forProposedRect: &area, context: nil, hints: nil) else { return false }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? dominant(pixels) : nil
    }
}
