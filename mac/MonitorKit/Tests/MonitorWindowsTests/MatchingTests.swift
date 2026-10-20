import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Венгерский алгоритм")
struct HungarianTests {
    @Test("Оптимальное назначение лучше жадного: 9+9 против 10+1")
    func optimalBeatsGreedy() {
        #expect(Hungarian.maximize([[10, 9], [9, 1]]) == [1, 0])
    }

    @Test("Прямоугольные матрицы: лишняя строка или лишний столбец остаются без пары")
    func rectangular() {
        // Две записи, три окна: берутся лучшие (5 + 4 = 9 лучше, чем 1 + 6 = 7).
        #expect(Hungarian.maximize([[1, 5, 2], [4, 6, 1]]) == [1, 0])
        // Три записи, два окна: одна остаётся без пары (та, что слабее всех).
        let result = Hungarian.maximize([[9, 1], [1, 8], [2, 2]])
        #expect(result[0] == 0 && result[1] == 1 && result[2] == nil)
    }

    @Test("Нулевой вес — это «пары нет», а не слабая пара")
    func zeroWeightMeansNoPair() {
        #expect(Hungarian.maximize([[0, 0], [0, 7]]) == [nil, 1])
        #expect(Hungarian.maximize([]) == [])
        #expect(Hungarian.maximize([[]]) == [nil])
    }

    @Test("Единичная матрица 6×6 с перестановкой находится точно")
    func permutationMatrix() {
        let permutation = [3, 0, 5, 1, 4, 2]
        var weights = [[Int64]](repeating: [Int64](repeating: 1, count: 6), count: 6)
        for (row, column) in permutation.enumerated() { weights[row][column] = 100 }
        #expect(Hungarian.maximize(weights) == permutation.map { Optional($0) })
    }
}

@Suite("Сходство заголовков и размеров")
struct SimilarityTests {
    @Test("Одинаковые заголовки без учёта регистра и пробелов — 1; пустой заголовок — 0")
    func titles() {
        #expect(TitleSimilarity.score("Чат  Иванов", "  чат иванов ") == 1)
        #expect(TitleSimilarity.score("", "Чат") == 0)
        #expect(TitleSimilarity.score("", "") == 0)
        #expect(TitleSimilarity.score("Чат", "Другое") == 0)
    }

    @Test("Частичное совпадение слов даёт долю не выше 0,9")
    func partialTitles() {
        let partial = TitleSimilarity.score("Inbox (3) - Mail", "Inbox (5) - Mail")
        #expect(partial > 0.2 && partial <= 0.9, "\(partial)")
        #expect(TitleSimilarity.score("Inbox - Mail", "Inbox - Mail") > partial)
    }

    @Test("Размер: одинаковые — 1, расхождение складывается по сторонам, дно — 0")
    func sizes() {
        #expect(WindowMatcher.sizeSimilarity(CGSize(width: 1280, height: 785), CGSize(width: 1280, height: 785)) == 1)
        let tenPercent = WindowMatcher.sizeSimilarity(CGSize(width: 1000, height: 1000), CGSize(width: 900, height: 900))
        #expect(abs(tenPercent - 0.8) < 1e-9)
        #expect(WindowMatcher.sizeSimilarity(CGSize(width: 100, height: 100), CGSize(width: 1000, height: 1000)) == 0)
    }
}

@Suite("Сопоставление записей с живыми окнами")
struct WindowMatcherTests {
    private let telegram = "ru.keepcoder.Telegram"
    private let matcher = WindowMatcher(areas: Fixture.areas())

    /// Сетка 2×2 на правой панели: окна по 1280×785.
    private func rightCell(_ column: CGFloat, _ row: CGFloat) -> CGRect {
        Fixture.frame(on: Fixture.right, x: column * 1280, y: row * 785, width: 1280, height: 785)
    }

