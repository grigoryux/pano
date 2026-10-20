import CoreGraphics
import Foundation
import MonitorCore

// Геометрия окон. Вся математика — в общих координатах CoreGraphics: начало в левом верхнем углу главного экрана,
// ось Y вниз, экраны выше главного имеют отрицательный Y. Переворачивать ось нужно один раз, при чтении
// `NSScreen.visibleFrame` (это делает живой слой, не этот модуль).

/// Допуски сравнения окна с целью. Одни и те же для планировщика («уже на месте») и для проверки после
/// перемещения: положение ±2 пт по каждой оси, размер ±3 пт или 1 % стороны — что больше.
public struct FrameTolerance: Sendable, Equatable {
    public var position: CGFloat
    public var sizePoints: CGFloat
    public var sizeFraction: CGFloat

    public init(position: CGFloat = 2, sizePoints: CGFloat = 3, sizeFraction: CGFloat = 0.01) {
        self.position = position
        self.sizePoints = sizePoints
        self.sizeFraction = sizeFraction
    }

    public static let standard = FrameTolerance()

    /// Запас на сумму плавающей точки: 2,0000000001 пт — это всё ещё 2 пт.
    private static let epsilon: CGFloat = 1e-6

    /// Допустимое расхождение по размеру для стороны длиной `side`.
    public func sizeSlack(for side: CGFloat) -> CGFloat {
        max(sizePoints, abs(side) * sizeFraction)
    }

    public func positionMatches(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) <= position + Self.epsilon && abs(a.y - b.y) <= position + Self.epsilon
    }

    public func sizeMatches(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) <= sizeSlack(for: max(a.width, b.width)) + Self.epsilon
            && abs(a.height - b.height) <= sizeSlack(for: max(a.height, b.height)) + Self.epsilon
    }

    /// Окно `frame` уже стоит там, где требуется `target`.
    public func isWithin(_ frame: CGRect, of target: CGRect) -> Bool {
        positionMatches(frame.origin, target.origin) && sizeMatches(frame.size, target.size)
    }
}

/// Экран слота для окон: полные границы и видимая область (без строки меню и Dock). Обе в общих координатах CG.
public struct DisplayArea: Sendable, Equatable {
    public var bounds: CGRect
    public var visibleFrame: CGRect

    /// Видимая область не задана или не лежит на экране — берётся весь экран.
    public init(bounds: CGRect, visibleFrame: CGRect? = nil) {
        self.bounds = bounds
        let candidate = (visibleFrame ?? bounds).intersection(bounds)
        self.visibleFrame = (candidate.isNull || candidate.isEmpty) ? bounds : candidate
    }
}

/// Какому экрану принадлежит окно.
enum SlotLookup {
    /// Слот, чьи границы содержат центр окна. Если границы пересекаются (зеркало), выигрывает меньший `SlotID`:
    /// ответ не зависит от порядка словаря.
    static func slot(containingCenterOf frame: CGRect, in bounds: [SlotID: CGRect]) -> SlotID? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        for slot in bounds.keys.sorted() {
            if let rect = bounds[slot], rect.contains(center) { return slot }
        }
        return nil
    }
}

extension CGRect {
    /// Сдвигает прямоугольник внутрь `container` по минимальному пути; если он больше контейнера по стороне,
    /// прижимается к левому/верхнему краю. Размер не меняется.
    func shifted(inside container: CGRect) -> CGRect {
        var result = self
        if result.width >= container.width {
            result.origin.x = container.minX
        } else {
            result.origin.x = min(max(result.minX, container.minX), container.maxX - result.width)
        }
        if result.height >= container.height {
            result.origin.y = container.minY
        } else {
            result.origin.y = min(max(result.minY, container.minY), container.maxY - result.height)
        }
        return result
    }

    /// Расстояние между левыми верхними углами (для «наименьшего пути» при равенстве баллов).
    func travel(to other: CGRect) -> CGFloat {
        let dx = other.minX - minX
        let dy = other.minY - minY
        return (dx * dx + dy * dy).squareRoot()
    }
}
