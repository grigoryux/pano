import Foundation
import Testing
@testable import MonitorCore

/// Временная папка на один тест; убирается сама.
final class TempDir: @unchecked Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "monitor-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appending(path: name)
    }
}

@Suite("Файлы данных: атомарная запись и битые файлы")
struct StoreFileTests {
    @Test("Запись создаёт файл с правами 0600 в папке 0700")
    func writeCreatesPrivateFile() throws {
        let dir = TempDir()
        let target = dir.file("a/b/data.json")
        try StoreFile.write(Data("привет".utf8), to: target)
        #expect(try Data(contentsOf: target) == Data("привет".utf8))
        #expect(StoreFile.permissions(target) == 0o600)
        #expect(StoreFile.permissions(target.deletingLastPathComponent()) == 0o700)
    }

    @Test("Вторая запись заменяет файл целиком и не оставляет временных файлов")
    func writeReplacesWholeFile() throws {
        let dir = TempDir()
        let target = dir.file("data.json")
        try StoreFile.write(Data("первый".utf8), to: target)
        try StoreFile.write(Data("второй".utf8), to: target)
        #expect(try String(contentsOf: target, encoding: .utf8) == "второй")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names == ["data.json"], "временные файлы убраны: \(names)")
    }

    @Test("Дописывание добавляет строки в конец")
    func appendAddsLines() throws {
        let dir = TempDir()
        let target = dir.file("log.jsonl")
        try StoreFile.append(Data("a\n".utf8), to: target)
        try StoreFile.append(Data("b\n".utf8), to: target)
        #expect(try String(contentsOf: target, encoding: .utf8) == "a\nb\n")
        #expect(StoreFile.size(target) == 4)
    }

    @Test("Битый файл откладывается в сторону, хранятся три последние копии")
    func quarantineKeepsThree() throws {
        let dir = TempDir()
        let target = dir.file("data.json")
        for second in 0..<5 {
            try Data("мусор \(second)".utf8).write(to: target)
            let moved = StoreFile.quarantine(target, now: Date(timeIntervalSince1970: 1_700_000_000 + Double(second)))
            #expect(moved != nil)
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }
        let copies = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix("data.json.bad-") }
        #expect(copies.count == StoreFile.quarantineKeep)
    }
}

private struct Doc: Codable, Sendable, Equatable {
    var schemaVersion = 1
    var items: [String]
}

@Suite("JSON-хранилище: копия .bak и восстановление")
struct JSONStoreTests {
    @Test("Нет файла — «нет данных»")
    func missing() {
        let dir = TempDir()
        let result = JSONStore<Doc>(url: dir.file("x.json")).load()
        guard case .missing = result else {
            Issue.record("ожидалось .missing, получено \(result)")
            return
        }
    }

    @Test("Запись и чтение возвращают то же значение")
    func roundTrip() throws {
        let dir = TempDir()
        let store = JSONStore<Doc>(url: dir.file("x.json"))
        let doc = Doc(items: ["левая", "средняя", "правая"])
        try store.save(doc)
        #expect(store.load().value == doc)
    }

    @Test("Вторая запись оставляет прежнее содержимое копией .bak")
    func keepsBackup() throws {
        let dir = TempDir()
        let store = JSONStore<Doc>(url: dir.file("x.json"))
        try store.save(Doc(items: ["раз"]))
        try store.save(Doc(items: ["два"]))
        let backup = try JSONStore<Doc>.makeDecoder().decode(Doc.self, from: Data(contentsOf: store.backupURL))
        #expect(backup.items == ["раз"])
    }

    @Test("Битый основной файл → берём копию, битый откладываем")
    func recoversFromBackup() throws {
        let dir = TempDir()
        let store = JSONStore<Doc>(url: dir.file("x.json"))
        try store.save(Doc(items: ["раз"]))
        try store.save(Doc(items: ["два"]))
        try Data("{ не json".utf8).write(to: store.url)
        guard case .recoveredFromBackup(let doc) = store.load() else {
            Issue.record("ожидалось восстановление из копии")
            return
        }
        #expect(doc.items == ["раз"])
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names.contains { $0.hasPrefix("x.json.bad-") }, "битый файл отложен: \(names)")
    }

    @Test("Битый файл без копии → «повреждён», а не падение; следующая запись ложится чисто")
    func corruptWithoutBackup() throws {
        let dir = TempDir()
        let store = JSONStore<Doc>(url: dir.file("x.json"))
        try Data("{ не json".utf8).write(to: store.url)
        guard case .corrupt(let moved) = store.load() else {
            Issue.record("ожидалось .corrupt")
            return
        }
        #expect(moved != nil)
        try store.save(Doc(items: ["новое"]))
        #expect(store.load().value?.items == ["новое"])
    }
}
