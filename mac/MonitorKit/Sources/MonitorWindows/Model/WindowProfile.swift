import CoreGraphics
import Foundation
import MonitorCore

/// Расстановка окон одного набора экранов («Работа», «Монтаж»): закреплённые записи окон всех рабочих столов, имя от владельца и
/// время. Положение и разрешение самих экранов у расстановок общее (раскладка слоя экранов) и сюда не входит.
/// ⛔ Имя — текст владельца: живёт только в `windows.json` и в памяти, в журнал не попадает.
public struct WindowArrangement: Codable, Sendable, Equatable, Identifiable {
    /// Больше стольких знаков (после обрезки пробелов по краям) имя не бывает.
    public static let maximumNameLength = 40

    /// Устойчивый номер: не меняется при переименовании.
    public var id: String
    public var name: String
    public var records: [WindowRecord]
    /// Когда запомнена («Запомнить») последний раз; перенос призрака время не меняет.
    public var savedAt: Date?

    public init(id: String = UUID().uuidString, name: String, records: [WindowRecord], savedAt: Date?) {
        self.id = id
        self.name = name
        self.records = records
        self.savedAt = savedAt
    }

    public enum NameCheck: Sendable, Equatable {
        case valid(String)
        case empty
        case tooLong
    }

    /// Имя от владельца: пробелы и переводы строк по краям обрезаются; пустое — `.empty`, длиннее 40 знаков — `.tooLong`.
    public static func check(name raw: String) -> NameCheck {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        return name.count > maximumNameLength ? .tooLong : .valid(name)
    }

    /// Имя расстановки (в окне — профиля), которой владелец не дал своего: по порядку («Первый», «Второй», …), занятое без учёта
    /// регистра — следующее свободное (`ArrangementNames.next`): третий по счёту — «Третий», даже если у первых двух свои имена.
    public static func defaultName(among existing: [WindowArrangement]) -> String {
        ArrangementNames.next(taken: existing.map(\.name))
    }

    /// Прежние имена по умолчанию («Расстановка 2») — порядковыми («Вторая»), если такое имя не занято: рядом со словом «Расстановка»
    /// в окне они читались как «Расстановка «Расстановка 2»». Имена от владельца не трогаются.
    static func renamingOldDefaults(_ arrangements: [WindowArrangement]) -> [WindowArrangement] {
        var taken = Set(arrangements.map(\.name))
        return arrangements.map { item in
            guard let renamed = ArrangementNames.migrated(item.name), !taken.contains(renamed) else { return item }
            taken.remove(item.name)
            taken.insert(renamed)
            var copy = item
            copy.name = renamed
            return copy
        }
    }
}

/// Окна одного набора экранов (по отпечатку набора).
///
/// - `arrangements` — расстановки по порядку создания и выбранная (`activeArrangementID`): ставятся и меняются ТОЛЬКО явными
///   действиями владельца («Запомнить» обновляет выбранную, «Запомнить как новую» добавляет, выбор, переименование, удаление);
/// - `lastGood` — «последнее хорошее», одно на набор: обновляется само, но только по условиям `CaptureGate` и только дельтами
///   (`ProfileUpdater`). Одно прежнее поколение хранится рядом: если в «последнее хорошее» всё же попало лишнее, на шаг назад
///   вернуться можно.
///
/// Для восстановления берётся выбранная расстановка («закреплённое», `pinned`), а когда расстановок нет — последнее хорошее.
///
/// Файл: пишутся `arrangements` и выбранная (схема 2, см. `WindowsDocument`). Файл схемы 1 (без `arrangements`) читается так: его
/// `pinned` — одна расстановка «Первая», выбранная. Прежние имена по умолчанию («Расстановка 2») читаются порядковыми («Вторая»).
public struct WindowProfile: Codable, Sendable, Equatable {
    public enum Layer: String, Codable, Sendable {
        case pinned
        case lastGood
    }

    public var fingerprint: String
    /// Расстановки по порядку создания. Если они есть, одна из них выбрана.
    public private(set) var arrangements: [WindowArrangement]
    public private(set) var activeArrangementID: String?
    public var lastGood: [WindowRecord]
    public var lastGoodAt: Date?
    public var previousLastGood: [WindowRecord]?
    public var previousLastGoodAt: Date?
    /// Когда началось текущее поколение «последнего хорошего»: пока оно моложе `rollInterval`, правки копятся
    /// в нём, а прежнее поколение не трогается.
    public var generationStartedAt: Date?

