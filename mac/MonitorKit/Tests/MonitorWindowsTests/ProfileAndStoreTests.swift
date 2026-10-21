import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

private func sampleRecords(_ count: Int, tag: String = "") -> [WindowRecord] {
    (0..<count).map { index in
        Fixture.record(
            "com.example.app", title: "окно \(tag)\(index)", ordinal: index, slot: Fixture.middle,
            frame: Fixture.frame(on: Fixture.middle, x: CGFloat(index) * 100, y: 50, width: 600, height: 400)
        )
    }
}

@Suite("Профиль окон: закреплённое и последнее хорошее")
struct WindowProfileTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    @Test("Закреплённое важнее последнего хорошего; без закреплённого берётся последнее хорошее")
    func pinnedBeatsLastGood() {
        var profile = WindowProfile(fingerprint: "set-A")
        #expect(profile.activeLayer == nil && profile.activeRecords.isEmpty)
        let good = sampleRecords(2, tag: "g")
        profile.updateLastGood(good, at: t0)
        #expect(profile.activeLayer == .lastGood)
        #expect(profile.activeRecords == good)
        let pinned = sampleRecords(3, tag: "p")
        profile.pin(pinned, at: t0)
        #expect(profile.activeLayer == .pinned)
        #expect(profile.activeRecords == pinned)
        // Автообновление «последнего хорошего» закреплённое не трогает.
        profile.updateLastGood(sampleRecords(1, tag: "n"), at: t0.addingTimeInterval(10))
        #expect(profile.activeRecords == pinned)
        profile.unpin()
        #expect(profile.activeLayer == .lastGood)
    }

    @Test("Пустое закрепление игнорируется: закреплённое всегда непусто")
    func emptyPinIsIgnored() {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.updateLastGood(sampleRecords(1), at: t0)
        profile.pin([], at: t0)
        #expect(profile.pinned == nil)
        #expect(profile.activeLayer == .lastGood)
    }

    @Test("Частые правки копятся в одном поколении, прежнее не затирается; по истечении интервала поколение сдвигается")
    func generationRolls() {
        var profile = WindowProfile(fingerprint: "set-A")
        let first = sampleRecords(1, tag: "1")
        let second = sampleRecords(2, tag: "2")
        let third = sampleRecords(3, tag: "3")
        let fourth = sampleRecords(4, tag: "4")
        profile.updateLastGood(first, at: t0)
        #expect(profile.previousLastGood == nil)
        profile.updateLastGood(second, at: t0.addingTimeInterval(60))
        // Минута спустя — то же поколение: прежнего поколения ещё нет.
        #expect(profile.previousLastGood == nil)
        profile.updateLastGood(third, at: t0.addingTimeInterval(31 * 60))
        // 31 минута: поколение сменилось, в прежнее ушло содержимое ДО этой правки.
        #expect(profile.previousLastGood == second)
        #expect(profile.lastGood == third)
        profile.updateLastGood(fourth, at: t0.addingTimeInterval(32 * 60))
        #expect(profile.previousLastGood == second, "быстрая правка не затирает прежнее поколение")
        #expect(profile.lastGood == fourth)
    }

    @Test("Смена заголовков и порядка без смены мест поколение не сдвигает; смена места — сдвигает")
    func metadataChangesDoNotRollTheGeneration() {
        var profile = WindowProfile(fingerprint: "set-A")
        let records = sampleRecords(2)
        profile.updateLastGood(records, at: t0)
        var renamed = records
        renamed[0].title = "другой заголовок"
        renamed[1].ordinal = 7
        profile.updateLastGood(renamed, at: t0.addingTimeInterval(2 * 3_600))
        #expect(profile.previousLastGood == nil, "метаданные поколение не сдвигают")
        #expect(profile.lastGood == renamed)
        var moved = renamed
        moved[0].placement.rel.origin.x += 100
        profile.updateLastGood(moved, at: t0.addingTimeInterval(4 * 3_600))
        #expect(profile.previousLastGood == renamed, "сдвиг места — новое поколение")
    }

    @Test("Запись того же содержимого ничего не меняет")
    func sameContentIsNoOp() {
        var profile = WindowProfile(fingerprint: "set-A")
        let records = sampleRecords(2)
        profile.updateLastGood(records, at: t0)
        let before = profile
        profile.updateLastGood(records, at: t0.addingTimeInterval(3_600))
        #expect(profile == before)
    }

    @Test("Возврат на прежнее поколение меняет его местами с текущим")
    func revertSwapsGenerations() {
        var profile = WindowProfile(fingerprint: "set-A")
        let old = sampleRecords(1, tag: "o")
        let current = sampleRecords(2, tag: "c")
        let newest = sampleRecords(3, tag: "n")
        profile.updateLastGood(old, at: t0)
        profile.updateLastGood(current, at: t0.addingTimeInterval(3_600))
        profile.updateLastGood(newest, at: t0.addingTimeInterval(7_200))
        #expect(profile.previousLastGood == current)
        let reverted = profile.revertToPreviousGeneration(at: t0.addingTimeInterval(7_300))
        #expect(reverted)
        #expect(profile.lastGood == current)
        #expect(profile.previousLastGood == newest)
        var empty = WindowProfile(fingerprint: "x")
        let revertedEmpty = empty.revertToPreviousGeneration(at: t0)
        #expect(!revertedEmpty)
    }

    @Test("Профиль читается обратно со всеми слоями")
    func profileCodable() throws {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.updateLastGood(sampleRecords(2), at: t0)
        profile.updateLastGood(sampleRecords(3), at: t0.addingTimeInterval(3_600))
        profile.pin(sampleRecords(1, tag: "p"), at: t0)
        let encoder = JSONStore<WindowsDocument>.makeEncoder()
        let data = try encoder.encode(profile)
        let back = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowProfile.self, from: data)
        #expect(back == profile)
    }
}

