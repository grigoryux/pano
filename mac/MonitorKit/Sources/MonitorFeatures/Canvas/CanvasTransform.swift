import CoreGraphics
import Foundation

/// Перевод между общими точками экранов (начало — левый верхний угол главного экрана, ось Y вниз, экраны выше
/// главного — с отрицательным Y) и точками холста. Чистое значение: холст и перетаскивание считают по нему одно и то же.
public struct CanvasTransform: Equatable, Sendable {
    /// Объединение границ всех экранов, общие точки.
    public let bounds: CGRect
    /// Сколько точек холста приходится на одну общую точку.
    public let scale: CGFloat
    /// Где на холсте лежит левый верхний угол `bounds`.
    public let origin: CGPoint

    /// Готовый масштаб и место: раскладка макета (`StageLayout`) считает поля под подписи сама.
    init(bounds: CGRect, scale: CGFloat, origin: CGPoint) {
        self.bounds = bounds
        self.scale = scale
        self.origin = origin
    }

    /// Вписывает `bounds` в холст `size` с полями `padding` по всем сторонам, по центру.
    public init(bounds: CGRect, fitting size: CGSize, padding: CGFloat = 0) {
        self.bounds = bounds
        let inner = CGSize(width: max(1, size.width - 2 * padding), height: max(1, size.height - 2 * padding))
        if bounds.width > 0, bounds.height > 0 {
            scale = min(inner.width / bounds.width, inner.height / bounds.height)
        } else {
            scale = 1
        }
        let used = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        origin = CGPoint(x: (size.width - used.width) / 2, y: (size.height - used.height) / 2)
    }

    /// Высота холста для ширины: экраны вписываются без искажений, высота ограничена пределами (чтобы очень
    /// вытянутая раскладка не давала тонкую полоску, а очень высокая — не уходила за окно).
    public static func height(for width: CGFloat, bounds: CGRect, padding: CGFloat, limits: ClosedRange<CGFloat> = 150...340) -> CGFloat {
        guard bounds.width > 0, bounds.height > 0 else { return limits.lowerBound }
        let scale = max(1, width - 2 * padding) / bounds.width
        let natural = bounds.height * scale + 2 * padding
        return min(max(natural, limits.lowerBound), limits.upperBound)
    }

    public func canvasPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (point.x - bounds.minX) * scale, y: origin.y + (point.y - bounds.minY) * scale)
    }

    public func canvasRect(_ rect: CGRect) -> CGRect {
        CGRect(origin: canvasPoint(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    public func globalPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: bounds.minX + (point.x - origin.x) / scale, y: bounds.minY + (point.y - origin.y) / scale)
    }

    public func globalRect(_ rect: CGRect) -> CGRect {
        CGRect(origin: globalPoint(rect.origin), size: CGSize(width: rect.width / scale, height: rect.height / scale))
    }
}