    public init(fingerprint: String) {
        self.fingerprint = fingerprint
        self.arrangements = []
        self.lastGood = []
    }

    /// Выбранная расстановка (её вернут «Вернуть» и «Возвращать после сна»); `nil` — расстановок нет.
    public var activeArrangement: WindowArrangement? {
        activeArrangementID.flatMap { id in arrangements.first { $0.id == id } }
    }

    /// «Закреплённое» — записи выбранной расстановки; `nil` — расстановок нет.
    public var pinned: [WindowRecord]? {
        activeArrangement.flatMap { $0.records.isEmpty ? nil : $0.records }
    }

    /// Когда запомнена выбранная расстановка.
    public var pinnedAt: Date? {
        pinned == nil ? nil : activeArrangement?.savedAt
    }

    /// Какой слой пойдёт в восстановление; `nil` — профиль пуст.
    public var activeLayer: Layer? {
        if pinned != nil { return .pinned }
        return lastGood.isEmpty ? nil : .lastGood
    }

    /// Записи для восстановления: выбранная расстановка, иначе последнее хорошее.
    public var activeRecords: [WindowRecord] {
        pinned ?? lastGood
    }

    /// «Запомнить»: записи ВЫБРАННОЙ расстановки заменяются этими; расстановок нет — создаётся первая («Первый») и
    /// становится выбранной. Пустой список не запоминается.
    public mutating func pin(_ records: [WindowRecord], at date: Date) {
        guard !records.isEmpty else { return }
        if let index = activeIndex {
            arrangements[index].records = records
            arrangements[index].savedAt = date
        } else {
            addArrangement(named: WindowArrangement.defaultName(among: arrangements), records: records, at: date)
        }
    }

    /// «Запомнить как новую»: новая расстановка в конце списка; она становится выбранной. Возвращает её номер (пустой список —
    /// ничего не добавлено, `nil`).
    @discardableResult
    public mutating func addArrangement(named name: String, records: [WindowRecord], at date: Date, id: String = UUID().uuidString) -> String? {
        guard !records.isEmpty else { return nil }
        arrangements.append(WindowArrangement(id: id, name: name, records: records, savedAt: date))
        activeArrangementID = id
        return id
    }

    /// «Запомнить» в КОНКРЕТНУЮ расстановку (ту, что была выбрана, когда владелец нажал кнопку): записи заменяются, время — новое.
    /// `false` — такой расстановки нет (её удалили, пока шёл опрос) или список пуст.
    @discardableResult
    public mutating func updateArrangement(_ id: String, records: [WindowRecord], at date: Date) -> Bool {
        guard !records.isEmpty, let index = arrangements.firstIndex(where: { $0.id == id }) else { return false }
        arrangements[index].records = records
        arrangements[index].savedAt = date
        return true
    }

    /// Правка записей выбранной расстановки без нового запоминания (перенос призрака владельцем): время прежнее.
    public mutating func replaceActiveRecords(_ records: [WindowRecord]) {
        guard let index = activeIndex, !records.isEmpty else { return }
        arrangements[index].records = records
    }

    /// Выбрать расстановку. `false` — такой нет.
    @discardableResult
    public mutating func selectArrangement(_ id: String) -> Bool {
        guard arrangements.contains(where: { $0.id == id }) else { return false }
        activeArrangementID = id
        return true
    }

    /// Переименовать (имя уже проверено `WindowArrangement.check`). `false` — такой нет.
    @discardableResult
    public mutating func renameArrangement(_ id: String, to name: String) -> Bool {
        guard let index = arrangements.firstIndex(where: { $0.id == id }) else { return false }
        arrangements[index].name = name
        return true
    }

