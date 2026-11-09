import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

/// Записи окон для расстановок: одно приложение, разные места на средней панели.
private func records(_ count: Int, tag: String, x: CGFloat = 0) -> [WindowRecord] {
    (0..<count).map { index in
        Fixture.record(
            "com.example.app", title: "\(tag) \(index)", ordinal: index, slot: Fixture.middle,
            frame: Fixture.frame(on: Fixture.middle, x: x + CGFloat(index) * 100, y: 50, width: 600, height: 400))
    }
}

@Suite("Расстановки окон: профиль набора")
struct ArrangementProfileTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    @Test("«Запомнить» без расстановок создаёт первую — «Первый» (профиль), выбранную; дальше «Запомнить» обновляет ВЫБРАННУЮ")
    func pinCreatesThenUpdatesTheSelected() {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.pin(records(2, tag: "a"), at: t0)
        #expect(profile.arrangements.map(\.name) == ["Первый"])
        #expect(profile.activeArrangement?.records == profile.pinned && profile.pinnedAt == t0)
        let second = profile.addArrangement(named: "Вечер", records: records(1, tag: "b"), at: t0.addingTimeInterval(10))
        profile.pin(records(3, tag: "c"), at: t0.addingTimeInterval(20))
        #expect(profile.activeArrangementID == second)
        #expect(profile.arrangements.map(\.records.count) == [2, 3], "обновилась выбранная «Вечер», первая цела")
        #expect(profile.activeArrangement?.savedAt == t0.addingTimeInterval(20))
    }

    @Test("Удаление: выбранная — выбранной становится предыдущая, у первой — следующая; удалили последнюю — расстановок нет, возврат по «последнему хорошему»")
    func deletingSelectsTheNeighbour() throws {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.updateLastGood(records(1, tag: "lg"), at: t0)
        let aID = profile.addArrangement(named: "А", records: records(1, tag: "a"), at: t0)
        let a = try #require(aID)
        let bID = profile.addArrangement(named: "Б", records: records(1, tag: "b"), at: t0)
        let b = try #require(bID)
        let cID = profile.addArrangement(named: "В", records: records(1, tag: "c"), at: t0)
        let c = try #require(cID)
        profile.selectArrangement(b)
        let deleted1 = profile.deleteArrangement(b)
        #expect(deleted1)
        #expect(profile.activeArrangementID == a, "удалили выбранную — выбрана предыдущая")
        let deleted2 = profile.deleteArrangement(a)
        #expect(deleted2)
        #expect(profile.activeArrangementID == c, "у первой предыдущей нет — выбрана следующая")
        profile.selectArrangement(c)
        let deleted3 = profile.deleteArrangement("нет-такой")
        #expect(!deleted3)
        let deleted4 = profile.deleteArrangement(c)
        #expect(deleted4)
        #expect(profile.arrangements.isEmpty && profile.activeArrangementID == nil)
        #expect(profile.activeLayer == .lastGood && profile.activeRecords == profile.lastGood)
    }

    @Test("Перенос — только в набор без расстановок: выбранной становится просимая, незнакомая — первая; пустые отброшены; второй раз и в набор со своими — отказ, ничего не меняется")
    func adoptFillsOnlyAnEmptySet() throws {
        let first = WindowArrangement(id: "c1", name: "Первая", records: records(2, tag: "a"), savedAt: t0)
        let second = WindowArrangement(id: "c2", name: "Вторая", records: records(1, tag: "b"), savedAt: t0.addingTimeInterval(60))
        let hollow = WindowArrangement(id: "c0", name: "Пустая", records: [], savedAt: t0)

        var profile = WindowProfile(fingerprint: "set-new")
        let known = records(1, tag: "lg")
        profile.updateLastGood(known, at: t0)
        let adopted = profile.adopt([hollow, first, second], selecting: "c2")
        #expect(adopted)
        #expect(profile.arrangements.map(\.id) == ["c1", "c2"], "пустая отброшена, порядок прежний")
        #expect(profile.activeArrangementID == "c2" && profile.activeLayer == .pinned)
        #expect(profile.lastGood == known, "«последнее хорошее» не тронуто")
        let before = profile
        let again = profile.adopt([first], selecting: "c1")
        #expect(!again && profile == before, "второй раз ничего не дублирует и не заменяет")

        var unknown = WindowProfile(fingerprint: "set-x")
        let byFirst = unknown.adopt([first, second], selecting: "нет-такой")
        #expect(byFirst && unknown.activeArrangementID == "c1", "незнакомая выбранная — первая")
        var nothing = WindowProfile(fingerprint: "set-y")
        let none = nothing.adopt([hollow], selecting: nil)
        #expect(!none && nothing.arrangements.isEmpty && nothing.activeArrangementID == nil, "переносить нечего")
        var own = WindowProfile(fingerprint: "set-z")
        own.pin(records(1, tag: "own"), at: t0)
        let mine = own.arrangements
        let refused = own.adopt([first, second], selecting: "c2")
        #expect(!refused && own.arrangements == mine, "у набора свои — перенос их не заменяет")
    }

    @Test("Удаление НЕ выбранной выбор не меняет; переименование меняет только имя")
    func deletingAnotherKeepsTheSelection() throws {
        var profile = WindowProfile(fingerprint: "set-A")
        let aID = profile.addArrangement(named: "А", records: records(1, tag: "a"), at: t0)
        let a = try #require(aID)
        let bID = profile.addArrangement(named: "Б", records: records(1, tag: "b"), at: t0)
        let b = try #require(bID)
        let deleted5 = profile.deleteArrangement(a)
        #expect(deleted5)
        #expect(profile.activeArrangementID == b)
        let before = profile.activeArrangement
        let renamed = profile.renameArrangement(b, to: "Монтаж")
        #expect(renamed)
        #expect(profile.activeArrangement?.name == "Монтаж" && profile.activeArrangement?.records == before?.records)
    }

    @Test("Имя расстановки: пробелы по краям обрезаются; пустое и длиннее 40 знаков — отказ; без имени — «Расстановка N» по порядковому номеру новой, занятое — следующее свободное")
    func names() {
        #expect(WindowArrangement.check(name: "  Работа \n") == .valid("Работа"))
        #expect(WindowArrangement.check(name: "   ") == .empty)
        #expect(WindowArrangement.check(name: String(repeating: "ж", count: 40)) == .valid(String(repeating: "ж", count: 40)))
        #expect(WindowArrangement.check(name: String(repeating: "ж", count: 41)) == .tooLong)
        let existing = [
            WindowArrangement(name: "Первый", records: [], savedAt: nil), WindowArrangement(name: "третий", records: [], savedAt: nil),
        ]
        #expect(WindowArrangement.defaultName(among: existing) == "Четвёртый", "третий по счёту, «третий» занят (без учёта регистра) — следующий")
        #expect(WindowArrangement.defaultName(among: [WindowArrangement(name: "Работа", records: [], savedAt: nil)]) == "Второй")
        #expect(WindowArrangement.defaultName(among: []) == "Первый")
        let legacy = [WindowArrangement(name: "Первая", records: [], savedAt: nil), WindowArrangement(name: "Вторая", records: [], savedAt: nil)]
        #expect(WindowArrangement.defaultName(among: legacy) == "Третий", "прежние «Первая» и «Вторая» остаются, новый — «Третий»")
    }
}

