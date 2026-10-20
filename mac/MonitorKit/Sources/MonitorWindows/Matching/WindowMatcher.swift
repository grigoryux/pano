import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Сопоставление сохранённых записей с живыми окнами. Внутри одного приложения (bundle id):
//
//   балл = 0,45·заголовок (0, если заголовок записи «летучий») + 0,25·размер + 0,15·порядок + 0,15·экран
//
// Совпадение документа (`docURL`) побеждает всё. Назначение оптимальное (венгерский алгоритм), порог 0,35, при
// равенстве баллов — тем, у кого путь короче. Запись без пары становится отложенной; живое окно без пары не
// трогается. Чужие приложения друг с другом не сопоставляются никогда.
// ═══════════════════════════════════════════════════════════════════════════════

/// Сходство заголовков: 1 — одинаковые (без учёта регистра и лишних пробелов), иначе доля общих слов, не выше 0,9.
/// Пустой заголовок ничего не говорит о окне: 0.
enum TitleSimilarity {
    static func score(_ a: String, _ b: String) -> Double {
        let x = normalize(a)
        let y = normalize(b)
        if x.isEmpty || y.isEmpty { return 0 }
        if x == y { return 1 }
        let left = Set(tokens(x))
        let right = Set(tokens(y))
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let common = left.intersection(right).count
        let all = left.union(right).count
        return 0.9 * Double(common) / Double(all)
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func tokens(_ text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }
}

struct WindowMatcher: Sendable {
    static let titleWeight = 0.45
    static let sizeWeight = 0.25
    static let ordinalWeight = 0.15
    static let displayWeight = 0.15
    static let cutoff = 0.35

    struct Pair: Sendable, Equatable {
        /// Индекс в массиве записей, переданном в `match`.
        var record: Int
        /// Индекс в массиве живых окон.
        var live: Int
        var score: Double
        var byDocument: Bool
    }

    struct Result: Sendable, Equatable {
        var pairs: [Pair]
        var unmatchedRecords: [Int]
        var unmatchedLive: [Int]
    }

    /// Экраны, по которым определяется «на каком экране окно сейчас» и куда запись хочет попасть.
    let areas: [SlotID: DisplayArea]
    private let slotBounds: [SlotID: CGRect]

    init(areas: [SlotID: DisplayArea]) {
        self.areas = areas
        self.slotBounds = areas.mapValues(\.bounds)
    }

    /// Составляющие балла (каждая 0…1) — отдельно, чтобы тесты могли проверить их по одной.
    struct Components: Sendable, Equatable {
        var title: Double
        var size: Double
        var ordinal: Double
        var display: Double

        var total: Double {
            WindowMatcher.titleWeight * title + WindowMatcher.sizeWeight * size
                + WindowMatcher.ordinalWeight * ordinal + WindowMatcher.displayWeight * display
        }
    }

    func components(record: WindowRecord, live: LiveWindow) -> Components {
        Components(
            title: record.titleVolatile ? 0 : TitleSimilarity.score(record.title, live.title),
            size: Self.sizeSimilarity(record.placement.rel.size, live.frame.size),
            ordinal: 1.0 / (1.0 + Double(abs(record.ordinal - live.ordinal))),
            display: currentSlot(of: live) == record.placement.slot ? 1 : 0
        )
    }

    func currentSlot(of live: LiveWindow) -> SlotID? {
        SlotLookup.slot(containingCenterOf: live.frame, in: slotBounds)
    }

    /// 1 — размеры совпали, дальше падает с суммой относительных расхождений по ширине и высоте.
    static func sizeSimilarity(_ a: CGSize, _ b: CGSize) -> Double {
        func relative(_ x: CGFloat, _ y: CGFloat) -> Double {
            let bigger = max(abs(x), abs(y), 1)
            return Double(abs(x - y) / bigger)
        }
        return max(0, 1 - min(1, relative(a.width, b.width) + relative(a.height, b.height)))
    }

    /// Куда запись хочет попасть (общие координаты); `nil`, если её экрана сейчас нет.
    func target(of record: WindowRecord) -> CGRect? {
        areas[record.placement.slot].map { record.placement.target(onDisplay: $0.bounds) }
    }

    static func sameDocument(_ record: WindowRecord, _ live: LiveWindow) -> Bool {
        guard let document = record.docURL, !document.isEmpty else { return false }
        return document == live.docURL
    }

    func match(records: [WindowRecord], live: [LiveWindow]) -> Result {
        var pairs: [Pair] = []
        var matchedRecords = Set<Int>()
        var matchedLive = Set<Int>()

        var recordsByBundle: [String: [Int]] = [:]
        for (index, record) in records.enumerated() { recordsByBundle[record.bundleID, default: []].append(index) }
        var liveByBundle: [String: [Int]] = [:]
        for (index, window) in live.enumerated() { liveByBundle[window.bundleID, default: []].append(index) }

        for bundle in recordsByBundle.keys.sorted() {
            guard let recordIndexes = recordsByBundle[bundle], let liveIndexes = liveByBundle[bundle] else { continue }
            var weights = [[Int64]](repeating: [Int64](repeating: 0, count: liveIndexes.count), count: recordIndexes.count)
            var scores = [[Double]](repeating: [Double](repeating: 0, count: liveIndexes.count), count: recordIndexes.count)
            var documents = [[Bool]](repeating: [Bool](repeating: false, count: liveIndexes.count), count: recordIndexes.count)
            for (row, recordIndex) in recordIndexes.enumerated() {
                let record = records[recordIndex]
                let target = self.target(of: record)
                for (column, liveIndex) in liveIndexes.enumerated() {
                    let window = live[liveIndex]
                    let score = components(record: record, live: window).total
                    let byDocument = Self.sameDocument(record, window)
                    scores[row][column] = score
                    documents[row][column] = byDocument
                    guard byDocument || score >= Self.cutoff - 1e-9 else { continue }  // ниже порога пары нет
                    var primary = Int64((score * 10_000).rounded())
                    if byDocument { primary += Self.documentBonus }
                    let travel = target.map { Int64(min(1_000, window.frame.travel(to: $0) / 4)) } ?? 0
                    weights[row][column] = primary * Self.scale - travel
                }
            }
            let assignment = Hungarian.maximize(weights)
            for (row, column) in assignment.enumerated() {
                guard let column else { continue }
                let recordIndex = recordIndexes[row]
                let liveIndex = liveIndexes[column]
                pairs.append(Pair(record: recordIndex, live: liveIndex, score: scores[row][column], byDocument: documents[row][column]))
                matchedRecords.insert(recordIndex)
                matchedLive.insert(liveIndex)
            }
        }
        pairs.sort { ($0.record, $0.live) < ($1.record, $1.live) }
        return Result(
            pairs: pairs,
            unmatchedRecords: records.indices.filter { !matchedRecords.contains($0) },
            unmatchedLive: live.indices.filter { !matchedLive.contains($0) }
        )
    }

    /// Баллы округляются до 1/10 000, затем умножаются на `scale`, а путь (до 1000) вычитается: при равных баллах
    /// выигрывает меньший суммарный путь, при разных — всегда больший балл (путь в сумме не дотягивает до единицы балла).
    private static let scale: Int64 = 100_000
    /// Совпадение документа перевешивает любую перестановку остальных пар.
    private static let documentBonus: Int64 = 10_000_000
}
