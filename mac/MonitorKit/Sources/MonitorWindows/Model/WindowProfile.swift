import CoreGraphics
import Foundation
import MonitorCore

/// Окна одного набора экранов (по отпечатку набора) в двух слоях.
///
/// - `pinned` — «закреплённое»: ставится ТОЛЬКО явным действием владельца и сам не меняется;
/// - `lastGood` — «последнее хорошее»: обновляется само, но только по условиям `CaptureGate` и только дельтами
///   (`ProfileUpdater`). Одно прежнее поколение хранится рядом: если в «последнее хорошее» всё же попало лишнее,
///   на шаг назад вернуться можно.
///
/// Для восстановления берётся закреплённое, а при его отсутствии — последнее хорошее.
public struct WindowProfile: Codable, Sendable, Equatable {
    public enum Layer: String, Codable, Sendable {
        case pinned
        case lastGood
    }

    public var fingerprint: String
    public var pinned: [WindowRecord]?
    public var pinnedAt: Date?
    public var lastGood: [WindowRecord]
    public var lastGoodAt: Date?
    public var previousLastGood: [WindowRecord]?
    public var previousLastGoodAt: Date?
    /// Когда началось текущее поколение «последнего хорошего»: пока оно моложе `rollInterval`, правки копятся
    /// в нём, а прежнее поколение не трогается.
    public var generationStartedAt: Date?

    public init(fingerprint: String) {
        self.fingerprint = fingerprint
        self.lastGood = []
    }

    /// Какой слой пойдёт в восстановление; `nil` — профиль пуст.
    public var activeLayer: Layer? {
        if let pinned, !pinned.isEmpty { return .pinned }
        return lastGood.isEmpty ? nil : .lastGood
    }

    /// Записи для восстановления: закреплённое, иначе последнее хорошее.
    public var activeRecords: [WindowRecord] {
        if let pinned, !pinned.isEmpty { return pinned }
        return lastGood
    }

    /// Явное действие владельца «сохранить окна для этого набора». Пустой список не закрепляется.
    public mutating func pin(_ records: [WindowRecord], at date: Date) {
        guard !records.isEmpty else { return }
        pinned = records
        pinnedAt = date
    }

    public mutating func unpin() {
        pinned = nil
        pinnedAt = nil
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
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        let pinned = try container.decodeIfPresent([WindowRecord].self, forKey: .pinned)
        self.pinned = (pinned?.isEmpty ?? true) ? nil : pinned
        pinnedAt = try container.decodeIfPresent(Date.self, forKey: .pinnedAt)
        lastGood = try container.decodeIfPresent([WindowRecord].self, forKey: .lastGood) ?? []
        lastGoodAt = try container.decodeIfPresent(Date.self, forKey: .lastGoodAt)
        previousLastGood = try container.decodeIfPresent([WindowRecord].self, forKey: .previousLastGood)
        previousLastGoodAt = try container.decodeIfPresent(Date.self, forKey: .previousLastGoodAt)
        generationStartedAt = try container.decodeIfPresent(Date.self, forKey: .generationStartedAt)
    }
}

/// Файл `windows.json`: профили окон по отпечаткам наборов экранов и выученные минимальные размеры окон.
/// Версию схемы проверяет `WindowsStore`: файл более новой схемы читать и перезаписывать нельзя.
public struct WindowsDocument: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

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
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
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