@Suite("Расстановки окон: файл windows.json")
struct ArrangementFileTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    /// Профиль так, как его писала прежняя сборка: только «закреплённое».
    private struct OldProfile: Codable {
        var fingerprint: String
        var pinned: [WindowRecord]?
        var pinnedAt: Date?
        var lastGood: [WindowRecord]
    }

    private struct OldDocument: Codable {
        var schemaVersion: Int
        var profiles: [String: OldProfile]
    }

    @Test("Файл прежней сборки читается: её «закреплённое» — одна расстановка «Первая», выбранная, с тем же временем; номер один и тот же при каждом чтении")
    func oldFileMigrates() throws {
        let pinned = records(2, tag: "p")
        let old = OldDocument(schemaVersion: 1, profiles: ["set-A": OldProfile(fingerprint: "set-A", pinned: pinned, pinnedAt: t0, lastGood: [])])
        let data = try JSONStore<WindowsDocument>.makeEncoder().encode(old)
        let first = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data)
        let profile = try #require(first.profile(for: "set-A"))
        #expect(profile.arrangements.map(\.name) == ["Первая"])
        #expect(profile.activeArrangement?.records == pinned && profile.activeArrangement?.savedAt == t0)
        #expect(profile.pinned == pinned && profile.activeLayer == .pinned)
        let again = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data)
        #expect(again.profile(for: "set-A")?.activeArrangementID == profile.activeArrangementID, "выбор в окне не теряется между чтениями")
    }

    @Test("Прежние имена по умолчанию («Расстановка 2») читаются порядковыми («Вторая»); имена владельца и занятые — как были")
    func oldDefaultNamesBecomeOrdinals() throws {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.addArrangement(named: "Расстановка 1", records: records(1, tag: "a"), at: t0)
        profile.addArrangement(named: "Работа", records: records(1, tag: "b"), at: t0)
        let second = profile.addArrangement(named: "Расстановка 2", records: records(1, tag: "c"), at: t0)
        var clash = WindowProfile(fingerprint: "set-B")
        clash.addArrangement(named: "Вторая", records: records(1, tag: "d"), at: t0)
        clash.addArrangement(named: "Расстановка 2", records: records(1, tag: "e"), at: t0)
        let document = WindowsDocument(profiles: ["set-A": profile, "set-B": clash])
        let data = try JSONStore<WindowsDocument>.makeEncoder().encode(document)
        let read = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data)
        let renamed = try #require(read.profile(for: "set-A"))
        #expect(renamed.arrangements.map(\.name) == ["Первая", "Работа", "Вторая"])
        #expect(renamed.activeArrangementID == second, "выбор не теряется: номер у расстановки прежний")
        #expect(read.profile(for: "set-B")?.arrangements.map(\.name) == ["Вторая", "Расстановка 2"], "«Вторая» уже занята — второе имя не трогаем")
    }

    @Test("Круговая запись: расстановки, имена, время и выбранная переживают запись и чтение; схема прежняя (1)")
    func roundTrip() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        var profile = WindowProfile(fingerprint: "set-A")
        profile.updateLastGood(records(1, tag: "lg"), at: t0)
        profile.addArrangement(named: "Работа", records: records(2, tag: "w"), at: t0)
        let evening = profile.addArrangement(named: "Вечер", records: records(1, tag: "e", x: 900), at: t0.addingTimeInterval(60))
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        try store.save(document)
        let read = store.load().document
        #expect(read == document)
        #expect(read.schemaVersion == 2 && WindowsDocument.currentSchemaVersion == 2)
        #expect(read.profile(for: "set-A")?.activeArrangementID == evening)
    }

    @Test("Перенесённые расстановки переживают запись и чтение файла: имена, время, записи и выбранная — как были перенесены")
    func adoptSurvivesTheFile() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        var document = WindowsDocument()
        document.withProfile(for: "set-new") { profile in
            _ = profile.adopt([
                WindowArrangement(id: "c1", name: "Первая", records: records(2, tag: "a"), savedAt: t0),
                WindowArrangement(id: "c2", name: "Вторая", records: records(1, tag: "b", x: 900), savedAt: t0.addingTimeInterval(60)),
            ], selecting: "c2")
        }
        try store.save(document)
        let read = store.load().document
        #expect(read == document)
        let profile = try #require(read.profile(for: "set-new"))
        #expect(profile.arrangements.map(\.name) == ["Первая", "Вторая"] && profile.activeArrangementID == "c2")
        #expect(profile.arrangements[1].savedAt == t0.addingTimeInterval(60))
    }

    /// Правило прежней сборки (схема 1): файл более новой схемы — только чтение, она его не перезаписывает.
    private static func oldBuildMayWrite(_ data: Data) throws -> Bool {
        struct Probe: Decodable { var schemaVersion: Int }
        return try JSONStore<WindowsDocument>.makeDecoder().decode(Probe.self, from: data).schemaVersion <= 1
    }

    @Test("Новый файл — схемы 2: прежняя сборка считает его файлом от более новой версии и не перезаписывает (расстановки не стираются)")
    func oldBuildLeavesTheNewFileAlone() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        var profile = WindowProfile(fingerprint: "set-A")
        profile.addArrangement(named: "Работа", records: records(2, tag: "w"), at: t0)
        profile.addArrangement(named: "Вечер", records: records(1, tag: "e", x: 900), at: t0)
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        try store.save(document)
        let data = try Data(contentsOf: store.url)
        #expect(try !Self.oldBuildMayWrite(data), "прежняя сборка: только чтение")
    }

    @Test("Переход 1 → 2: файл схемы 1 читается (его «закреплённое» — «Первая»), а записывается уже схема 2 с расстановками")
    func schemaOneMigratesToTwo() throws {
        let dir = TempDir()
        let store = WindowsStore(url: dir.file("windows.json"))
        let pinned = records(2, tag: "p")
        let old = OldDocument(schemaVersion: 1, profiles: ["set-A": OldProfile(fingerprint: "set-A", pinned: pinned, pinnedAt: t0, lastGood: [])])
        try JSONStore<WindowsDocument>.makeEncoder().encode(old).write(to: store.url)
        #expect(try Self.oldBuildMayWrite(Data(contentsOf: store.url)), "пока новая сборка ничего не записала — файл прежней схемы")
        let loaded = store.load()
        guard case .loaded(let document) = loaded else {
            Issue.record("файл схемы 1 не прочитан: \(loaded)")
            return
        }
        #expect(loaded.isWritable)
        #expect(document.profile(for: "set-A")?.arrangements.map(\.name) == ["Первая"])
        try store.save(document)
        let data = try Data(contentsOf: store.url)
        let written = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(written["schemaVersion"] as? Int == 2)
        let profile = try #require((written["profiles"] as? [String: Any])?["set-A"] as? [String: Any])
        #expect((profile["arrangements"] as? [Any])?.count == 1 && profile["pinned"] == nil, "расстановки вместо прежнего «закреплённого»")
        #expect(store.load().document == document, "и читается обратно тем же")
    }

    @Test("Файл, поправленный руками: выбранной нет среди расстановок — выбрана первая; пустые расстановки отброшены")
    func handEditedFileIsNormalized() throws {
        let json = """
        {"schemaVersion":1,"profiles":{"set-A":{"fingerprint":"set-A","lastGood":[],
         "arrangements":[{"id":"x","name":"Пустая","records":[]},{"id":"y","name":"Работа","records":RECORDS}],
         "activeArrangement":"нет-такой"}}}
        """
        let recordsJSON = String(decoding: try JSONStore<WindowsDocument>.makeEncoder().encode(records(1, tag: "w")), as: UTF8.self)
        let data = Data(json.replacingOccurrences(of: "RECORDS", with: recordsJSON).utf8)
        let profile = try #require(try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data).profile(for: "set-A"))
        #expect(profile.arrangements.map(\.id) == ["y"])
        #expect(profile.activeArrangementID == "y")
    }
}
