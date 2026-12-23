import CoreGraphics

// ═══════════════════════════════════════════════════════════════════════════════
// Где на мини-окне стоит значок приложения. Окна на плитке лежат стопкой (развёрнутые сзади, мелкие спереди), и значок по центру
// рамки заднего окна почти всегда закрыт передними: на живом столе владельца из семи приложений был виден один значок. Поэтому
// значок встаёт в середину самого большого ВИДИМОГО прямоугольника окна (часть рамки, не закрытая окнами спереди), а если такого
// места не хватает даже на маленький значок — значка у окна нет (программу подсказывает цвет строки заголовка).
//
// Чистая функция: рамки в точках холста, порядок — сзади наперёд (как их рисуют). Сетка строится по краям самого окна и окон
// спереди, поэтому клеток немного (на столе в 20 окон — сотни), и перебор прямоугольников по сумме на префиксах быстрый.
// ═══════════════════════════════════════════════════════════════════════════════

enum IconPlacement {
    struct Spot: Equatable {
        var center: CGPoint
        /// Сторона значка: не больше заданной и помещается в видимый прямоугольник с полями.
        var size: CGFloat

        var rect: CGRect { CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size) }
    }

    /// Места значков для окон `rects` (сзади наперёд). `nil` — значок не помещается.
    /// - Parameters:
    ///   - maxSize: сторона значка, если места хватает (как у окна без соседей).
    ///   - minSize: меньше этого значок не рисуется.
    ///   - overlays: что лежит поверх всех окон (подпись экрана, номера столов) — значок под ними не прячется.
    static func spots(for rects: [CGRect], maxSize: (CGRect) -> CGFloat, minSize: CGFloat = 11, overlays: [CGRect] = []) -> [Spot?] {
        rects.indices.map { index in
            let rect = rects[index]
            let front = (rects[(index + 1)...] + overlays).filter { $0.intersects(rect) }
            let largest = largestVisibleRect(of: rect, behind: Array(front))
            guard let largest else { return nil }
            let fit = min(largest.width, largest.height) * 0.8
            let size = min(maxSize(rect), fit)
            guard size >= minSize else { return nil }
            return Spot(center: CGPoint(x: largest.midX, y: largest.midY), size: size)
        }
    }

    /// Самый «квадратный» видимый прямоугольник окна (наибольшая меньшая сторона, при равенстве — площадь); `nil` — окно закрыто
    /// целиком.
    static func largestVisibleRect(of rect: CGRect, behind occluders: [CGRect]) -> CGRect? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        let covering = occluders.map { $0.intersection(rect) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        if covering.isEmpty { return rect }
        if covering.contains(where: { $0.contains(rect) }) { return nil }
        let xs = Array(Set([rect.minX, rect.maxX] + covering.flatMap { [$0.minX, $0.maxX] })).sorted()
        let ys = Array(Set([rect.minY, rect.maxY] + covering.flatMap { [$0.minY, $0.maxY] })).sorted()
        let columns = xs.count - 1
        let rows = ys.count - 1
        guard columns > 0, rows > 0 else { return nil }
        // Закрыта ли клетка: её середина внутри окна спереди. Сумма на префиксах — сколько закрытых клеток в прямоугольнике.
        var blocked = [[Int]](repeating: [Int](repeating: 0, count: columns + 1), count: rows + 1)
        for row in 0..<rows {
            for column in 0..<columns {
                let middle = CGPoint(x: (xs[column] + xs[column + 1]) / 2, y: (ys[row] + ys[row + 1]) / 2)
                let closed = covering.contains { $0.contains(middle) } ? 1 : 0
                blocked[row + 1][column + 1] = closed + blocked[row][column + 1] + blocked[row + 1][column] - blocked[row][column]
            }
        }
        func closedCells(_ top: Int, _ left: Int, _ bottom: Int, _ right: Int) -> Int {
            blocked[bottom][right] - blocked[top][right] - blocked[bottom][left] + blocked[top][left]
        }
        var best: CGRect?
        var bestKey = (side: CGFloat(-1), area: CGFloat(-1))
        for top in 0..<rows {
            for bottom in (top + 1)...rows {
                for left in 0..<columns {
                    for right in (left + 1)...columns {
                        guard closedCells(top, left, bottom, right) == 0 else { break }
                        let candidate = CGRect(x: xs[left], y: ys[top], width: xs[right] - xs[left], height: ys[bottom] - ys[top])
                        let key = (side: min(candidate.width, candidate.height), area: candidate.width * candidate.height)
                        if key.side > bestKey.side || (key.side == bestKey.side && key.area > bestKey.area) {
                            best = candidate
                            bestKey = key
                        }
                    }
                }
            }
        }
        return best
    }
}
