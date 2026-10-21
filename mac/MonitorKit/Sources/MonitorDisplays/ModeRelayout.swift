import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановка экранов, когда у одного меняется размер (владелец выбрал другое разрешение). Чистая функция над сохранённой
// раскладкой: экраны остаются, кто где стоял относительно кого, — на том же краю того же соседа и выровнены так же, — а итог
// остаётся допустимым для системы (`Arrangement.validate`: один экран в (0, 0), без перекрытий и зазоров). Иначе система сама
// «поправит» зазоры и наложения, и экраны разъедутся непредсказуемо.
//
// Как:
//  • главный экран остаётся в (0, 0) (меняется только его размер);
//  • остальные ставятся по одному от главного, по самым длинным общим краям: каждый — к своему соседу, на тот же край;
//  • вдоль края — как был выровнен: по началу, по концу, по середине (выровненный с обоих концов — по тому краю соседа, который не
//    сдвинулся); висящий за краем соседа — тем своим краем, что лежал у соседа (правая панель владельца висит над встроенным и касается
//    его нижней частью: при смене размера она касается тем же отрезком);
//  • экран, на который налез бы выросший сосед, отодвигается дальше от своего соседа (и все, кто стоит за ним, — вместе с ним).
// Замер 19.10: у владельца встроенный в (0, 0), средняя над ним, левая слева от средней, правая справа от встроенного на (2056, −1421).
// ═══════════════════════════════════════════════════════════════════════════════

public enum ModeRelayout {
    public enum Failure: Error, Sendable, Equatable {
        /// Такого места нет в раскладке.
        case unknownSlot
        /// Сохранённая раскладка сама недопустима (нет экрана в (0, 0), перекрытие, зазор): переставлять не от чего.
        case invalidLayout(String)
        /// Допустимой расстановки не вышло (на всякий случай итог проверяется той же проверкой, что и план применения).
        case noArrangement(String)
    }

    /// Куда встанут экраны раскладки, если экрану `slot` дать размер `size` (в точках).
    /// - Parameter rects: экраны раскладки по местам — допустимая расстановка (как её сохранила система).
    public static func arrange(_ rects: [SlotID: CGRect], resizing slot: SlotID, to size: CGSize) -> Result<[SlotID: CGRect], Failure> {
        guard rects[slot] != nil else { return .failure(.unknownSlot) }
        if let problem = validate(rects) { return .failure(.invalidLayout(problem)) }
        guard let root = rects.first(where: { $0.value.origin == .zero })?.key else { return .failure(.invalidLayout("нет экрана в (0, 0)")) }
        func finalSize(_ key: SlotID) -> CGSize { key == slot ? size : rects[key]!.size }

        // Порядок и соседи: от главного по самым длинным общим краям (при равных — по имени места, чтобы итог не зависел от порядка словаря).
        var order: [SlotID] = [root]
        var parentOf: [SlotID: (parent: SlotID, side: Side)] = [:]
        var remaining = Set(rects.keys).subtracting([root])
        while !remaining.isEmpty {
            var best: (child: SlotID, parent: SlotID, side: Side, length: CGFloat)?
            for child in remaining.sorted() {
                for parent in order {
                    guard let (side, length) = relation(child: rects[child]!, parent: rects[parent]!) else { continue }
                    if best == nil || length > best!.length { best = (child, parent, side, length) }
                }
            }
            guard let best else { return .failure(.invalidLayout("экраны не связаны общими краями")) }
            order.append(best.child)
            parentOf[best.child] = (best.parent, best.side)
            remaining.remove(best.child)
        }

        var placed: [SlotID: CGRect] = [root: CGRect(origin: .zero, size: finalSize(root))]
        for child in order.dropFirst() {
            guard let (parent, side) = parentOf[child], let newParent = placed[parent] else { continue }
            let attached = attach(old: rects[child]!, oldParent: rects[parent]!, newParent: newParent, side: side, size: finalSize(child))
            placed[child] = push(attached, away: side, from: Array(placed.values))
        }
        if let problem = validate(placed) { return .failure(.noArrangement(problem)) }
        return .success(placed)
    }

    // MARK: - Соседство

    /// С какой стороны соседа стоит экран (ось Y вниз: «над» — меньший Y).
    enum Side: Sendable, Equatable {
        case left, right, above, below
    }

    /// Допуск совпадения краёв, точек (положения у системы целые, допуск — от шума округления).
    static let tolerance: CGFloat = 0.5

    /// Экран касается соседа краем: с какой стороны и длина общего отрезка. nil — не касается (или только углом).
    static func relation(child c: CGRect, parent p: CGRect) -> (Side, CGFloat)? {
        let alongY = min(c.maxY, p.maxY) - max(c.minY, p.minY)
        let alongX = min(c.maxX, p.maxX) - max(c.minX, p.minX)
        if abs(c.minX - p.maxX) <= tolerance, alongY > 0 { return (.right, alongY) }
        if abs(c.maxX - p.minX) <= tolerance, alongY > 0 { return (.left, alongY) }
        if abs(c.maxY - p.minY) <= tolerance, alongX > 0 { return (.above, alongX) }
        if abs(c.minY - p.maxY) <= tolerance, alongX > 0 { return (.below, alongX) }
        return nil
    }

