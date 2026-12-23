import CoreGraphics
import MonitorCore
@testable import MonitorFeatures

/// Квадратные обои, как системные (6016×6016): «Заполнить» кладёт их на широкий экран с запасом сверху и снизу, и невидимая часть картинки выше
/// самого монитора. С ними идут ВСЕ тесты с нажатиями (`ModelRig`): рисованные обои — ровно по экрану, и кнопка, которую закрыл невидимый край
/// настоящих обоев, в тестах нажималась бы, а у владельца — нет.
@MainActor
final class SquareWallpapers: WallpaperProviding {
    static let shared = SquareWallpapers()

    private let picture: Wallpaper? = {
        let side = 600
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.45, blue: 0.60, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage().map { Wallpaper(image: $0, bar: 0x59739A) }
    }()

    func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper? {
        monitor.presence == .active ? picture : nil
    }

    func refresh(for canvas: MonitorsCanvasModel) {}
}
