/// Венгерский алгоритм (оптимальное назначение) за O(n³) на целых числах: ответ не зависит от плавающей точки.
/// Максимизирует сумму весов; прямоугольная матрица дополняется нулевыми пустышками до квадрата.
enum Hungarian {
    /// `weights[строка][столбец]` — вес пары (≥ 0). Возвращает для каждой строки номер столбца либо `nil`, если ей
    /// достался пустой столбец (пустышка) или нулевой вес — то есть пары нет.
    static func maximize(_ weights: [[Int64]]) -> [Int?] {
        let rows = weights.count
        let columns = weights.first?.count ?? 0
        guard rows > 0, columns > 0 else { return Array(repeating: nil, count: rows) }
        let size = max(rows, columns)

        func cost(_ row: Int, _ column: Int) -> Int64 {
            // Индексы 1-based; всё, что вне исходной матрицы, — пустышка с весом 0.
            guard row <= rows, column <= columns else { return 0 }
            return -weights[row - 1][column - 1]
        }

        var rowPotential = [Int64](repeating: 0, count: size + 1)
        var columnPotential = [Int64](repeating: 0, count: size + 1)
        var matchedRow = [Int](repeating: 0, count: size + 1)  // matchedRow[column] = строка, занявшая столбец
        var way = [Int](repeating: 0, count: size + 1)

        for row in 1...size {
            matchedRow[0] = row
            var column0 = 0
            var minimum = [Int64](repeating: Int64.max, count: size + 1)
            var used = [Bool](repeating: false, count: size + 1)
            repeat {
                used[column0] = true
                let row0 = matchedRow[column0]
                var delta = Int64.max
                var column1 = 0
                for column in 1...size where !used[column] {
                    let current = cost(row0, column) - rowPotential[row0] - columnPotential[column]
                    if current < minimum[column] {
                        minimum[column] = current
                        way[column] = column0
                    }
                    if minimum[column] < delta {
                        delta = minimum[column]
                        column1 = column
                    }
                }
                for column in 0...size {
                    if used[column] {
                        rowPotential[matchedRow[column]] += delta
                        columnPotential[column] -= delta
                    } else {
                        minimum[column] -= delta
                    }
                }
                column0 = column1
            } while matchedRow[column0] != 0
            repeat {
                let column1 = way[column0]
                matchedRow[column0] = matchedRow[column1]
                column0 = column1
            } while column0 != 0
        }

        var answer = [Int?](repeating: nil, count: rows)
        for column in 1...size {
            let row = matchedRow[column]
            guard row >= 1, row <= rows, column <= columns else { continue }
            if weights[row - 1][column - 1] > 0 { answer[row - 1] = column - 1 }
        }
        return answer
    }
}
