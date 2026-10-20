import Foundation
import Testing
@testable import MonitorFeatures

// Договор слоёв с журналом: всё, что слои пишут, окно читает по-русски. Раньше таблица фраз сверялась только с заготовкой самого окна,
// и вымышленный вид «screens.wake» зеленил тесты, пока настоящий «power.screens.wake» читался сырой строкой. Теперь виды событий
// берутся из исходников слоёв.

@Suite("Журнал: каждый вид события из слоёв имеет фразу")
struct JournalContractTests {
    /// `.../mac/MonitorKit` (файл лежит в `Tests/MonitorFeaturesTests/`).
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Где слои пишут в журнал (без тестов и самого окна): слой экранов, слой окон, живые службы, переводчики, оболочка.
    private static let emitterFolders = [
        "Sources/MonitorDisplays", "Sources/MonitorWindows", "Sources/MonitorMac", "Sources/MonitorBridge", "Sources/MonitorCore", "../App",
    ]

    private static func swiftFiles(in relative: String) -> [URL] {
        let folder = packageRoot.appending(path: relative, directoryHint: .isDirectory).standardizedFileURL
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// Виды событий, написанные в исходниках литералами (`LogEvent("вид"`, `log("вид"`), и `power.` + значения событий питания.
    static func emittedKinds() -> Set<String> {
        var kinds = Set<String>()
        for folder in emitterFolders {
            for file in swiftFiles(in: folder) {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                kinds.formUnion(matches(#"(?:LogEvent|\blog)\(\s*"([a-z_]+(?:\.[a-z_]+)+)""#, in: text))
                if file.lastPathComponent == "DisplayRecorder.swift" {
                    // `LogEvent("power.\(event.rawValue)")`: значения перечисления событий питания (`case sleep = "sleep"`).
                    kinds.formUnion(matches(#"case\s+\w+\s*=\s*"([a-z]+(?:\.[a-z]+)*)""#, in: text).map { "power.\($0)" })
                }
            }
        }
        // Самопроверки пишут в свой временный журнал, окну они не попадают.
        return kinds.filter { !$0.hasPrefix("selfcheck.") }
    }

    @Test("Исходники слоёв читаются (страховка от тихого «ничего не нашли»): видов событий не меньше тридцати")
    func scanFindsKinds() {
        let kinds = Self.emittedKinds()
        #expect(kinds.count >= 30, "найдено \(kinds.count): \(kinds.sorted())")
        for known in ["display.reconfig", "power.screens.wake", "apply.start", "write_check.done", "window.restore", "layout.saved"] {
            #expect(kinds.contains(known), "не нашли \(known) среди \(kinds.sorted())")
        }
    }

    @Test("У каждого вида события, который пишет любой слой, есть своя фраза: журнал не показывает сырые «power.screens.wake»")
    func everyEmittedKindHasPhrase() {
        let missing = Self.emittedKinds().filter { !JournalPresenter.hasPhrase($0) }.sorted()
        #expect(missing.isEmpty, "нет фразы для видов: \(missing) — добавь их в таблицу JournalPresenter")
    }
}
