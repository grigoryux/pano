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

    @Test("«Запомнить» без расстановок создаёт первую — «Расстановка 1», выбранную; дальше «Запомнить» обновляет ВЫБРАННУЮ")
    func pinCreatesThenUpdatesTheSelected() {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.pin(records(2, tag: "a"), at: t0)
        #expect(profile.arrangements.map(\.name) == ["Расстановка 1"])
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

    @Test("Имя расстановки: пробелы по краям обрезаются; пустое и длиннее 40 знаков — отказ; без имени — «Расстановка N» с первым свободным N")
    func names() {
        #expect(WindowArrangement.check(name: "  Работа \n") == .valid("Работа"))
        #expect(WindowArrangement.check(name: "   ") == .empty)
        #expect(WindowArrangement.check(name: String(repeating: "ж", count: 40)) == .valid(String(repeating: "ж", count: 40)))
        #expect(WindowArrangement.check(name: String(repeating: "ж", count: 41)) == .tooLong)
        let existing = [
            WindowArrangement(name: "Расстановка 1", records: [], savedAt: nil), WindowArrangement(name: "Расстановка 3", records: [], savedAt: nil),
        ]
        #expect(WindowArrangement.defaultName(among: existing) == "Расстановка 2")
        #expect(WindowArrangement.defaultName(among: []) == "Расстановка 1")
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

    @Test("Файл прежней сборки читается: её «закреплённое» — одна расстановка «Расстановка 1», выбранная, с тем же временем; номер один и тот же при каждом чтении")
    func oldFileMigrates() throws {
        let pinned = records(2, tag: "p")
        let old = OldDocument(schemaVersion: 1, profiles: ["set-A": OldProfile(fingerprint: "set-A", pinned: pinned, pinnedAt: t0, lastGood: [])])
        let data = try JSONStore<WindowsDocument>.makeEncoder().encode(old)
        let first = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data)
        let profile = try #require(first.profile(for: "set-A"))
        #expect(profile.arrangements.map(\.name) == ["Расстановка 1"])
        #expect(profile.activeArrangement?.records == pinned && profile.activeArrangement?.savedAt == t0)
        #expect(profile.pinned == pinned && profile.activeLayer == .pinned)
        let again = try JSONStore<WindowsDocument>.makeDecoder().decode(WindowsDocument.self, from: data)
        #expect(again.profile(for: "set-A")?.activeArrangementID == profile.activeArrangementID, "выбор в окне не теряется между чтениями")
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
        #expect(read.schemaVersion == 1 && WindowsDocument.currentSchemaVersion == 1, "прежние сборки файл не отвергнут как «более новый»")
        #expect(read.profile(for: "set-A")?.activeArrangementID == evening)
    }

    @Test("Прежняя сборка читает новый файл без потери выбранного: её «закреплённое» — выбранная расстановка")
    func oldBuildReadsTheSelectedArrangement() throws {
        var profile = WindowProfile(fingerprint: "set-A")
        profile.addArrangement(named: "Работа", records: records(2, tag: "w"), at: t0)
        let evening = records(1, tag: "e", x: 900)
        profile.addArrangement(named: "Вечер", records: evening, at: t0.addingTimeInterval(60))
        var document = WindowsDocument()
        document.profiles["set-A"] = profile
        let data = try JSONStore<WindowsDocument>.makeEncoder().encode(document)
        let old = try JSONStore<WindowsDocument>.makeDecoder().decode(OldDocument.self, from: data)
        #expect(old.profiles["set-A"]?.pinned == evening)
        #expect(old.profiles["set-A"]?.pinnedAt == t0.addingTimeInterval(60))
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
