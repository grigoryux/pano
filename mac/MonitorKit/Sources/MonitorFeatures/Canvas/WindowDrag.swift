import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Перетаскивание призрака окна по холсту мониторов — вся арифметика в одном чистом значении, чтобы проверять
// её без экрана. Вид только передаёт сдвиг мыши в точках холста и спрашивает, куда окно сядет.
//
// Правила посадки:
//  • сдвиг короче `tapThreshold` — это нажатие, а не перенос;
//  • экран-цель — тот, внутри которого оказался центр окна; центр вне экранов — ближайший экран, но не дальше
//    `maxOutside` (точек холста), иначе перенос отменяется и окно возвращается;
//  • окно не выходит за свой экран (прижим к видимой области) и, если больше экрана, ужимается до него;
//  • у краёв и центра экрана окно «примагничивается» на расстоянии до `snapThreshold` точек холста.
// ═══════════════════════════════════════════════════════════════════════════════

public struct WindowDrag: Equatable, Sendable {
    public struct Screen: Equatable, Sendable {
        public var slot: SlotID
        /// Общие точки.
        public var bounds: CGRect

        public init(slot: SlotID, bounds: CGRect) {
            self.slot = slot
            self.bounds = bounds
        }
    }

    /// Куда окно села бы сейчас.
    public struct Landing: Equatable, Sendable {
        public var slot: SlotID
        /// Общие точки.
        public var frame: CGRect
        /// Доли экрана слота.
        public var fraction: CGRect

        public init(slot: SlotID, frame: CGRect, fraction: CGRect) {
            self.slot = slot
            self.frame = frame
            self.fraction = fraction
        }

        public var placement: GhostPlacement { GhostPlacement(slot: slot, fraction: fraction) }
    }

    public enum Outcome: Equatable, Sendable {
        /// Сдвиг слишком мал: считаем нажатием.
        case tap
        /// Отпустили слишком далеко от экранов: окно возвращается.
        case cancelled
        /// Села туда же, где была.
        case unchanged
        case moved(Landing)
    }

    /// Короче этого сдвига (точек холста) — нажатие.
    public static let tapThreshold: CGFloat = 3
    /// Магнит к краям и центру экрана (точек холста).
    public static let snapThreshold: CGFloat = 6
    /// Как далеко от экрана можно отпустить окно (точек холста).
    public static let maxOutside: CGFloat = 28

    /// Положение призрака до переноса, общие точки.
    public let start: CGRect
    public let screens: [Screen]
    /// Точек холста на одну общую точку (`CanvasTransform.scale`).
    public let scale: CGFloat
    /// Сдвиг мыши от места нажатия, точки холста.
    public var translation: CGSize

    public init(start: CGRect, screens: [Screen], scale: CGFloat, translation: CGSize = .zero) {
        self.start = start
        self.screens = screens
        self.scale = max(scale, 0.0001)
        self.translation = translation
    }

    /// Сдвиг достаточно велик, чтобы считать перенос.
    public var isDrag: Bool {
        hypot(translation.width, translation.height) >= Self.tapThreshold
    }

    /// Где окно сядет, если отпустить сейчас; `nil` — слишком далеко от всех экранов.
    public var landing: Landing? {
        guard !screens.isEmpty else { return nil }
        let moved = start.offsetBy(dx: translation.width / scale, dy: translation.height / scale)
        let center = CGPoint(x: moved.midX, y: moved.midY)
        guard let target = target(for: center) else { return nil }
        let area = target.bounds
        let size = CGSize(width: min(moved.width, area.width), height: min(moved.height, area.height))
        let snap = Self.snapThreshold / scale

        var x = min(max(moved.minX, area.minX), area.maxX - size.width)
        var y = min(max(moved.minY, area.minY), area.maxY - size.height)
        x = Self.snapped(x, to: [area.minX, area.maxX - size.width, area.midX - size.width / 2], within: snap)
        y = Self.snapped(y, to: [area.minY, area.maxY - size.height, area.midY - size.height / 2], within: snap)

        let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
        let fraction = CGRect(
            x: (frame.minX - area.minX) / area.width,
            y: (frame.minY - area.minY) / area.height,
            width: frame.width / area.width,
            height: frame.height / area.height
        )
        return Landing(slot: target.slot, frame: frame, fraction: fraction)
    }

    /// Итог переноса при отпускании мыши.
    public func end() -> Outcome {
        guard isDrag else { return .tap }
        guard let landing else { return .cancelled }
        let same = abs(landing.frame.minX - start.minX) < 0.5 && abs(landing.frame.minY - start.minY) < 0.5
            && abs(landing.frame.width - start.width) < 0.5 && abs(landing.frame.height - start.height) < 0.5
        return same ? .unchanged : .moved(landing)
    }

    /// Экран под центром окна; вне экранов — ближайший, если он не дальше `maxOutside`.
    func target(for center: CGPoint) -> Screen? {
        if let inside = screens.first(where: { $0.bounds.contains(center) }) { return inside }
        let nearest = screens.min { Self.distance(from: center, to: $0.bounds) < Self.distance(from: center, to: $1.bounds) }
        guard let nearest, Self.distance(from: center, to: nearest.bounds) <= Self.maxOutside / scale else { return nil }
        return nearest
    }

    /// Расстояние от точки до прямоугольника (внутри — ноль).
    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// Ближайшее из значений, если оно в пределах порога; иначе значение как есть.
    static func snapped(_ value: CGFloat, to candidates: [CGFloat], within threshold: CGFloat) -> CGFloat {
        guard let best = candidates.min(by: { abs($0 - value) < abs($1 - value) }), abs(best - value) <= threshold else { return value }
        return best
    }
}
