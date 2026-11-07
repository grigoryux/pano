import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Где на холсте рисовать мониторы, которых сейчас нет на рабочем столе (не подключены или выключены). Их место берётся из
// сохранённой раскладки, а её координаты — в системе того набора: когда сменился главный экран (закрыли крышку) или macOS
// переставила мониторы, сохранённое место ложится прямо на настоящие плитки. Так пунктир прежних мониторов лежал поверх
// подключённых, и подписи налезали одна на другую (владелец 07.11.2026).
//
// Поэтому:
//  1. вся сохранённая раскладка сдвигается так, как сдвинулись общие с ней подключённые мониторы — самым частым сдвигом (один
//     переставленный монитор не тянет за собой остальных). Общих нет — сдвига нет;
//  2. место, которое всё равно легло на плитку, выталкивается из-под неё наименьшим шагом — вправо, влево, вверх или вниз
//     (не больше 8 шагов: вытолкнутое может лечь на соседнюю плитку). Препятствия — настоящие плитки и уже расставленные места;
//  3. не вышло — место встаёт вплотную снаружи общей рамки всех препятствий, с той стороны, куда ближе: наложения нет никогда.
// Касание краями — не наложение.
//
// Чистая функция: общие точки (ось Y вниз, экраны выше главного — с отрицательным Y), никакой системы. Порядок входных списков
// на итог не влияет.
// ═══════════════════════════════════════════════════════════════════════════════

public enum AbsentMonitorLayout {
    /// Наложение — пересечение шире И выше этого: касание краями и дробные хвосты не в счёт.
    public static let tolerance: CGFloat = 0.5
    /// Сколько раз выталкивать место из-под плиток, прежде чем поставить его снаружи общей рамки.
    public static let maximumPushes = 8

    /// Места отсутствующих мониторов на холсте.
    /// - Parameters:
    ///   - absent: место монитора и где оно стоит в сохранённой раскладке.
    ///   - live: плитки подключённых мониторов (на рабочем столе), как их держит система.
    ///   - anchors: общие мониторы — где стоят в той же сохранённой раскладке и где сейчас.
    /// - Returns: место каждого отсутствующего монитора; размеры — как сохранены.
    public static func place(
        _ absent: [(id: SlotID, saved: CGRect)], live: [CGRect], anchors: [(saved: CGRect, live: CGRect)]
    ) -> [SlotID: CGRect] {
        let shift = offset(anchors)
        var obstacles = live
        var placed: [SlotID: CGRect] = [:]
        // Слева направо, сверху вниз: кто стоит раньше, тот и остаётся на своём месте, если двоим тесно.
        let ordered = absent.sorted { ($0.saved.minX, $0.saved.minY, $0.id) < ($1.saved.minX, $1.saved.minY, $1.id) }
        for item in ordered {
            let rect = settle(item.saved.offsetBy(dx: shift.dx, dy: shift.dy), among: obstacles)
            placed[item.id] = rect
            obstacles.append(rect)
        }
        return placed
    }

    /// Пересечение шире и выше `tolerance`.
    public static func overlaps(_ first: CGRect, _ second: CGRect) -> Bool {
        let common = first.intersection(second)
        return !common.isNull && common.width > tolerance && common.height > tolerance
    }

    // MARK: Сдвиг

    /// Самый частый сдвиг общих мониторов (округлённый до точки). Поровну — у группы с самым большим монитором, затем меньший
    /// (dx, dy). Общих нет — ноль.
    static func offset(_ anchors: [(saved: CGRect, live: CGRect)]) -> CGVector {
        struct Shift: Hashable {
            var dx: CGFloat
            var dy: CGFloat
        }
        var groups: [Shift: (count: Int, largest: CGFloat)] = [:]
        for anchor in anchors {
            // `+ 0` превращает −0 в 0: сдвиг «−0,3» и «0,2» — одна группа.
            let shift = Shift(
                dx: (anchor.live.minX - anchor.saved.minX).rounded() + 0,
                dy: (anchor.live.minY - anchor.saved.minY).rounded() + 0)
            let area = anchor.live.width * anchor.live.height
            let group = groups[shift] ?? (count: 0, largest: 0)
            groups[shift] = (group.count + 1, max(group.largest, area))
        }
        let best = groups.max { left, right in
            if left.value.count != right.value.count { return left.value.count < right.value.count }
            if left.value.largest != right.value.largest { return left.value.largest < right.value.largest }
            // Меньший (dx, dy) — «больше» в смысле выбора.
            return (left.key.dx, left.key.dy) > (right.key.dx, right.key.dy)
        }
        guard let best else { return .zero }
        return CGVector(dx: best.key.dx, dy: best.key.dy)
    }

    // MARK: Выталкивание

    private enum Direction: CaseIterable {
        case right, left, up, down

        var unit: CGVector {
            switch self {
            case .right: CGVector(dx: 1, dy: 0)
            case .left: CGVector(dx: -1, dy: 0)
            case .up: CGVector(dx: 0, dy: -1)
            case .down: CGVector(dx: 0, dy: 1)
            }
        }
    }

    /// Место без наложений: выталкивание до `maximumPushes` раз, иначе — снаружи общей рамки препятствий.
    static func settle(_ start: CGRect, among obstacles: [CGRect]) -> CGRect {
        var rect = start
        for _ in 0..<maximumPushes {
            guard let obstacle = worstObstacle(for: rect, among: obstacles) else { return rect }
            rect = moved(rect, outOf: obstacle)
        }
        if worstObstacle(for: rect, among: obstacles) == nil { return rect }
        return moved(start, outOf: obstacles.reduce(CGRect.null) { $0.union($1) })
    }

    /// Препятствие с самым большим наложением; поровну — то, что левее и выше (итог не зависит от порядка списка).
    private static func worstObstacle(for rect: CGRect, among obstacles: [CGRect]) -> CGRect? {
        obstacles
            .filter { overlaps(rect, $0) }
            .max { left, right in
                let a = area(rect.intersection(left))
                let b = area(rect.intersection(right))
                if a != b { return a < b }
                return (left.minX, left.minY, left.width, left.height) > (right.minX, right.minY, right.width, right.height)
            }
    }

    /// Ближайший из четырёх шагов, после которого `rect` только касается `obstacle`. Поровну — от центра препятствия (куда место и так
    /// ближе), затем вправо, влево, вверх, вниз.
    private static func moved(_ rect: CGRect, outOf obstacle: CGRect) -> CGRect {
        func distance(_ direction: Direction) -> CGFloat {
            switch direction {
            case .right: obstacle.maxX - rect.minX
            case .left: rect.maxX - obstacle.minX
            case .up: rect.maxY - obstacle.minY
            case .down: obstacle.maxY - rect.minY
            }
        }
        let away = CGVector(dx: rect.midX - obstacle.midX, dy: rect.midY - obstacle.midY)
        func isAway(_ direction: Direction) -> Bool { direction.unit.dx * away.dx + direction.unit.dy * away.dy > 0 }
        var best = Direction.right
        for direction in Direction.allCases.dropFirst() {
            let (candidate, current) = (distance(direction), distance(best))
            if candidate < current || (candidate == current && isAway(direction) && !isAway(best)) { best = direction }
        }
        let step = distance(best)
        return rect.offsetBy(dx: best.unit.dx * step, dy: best.unit.dy * step)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}