    /// Экран нового размера у того же края соседа, выровненный так же, как стоял.
    static func attach(old: CGRect, oldParent: CGRect, newParent: CGRect, side: Side, size: CGSize) -> CGRect {
        switch side {
        case .right, .left:
            let y = along(child: (old.minY, old.maxY), parent: (oldParent.minY, oldParent.maxY), newParent: (newParent.minY, newParent.maxY), length: size.height)
            let x = side == .right ? newParent.maxX : newParent.minX - size.width
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        case .above, .below:
            let x = along(child: (old.minX, old.maxX), parent: (oldParent.minX, oldParent.maxX), newParent: (newParent.minX, newParent.maxX), length: size.width)
            let y = side == .below ? newParent.maxY : newParent.minY - size.height
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        }
    }

    /// Начало экрана вдоль общего края. Если ни экран, ни сосед не менялись, получается прежнее начало (точно).
    static func along(
        child c: (CGFloat, CGFloat), parent p: (CGFloat, CGFloat), newParent n: (CGFloat, CGFloat), length: CGFloat
    ) -> CGFloat {
        let (c1, c2) = c
        let (p1, p2) = p
        let (n1, n2) = n
        let childMid = (c1 + c2) / 2
        let parentMid = (p1 + p2) / 2
        let startAligned = abs(c1 - p1) <= tolerance
        let endAligned = abs(c2 - p2) <= tolerance
        let start: CGFloat
        if startAligned && endAligned {
            // Выровнен с обоих концов (у панелей TriFold высоты равны): держится того края соседа, который не сдвинулся. Иначе при
            // уменьшении средней (её низ стоит на ноутбуке, верх опускается) левая уехала бы за её верхом вниз и легла бы на ноутбук.
            if abs(n1 - p1) <= tolerance {
                start = n1 + (c1 - p1)
            } else if abs(n2 - p2) <= tolerance {
                start = n2 + (c2 - p2) - length
            } else {
                start = n1 + (c1 - p1)  // сдвинулись оба края — по началу
            }
        } else if startAligned {
            start = n1 + (c1 - p1)  // выровнены по началу
        } else if endAligned {
            start = n2 + (c2 - p2) - length  // по концу
        } else if abs(childMid - parentMid) <= tolerance {
            start = (n1 + n2) / 2 + (childMid - parentMid) - length / 2  // по середине
        } else {
            let startInside = c1 > p1 && c1 < p2
            let endInside = c2 > p1 && c2 < p2
            switch (startInside, endInside) {
            case (true, true):
                // Целиком в пределах соседа: держится ближнего края соседа.
                start = (c1 - p1) <= (p2 - c2) ? n1 + (c1 - p1) : n2 - (p2 - c2) - length
            case (false, true):
                // Висит над началом соседа, конец — у соседа: тот же отрезок от начала соседа до своего конца.
                start = n1 + (c2 - p1) - length
            case (true, false):
                // Висит за концом соседа, начало — у соседа.
                start = n2 - (p2 - c1)
            case (false, false):
                // Шире соседа с обеих сторон: по середине со сдвигом, как был.
                start = (n1 + n2) / 2 + (childMid - parentMid) - length / 2
            }
        }
        // Касаться соседа надо не меньшим отрезком, чем раньше (насколько позволяют новые размеры), и хотя бы на точку.
        let oldOverlap = min(c2, p2) - max(c1, p1)
        let need = max(1, min(oldOverlap, length, n2 - n1))
        var result = start.rounded()
        if min(result + length, n2) - max(result, n1) < need {
            result = result + length / 2 < (n1 + n2) / 2 ? n1 + need - length : n2 - need
        }
        return result
    }

    /// Налезает на уже поставленные — отодвинуть дальше от соседа по той же оси, пока не перестанет. Итог касается того, от кого отодвинут.
    static func push(_ rect: CGRect, away side: Side, from others: [CGRect]) -> CGRect {
        var result = rect
        for _ in 0...others.count {
            let hits = others.filter { overlaps(result, $0) }
            guard !hits.isEmpty else { return result }
            switch side {
            case .right: result.origin.x = hits.map(\.maxX).max()!
            case .left: result.origin.x = hits.map(\.minX).min()! - result.width
            case .above: result.origin.y = hits.map(\.minY).min()! - result.height
            case .below: result.origin.y = hits.map(\.maxY).max()!
            }
        }
        return result
    }

    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        return !overlap.isNull && overlap.width > tolerance && overlap.height > tolerance
    }

    /// Та же проверка, что у плана применения (`Arrangement.validate`), для раскладки по местам.
    static func validate(_ rects: [SlotID: CGRect]) -> String? {
        let keys = rects.keys.sorted()
        var numbered: [UInt32: CGRect] = [:]
        for (index, key) in keys.enumerated() { numbered[UInt32(index)] = rects[key] }
        guard let problem = Arrangement.validate(numbered) else { return nil }
        // Номера в тексте проверки — порядковые; для человека — имена мест (с больших номеров: «#1» не должно задеть «#10»).
        return keys.enumerated().reversed().reduce(problem) { text, pair in
            text.replacingOccurrences(of: "#\(pair.offset)", with: "«\(pair.element)»")
        }
    }
}