    /// Удалить расстановку. Удалили выбранную — выбранной становится соседняя (предыдущая, иначе следующая); удалили последнюю —
    /// расстановок нет, восстановление идёт по «последнему хорошему». `false` — такой нет.
    @discardableResult
    public mutating func deleteArrangement(_ id: String) -> Bool {
        guard let index = arrangements.firstIndex(where: { $0.id == id }) else { return false }
        arrangements.remove(at: index)
        if activeArrangementID == id {
            activeArrangementID = arrangements.isEmpty ? nil : arrangements[max(0, index - 1)].id
        }
        return true
    }

    /// «Перенести»: расстановки другого набора экранов (копии, `ArrangementCopies`) — только в набор, у которого СВОИХ расстановок нет:
    /// двойное нажатие и повтор ничего не дублируют и ничего не заменяют. Пустые отбрасываются; выбранной становится `activeID`, а если
    /// такой среди перенесённых нет — первая. `false` — у набора уже есть расстановки или переносить нечего (ничего не изменилось).
    @discardableResult
    public mutating func adopt(_ incoming: [WindowArrangement], selecting activeID: String?) -> Bool {
        guard arrangements.isEmpty else { return false }
        let kept = incoming.filter { !$0.records.isEmpty }
        guard let first = kept.first else { return false }
        arrangements = kept
        activeArrangementID = kept.contains { $0.id == activeID } ? activeID : first.id
        return true
    }

    /// Снять закрепление: расстановок больше нет, дальше восстановление идёт по «последнему хорошему».
    public mutating func unpin() {
        arrangements = []
        activeArrangementID = nil
    }

    private var activeIndex: Int? {
        activeArrangementID.flatMap { id in arrangements.firstIndex { $0.id == id } }
    }

    /// Номер расстановки, в которую превращается `pinned` файла прежней сборки: один и тот же при каждом чтении, пока файл не
    /// перезаписан (иначе выбор в окне программы терялся бы между чтениями).
    static func migratedArrangementID(_ fingerprint: String) -> String {
        "pinned-\(fingerprint)"
    }

    /// Новое «последнее хорошее». Поколение сдвигается (прежнее содержимое уходит в `previousLastGood`, одно, старое
    /// затирается), только если сменились МЕСТА окон или состав записей и поколению больше `rollInterval`. Заголовки и
    /// порядок меняются почти при каждом опросе — если бы поколение сдвигалось из-за них, вернуться к состоянию до
    /// порчи было бы уже нельзя.
    public mutating func updateLastGood(_ records: [WindowRecord], at date: Date, rollInterval: TimeInterval = 30 * 60) {
        guard records != lastGood else { return }
        let sameGeneration = generationStartedAt.map { date.timeIntervalSince($0) < rollInterval } ?? false
        let layoutChanged = Self.layoutDiffers(lastGood, records)
        if layoutChanged, !sameGeneration {
            if !lastGood.isEmpty {
                previousLastGood = lastGood
                previousLastGoodAt = lastGoodAt
            }
            generationStartedAt = date
        } else if generationStartedAt == nil {
            generationStartedAt = date
        }
        lastGood = records
        if layoutChanged || lastGoodAt == nil { lastGoodAt = date }
    }

    /// Состав записей или место хотя бы одного окна изменились.
    static func layoutDiffers(_ old: [WindowRecord], _ new: [WindowRecord]) -> Bool {
        guard old.count == new.count else { return true }
        var places: [UUID: Placement] = [:]
        for record in old { places[record.id] = record.placement }
        for record in new where places[record.id] != record.placement { return true }
        return false
    }

    /// Возврат на прежнее поколение «последнего хорошего»; текущее становится прежним. `false` — прежнего нет.
    @discardableResult
    public mutating func revertToPreviousGeneration(at date: Date) -> Bool {
        guard let previous = previousLastGood else { return false }
        previousLastGood = lastGood.isEmpty ? nil : lastGood
        previousLastGoodAt = lastGoodAt
        lastGood = previous
        lastGoodAt = date
        generationStartedAt = date
        return true
    }

