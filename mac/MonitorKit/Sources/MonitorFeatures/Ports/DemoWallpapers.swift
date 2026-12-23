import CoreGraphics
import Foundation
import MonitorCore
import Observation

// ═══════════════════════════════════════════════════════════════════════════════
// Обои для листов состояний, тестов и картинок страницы проекта: одна панорама на все внешние мониторы, у ноутбука — своя. Рисуется
// кодом (чужих картинок в открытом репозитории нет), ровными плоскостями без переходов цвета: ночью — луна и тёмные хребты, днём —
// светлое небо. Оттенки только синие: оранжевое на макете значит «не на месте», и обои не должны с ним спорить.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Observable
public final class DemoWallpapers: WallpaperProviding {
    private struct Key: Hashable {
        var part: CGRect
        var dark: Bool
    }

    /// Общая рамка внешних мониторов: по ней панорама режется на части. Стала другой — макет перерисовывается: иначе вид обоев зависел бы от
    /// того, что нарисовалось раньше, и картинки страницы проекта выходили бы разными от раза к разу.
    private var panorama: CGRect = .null
    @ObservationIgnored private var drawn: [Key: Wallpaper] = [:]

    public init() {}

    public func refresh(for canvas: MonitorsCanvasModel) {
        let fresh = Self.panorama(canvas.monitors)
        if fresh != panorama { panorama = fresh }
    }

    /// Рамка внешних мониторов вместе с отключённым: пропал один — обои остальных не сдвинулись, как и на настоящем столе. Нет внешних — пустая.
    static func panorama(_ monitors: [CanvasMonitor]) -> CGRect {
        monitors.filter { $0.presence != .inactive && !$0.isBuiltIn && $0.duplicateOf == nil }.reduce(CGRect.null) { $0.union($1.bounds) }
    }

    public func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper? {
        guard monitor.bounds.width > 0, monitor.bounds.height > 0 else { return nil }
        // Своё место в панораме — долями; ноутбук и монитор вне рамки показывают картину целиком.
        var part = CGRect(x: 0, y: 0, width: 1, height: 1)
        if !monitor.isBuiltIn, !panorama.isNull, panorama.contains(monitor.bounds) {
            part = CGRect(
                x: (monitor.bounds.minX - panorama.minX) / panorama.width, y: (monitor.bounds.minY - panorama.minY) / panorama.height,
                width: monitor.bounds.width / panorama.width, height: monitor.bounds.height / panorama.height)
        }
        let key = Key(part: part, dark: dark)
        if let known = drawn[key] { return known }
        let aspect = monitor.bounds.width / monitor.bounds.height
        guard let image = Self.draw(part: part, aspect: aspect, dark: dark) else { return nil }
        let thumbnail = WallpaperReader.shrink(image, side: 360) ?? image
        let wallpaper = Wallpaper(image: image, thumbnail: thumbnail, bar: WallpaperReader.topTone(thumbnail, aspect: nil))
        drawn[key] = wallpaper
        return wallpaper
    }

    // MARK: Рисунок

    private struct Colors {
        var sky: UInt32
        var disc: UInt32
        /// Хребты от дальнего к ближнему.
        var ridges: [UInt32]
    }

    private static let night = Colors(sky: 0x18233F, disc: 0xD5DDEE, ridges: [0x223258, 0x1B294B, 0x14203D, 0x0D1730])
    private static let day = Colors(sky: 0x9DBCE3, disc: 0xF7F4EC, ridges: [0x7FA3D3, 0x5F86BE, 0x4169A3, 0x294D83])

    /// Хребет — сумма плавных волн: высота (доля от низа картины) в точке x (доля ширины панорамы, где 1 — ширина трёх мониторов).
    private static func ridge(_ index: Int, _ x: Double) -> Double {
        switch index {
        case 0: 0.56 + 0.075 * sin(x * 7.1 + 0.6) + 0.040 * sin(x * 15.7 + 2.1) + 0.016 * sin(x * 37 + 0.4)
        case 1: 0.43 + 0.080 * sin(x * 5.3 + 2.9) + 0.038 * sin(x * 13.1 + 0.8) + 0.014 * sin(x * 31 + 1.7)
        case 2: 0.30 + 0.070 * sin(x * 6.4 + 4.6) + 0.030 * sin(x * 17.3 + 3.3)
        default: 0.15 + 0.055 * sin(x * 4.7 + 1.2) + 0.022 * sin(x * 11.9 + 5.0)
        }
    }

    private static func draw(part: CGRect, aspect: CGFloat, dark: Bool) -> CGImage? {
        let colors = dark ? night : day
        let width = 1200
        let height = max(1, Int((CGFloat(width) / aspect).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Картина целиком в точках этого монитора: он видит свою часть. Ось Y у Core Graphics вверх.
        let whole = CGSize(width: CGFloat(width) / part.width, height: CGFloat(height) / part.height)
        let shift = CGPoint(x: part.minX * whole.width, y: (1 - part.maxY) * whole.height)
        func fill(_ hex: UInt32) {
            context.setFillColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        fill(colors.sky)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Ширина одного экрана в долях картины: у ноутбука картина — один экран, у панорамы — три. Волны и диск не зависят от этого.
        let span = max(1, whole.width / whole.height / 1.6)
        let radius = whole.height * 0.15
        fill(colors.disc)
        // На панораме — у левого края среднего из трёх мониторов, но целиком на нём: край диска на соседнем читался бы браком.
        context.fillEllipse(in: CGRect(
            x: whole.width * (span > 1.5 ? 0.373 : 0.66) - radius - shift.x, y: whole.height * 0.70 - radius - shift.y,
            width: radius * 2, height: radius * 2))
        for (index, color) in colors.ridges.enumerated() {
            fill(color)
            context.beginPath()
            context.move(to: CGPoint(x: 0, y: 0))
            for step in 0...240 {
                let x = Double(step) / 240 * Double(width)
                let world = (x + shift.x) / whole.width * span / 3
                context.addLine(to: CGPoint(x: x, y: ridge(index, world) * whole.height - shift.y))
            }
            context.addLine(to: CGPoint(x: width, y: 0))
            context.closePath()
            context.fillPath()
        }
        return context.makeImage()
    }
}