    @Test("Два одинаковых окна Telegram (размер тот же, заголовки летучие) сопоставляются по порядку и не меняются местами")
    func twoIdenticalTelegramWindowsAreNotSwapped() {
        let first = Fixture.record(telegram, title: "Чат А", volatile: true, ordinal: 0, slot: Fixture.right, frame: rightCell(0, 0))
        let second = Fixture.record(telegram, title: "Чат Б", volatile: true, ordinal: 1, slot: Fixture.right, frame: rightCell(1, 0))
        // После схлопывания оба окна лежат на ноутбуке, одного размера; заголовки уже другие.
        let liveFirst = Fixture.live(1, telegram, title: "Новое сообщение", frame: CGRect(x: 100, y: 100, width: 1280, height: 785), ordinal: 0)
        let liveSecond = Fixture.live(2, telegram, title: "Другой чат", frame: CGRect(x: 130, y: 130, width: 1280, height: 785), ordinal: 1)

        for live in [[liveFirst, liveSecond], [liveSecond, liveFirst]] {
            let result = matcher.match(records: [first, second], live: live)
            #expect(result.pairs.count == 2)
            for pair in result.pairs {
                let record = [first, second][pair.record]
                let window = live[pair.live]
                #expect(record.ordinal == window.ordinal, "запись с порядком \(record.ordinal) попала на окно с порядком \(window.ordinal)")
            }
            #expect(result.unmatchedRecords.isEmpty && result.unmatchedLive.isEmpty)
        }
    }

    @Test("Точный нелетучий заголовок решает сопоставление независимо от порядка окон в списке")
    func exactTitleDecides() {
        let titles = ["Отчёт", "Письмо", "Заметки"]
        let records = titles.enumerated().map { index, title in
            Fixture.record("com.example.editor", title: title, ordinal: index, slot: Fixture.middle,
                           frame: Fixture.frame(on: Fixture.middle, x: CGFloat(index) * 300, y: 100, width: 700, height: 500))
        }
        // Окна в другом порядке и на другом экране: заголовок всё равно опознаёт.
        let live = [2, 0, 1].enumerated().map { position, titleIndex in
            Fixture.live(UInt64(10 + position), "com.example.editor", title: titles[titleIndex],
                         frame: CGRect(x: 50 + CGFloat(position) * 20, y: 50, width: 700, height: 500), ordinal: position)
        }
        let result = matcher.match(records: records, live: live)
        #expect(result.pairs.count == 3)
        for pair in result.pairs {
            #expect(records[pair.record].title == live[pair.live].title)
        }
    }