    private enum CodingKeys: String, CodingKey {
        case fingerprint, pinned, pinnedAt, lastGood, lastGoodAt, previousLastGood, previousLastGoodAt, generationStartedAt
        case arrangements, activeArrangement
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        lastGood = try container.decodeIfPresent([WindowRecord].self, forKey: .lastGood) ?? []
        lastGoodAt = try container.decodeIfPresent(Date.self, forKey: .lastGoodAt)
        previousLastGood = try container.decodeIfPresent([WindowRecord].self, forKey: .previousLastGood)
        previousLastGoodAt = try container.decodeIfPresent(Date.self, forKey: .previousLastGoodAt)
        generationStartedAt = try container.decodeIfPresent(Date.self, forKey: .generationStartedAt)
        if let stored = try container.decodeIfPresent([WindowArrangement].self, forKey: .arrangements) {
            // Пустые расстановки не бывают (запоминается только непустое): попавшие в файл руками — отбрасываются.
            arrangements = WindowArrangement.renamingOldDefaults(stored.filter { !$0.records.isEmpty })
            let active = try container.decodeIfPresent(String.self, forKey: .activeArrangement)
            activeArrangementID = arrangements.contains { $0.id == active } ? active : arrangements.first?.id
        } else if let pinned = try container.decodeIfPresent([WindowRecord].self, forKey: .pinned), !pinned.isEmpty {
            // Файл прежней сборки: закреплённое — одна расстановка «Первая», выбранная (имя — как читалось до профилей).
            let migrated = WindowArrangement(
                id: Self.migratedArrangementID(fingerprint), name: ArrangementNames.legacyOrdinal(1), records: pinned,
                savedAt: try container.decodeIfPresent(Date.self, forKey: .pinnedAt))
            arrangements = [migrated]
            activeArrangementID = migrated.id
        } else {
            arrangements = []
            activeArrangementID = nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fingerprint, forKey: .fingerprint)
        try container.encode(lastGood, forKey: .lastGood)
        try container.encodeIfPresent(lastGoodAt, forKey: .lastGoodAt)
        try container.encodeIfPresent(previousLastGood, forKey: .previousLastGood)
        try container.encodeIfPresent(previousLastGoodAt, forKey: .previousLastGoodAt)
        try container.encodeIfPresent(generationStartedAt, forKey: .generationStartedAt)
        try container.encode(arrangements, forKey: .arrangements)
        try container.encodeIfPresent(activeArrangementID, forKey: .activeArrangement)
    }
}

/// Файл `windows.json`: профили окон по отпечаткам наборов экранов и выученные минимальные размеры окон.
/// Версию схемы проверяет `WindowsStore`: файл более новой схемы читать и перезаписывать нельзя.
///
/// Схема 2 — расстановки (`WindowProfile.arrangements`). Прежние сборки знают только схему 1 и файл схемы 2 не трогают (для них он
/// «от более новой версии»: только чтение): иначе они через секунды переписали бы его без расстановок (их «последнее хорошее»
/// пишется само), и пропали бы все расстановки, кроме выбранной. Файл схемы 1 читается как прежде; записывается всегда схема 2.
public struct WindowsDocument: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    /// Ключ — отпечаток набора экранов.
    public var profiles: [String: WindowProfile]
    /// Выученные минимальные размеры окон по приложению (bundle id): окно не уменьшается ниже них.
    public var minimumSizes: [String: CGSize]

    public init(profiles: [String: WindowProfile] = [:], minimumSizes: [String: CGSize] = [:]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.profiles = profiles
        self.minimumSizes = minimumSizes
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profiles, minimumSizes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Файл прежней схемы прочитан по её правилам — в памяти он уже нынешней: записывается всегда нынешняя схема.
        _ = try container.decode(Int.self, forKey: .schemaVersion)
        schemaVersion = Self.currentSchemaVersion
        profiles = try container.decodeIfPresent([String: WindowProfile].self, forKey: .profiles) ?? [:]
        minimumSizes = try container.decodeIfPresent([String: CGSize].self, forKey: .minimumSizes) ?? [:]
    }

    public func profile(for fingerprint: String) -> WindowProfile? {
        profiles[fingerprint]
    }

    /// Профиль набора; если его нет — создаётся пустой.
    public mutating func withProfile<Result>(for fingerprint: String, _ body: (inout WindowProfile) -> Result) -> Result {
        var profile = profiles[fingerprint] ?? WindowProfile(fingerprint: fingerprint)
        let result = body(&profile)
        profiles[fingerprint] = profile
        return result
    }
}