@Suite("Хранилище окон: схема, битый файл, копия")
struct WindowsStoreTests {
    private func document() -> WindowsDocument {
        var document = WindowsDocument(minimumSizes: ["com.example.app": CGSize(width: 380, height: 400)])
        document.withProfile(for: "set-A") { profile in
            profile.updateLastGood(sampleRecords(3), at: Date(timeIntervalSince1970: 1_760_000_000))
            profile.pin(sampleRecords(2, tag: "p"), at: Date(timeIntervalSince1970: 1_760_000_100))
        }
        return document
    }

    @Test("Нет файла — «первый запуск», документ пустой нынешней схемы (2)")
    func fresh() {
        let dir = TempDir()
        let result = WindowsStore(url: dir.file("windows.json")).load()
        #expect(result == .fresh)
        #expect(result.document.schemaVersion == 2 && result.document.profiles.isEmpty)
        #expect(result.isWritable)
    }

    @Test("Запись и чтение возвращают тот же документ; файл приватный (0600)")
    func roundTrip() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        let original = document()
        try store.save(original)
        #expect(store.load() == .loaded(original))
        #expect(StoreFile.permissions(dir.file("windows.json")) == 0o600)
    }

    @Test("Битый файл без копии: «повреждён», файл отложен, работа с пустым, следующая запись ложится чисто")
    func corruptFile() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        try Data("{ не json".utf8).write(to: store.url)
        guard case .corrupt(let moved) = store.load() else {
            Issue.record("ожидалось .corrupt")
            return
        }
        #expect(moved != nil && !FileManager.default.fileExists(atPath: store.url.path))
        #expect(store.load().document.profiles.isEmpty)
        let fresh = document()
        try store.save(fresh)
        #expect(store.load().document == fresh)
    }

    @Test("Битый основной файл при целой копии — берётся копия")
    func recoversFromBackup() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        let first = document()
        var second = first
        second.withProfile(for: "set-B") { $0.updateLastGood(sampleRecords(1), at: Date(timeIntervalSince1970: 1_760_000_500)) }
        try store.save(first)
        try store.save(second)
        try Data("{ не json".utf8).write(to: store.url)
        #expect(store.load() == .recoveredFromBackup(first))
    }

    @Test("Файл более новой схемы: только чтение, файл остаётся нетронутым и не откладывается как битый")
    func newerSchemaIsLeftAlone() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        let foreign = #"{"schemaVersion":3,"profiles":{"x":{"новое":"поле, которого эта сборка не знает"}},"extra":[1,2,3]}"#
        try Data(foreign.utf8).write(to: store.url)
        let result = store.load()
        #expect(result == .newerSchema(found: 3))
        #expect(!result.isWritable)
        #expect(result.document.profiles.isEmpty)
        #expect(try String(contentsOf: store.url, encoding: .utf8) == foreign)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names == ["windows.json"], "файл не отложен: \(names)")
    }

    @Test("Лишние неизвестные поля той же схемы не ломают чтение")
    func unknownFieldsAreIgnored() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        try Data(#"{"schemaVersion":1,"profiles":{},"добавлено":true}"#.utf8).write(to: store.url)
        #expect(store.load() == .loaded(WindowsDocument()))
    }
}