    @Test("Летучий заголовок не учитывается: решают порядок и размер, а не совпавшее слово")
    func volatileTitleIsIgnored() {
        let record = Fixture.record("com.example.chat", title: "Маша", volatile: true, ordinal: 1, slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 900, height: 700))
        let sameTitleWrongOrdinal = Fixture.live(1, "com.example.chat", title: "Маша", frame: CGRect(x: 0, y: 200, width: 400, height: 300), ordinal: 4)
        let rightOrdinal = Fixture.live(2, "com.example.chat", title: "Пётр", frame: CGRect(x: 10, y: 220, width: 880, height: 690), ordinal: 1)
        let result = matcher.match(records: [record], live: [sameTitleWrongOrdinal, rightOrdinal])
        #expect(result.pairs.map(\.live) == [1])
    }

    @Test("Порог 0,35: слабое сходство — не пара; на пороге пара есть")
    func cutoff() {
        let record = Fixture.record("com.example.app", title: "x", volatile: true, ordinal: 0, slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        // Размер тот же (0,25), порядок отличается на 1 (0,075), экран другой: 0,325 < 0,35.
        let belowCutoff = Fixture.live(1, "com.example.app", frame: CGRect(x: 0, y: 0, width: 800, height: 600), ordinal: 1)
        #expect(matcher.match(records: [record], live: [belowCutoff]).pairs.isEmpty)
        // Тот же порядок: 0,25 + 0,15 = 0,40.
        let aboveCutoff = Fixture.live(2, "com.example.app", frame: CGRect(x: 0, y: 0, width: 800, height: 600), ordinal: 0)
        let match = matcher.match(records: [record], live: [aboveCutoff])
        #expect(match.pairs.count == 1)
        #expect(abs(match.pairs[0].score - 0.40) < 1e-9)
        // Порядок отличается на 1, но окно стоит на экране записи: 0,25 + 0,075 + 0,15 = 0,475.
        let sameDisplay = Fixture.live(3, "com.example.app", frame: Fixture.frame(on: Fixture.left, x: 5, y: 5, width: 800, height: 600), ordinal: 1)
        #expect(abs(matcher.match(records: [record], live: [sameDisplay]).pairs[0].score - 0.475) < 1e-9)
    }

    @Test("Совпадение документа побеждает остальные признаки")
    func documentWins() {
        let record = Fixture.record("com.example.editor", title: "Отчёт", docURL: "file:///Users/o/report.txt", ordinal: 0, slot: Fixture.middle,
                                    frame: Fixture.frame(on: Fixture.middle, x: 0, y: 0, width: 800, height: 600))
        // Окно с тем же документом: заголовок другой, размер другой, порядок другой.
        let sameDocument = Fixture.live(1, "com.example.editor", title: "совсем другое", frame: CGRect(x: 0, y: 0, width: 300, height: 200),
                                        ordinal: 5, docURL: "file:///Users/o/report.txt")
        // Окно, похожее по всему, кроме документа.
        let lookalike = Fixture.live(2, "com.example.editor", title: "Отчёт", frame: Fixture.frame(on: Fixture.middle, x: 0, y: 0, width: 800, height: 600),
                                     ordinal: 0, docURL: "file:///Users/o/other.txt")
        let result = matcher.match(records: [record], live: [lookalike, sameDocument])
        #expect(result.pairs.count == 1)
        #expect(result.pairs[0].live == 1 && result.pairs[0].byDocument)
    }

    @Test("Окна чужих приложений не сопоставляются с записью, даже если похожи")
    func differentBundlesNeverMatch() {
        let record = Fixture.record("com.example.one", title: "Окно", ordinal: 0, slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let stranger = Fixture.live(1, "com.example.two", title: "Окно", frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let result = matcher.match(records: [record], live: [stranger])
        #expect(result.pairs.isEmpty)
        #expect(result.unmatchedRecords == [0] && result.unmatchedLive == [0])
    }

    @Test("При равных баллах выигрывает меньший путь, порядок окон в списке не важен")
    func tieBrokenByLeastTravel() {
        let record = Fixture.record("com.example.app", title: "x", volatile: true, ordinal: 0, slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 200, y: 200, width: 800, height: 600))
        // Оба окна на экране записи, одного размера и порядка: баллы равны.
        let near = Fixture.live(1, "com.example.app", frame: Fixture.frame(on: Fixture.left, x: 210, y: 205, width: 800, height: 600), ordinal: 0)
        let far = Fixture.live(2, "com.example.app", frame: Fixture.frame(on: Fixture.left, x: 1000, y: 500, width: 800, height: 600), ordinal: 0)
        for live in [[near, far], [far, near]] {
            let result = matcher.match(records: [record], live: live)
            #expect(result.pairs.count == 1)
            #expect(live[result.pairs[0].live].handle == near.handle)
        }
    }

    @Test("Запись без окна и окно без записи остаются несопоставленными и отдельно перечисляются")
    func unmatchedBothSides() {
        let known = Fixture.record("com.example.app", title: "Известное", ordinal: 0, slot: Fixture.left,
                                   frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let lost = Fixture.record("com.example.gone", title: "Потерянное", ordinal: 0, slot: Fixture.left,
                                  frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let window = Fixture.live(1, "com.example.app", title: "Известное", frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let extra = Fixture.live(2, "com.example.other", title: "Чужое", frame: CGRect(x: 0, y: 0, width: 500, height: 400))
        let result = matcher.match(records: [known, lost], live: [window, extra])
        #expect(result.pairs.map(\.record) == [0])
        #expect(result.unmatchedRecords == [1])
        #expect(result.unmatchedLive == [1])
    }

    @Test("Назначение глобально оптимально: жадный выбор лучшей пары оставил бы вторую запись без окна")
    func globallyOptimal() {
        // Записи A (1000×1000) и B (1300×1300), окна X (950×950) и Y (750×750); у всех заголовок летучий, порядок 0,
        // экран тот же: балл = 0,25·размер + 0,30.
        //   A–X 0,525 (лучшая пара)   A–Y 0,425
        //   B–X 0,415                 B–Y 0,3385 — ниже порога
        // Жадный взял бы A–X, и B осталась бы без окна (0,525). Оптимум: A–Y + B–X = 0,84.
        func record(_ side: CGFloat) -> WindowRecord {
            Fixture.record("com.example.app", title: "x", volatile: true, ordinal: 0, slot: Fixture.left,
                           frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: side, height: side))
        }
        func window(_ token: UInt64, _ side: CGFloat) -> LiveWindow {
            Fixture.live(token, "com.example.app", frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: side, height: side), ordinal: 0)
        }
        let result = matcher.match(records: [record(1000), record(1300)], live: [window(1, 950), window(2, 750)])
        let byRecord = Dictionary(uniqueKeysWithValues: result.pairs.map { ($0.record, $0.live) })
        #expect(byRecord[0] == 1, "A получает меньшее окно Y")
        #expect(byRecord[1] == 0, "B получает окно X")
        #expect(result.unmatchedRecords.isEmpty)
    }
}
