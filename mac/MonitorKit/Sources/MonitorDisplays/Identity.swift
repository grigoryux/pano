import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Опознание экранов. Система узнаёт экран по UUID, а UUID зависит от порта и от памяти системы: у левой и средней
// панелей одинаковые производитель, модель и серийный номер, и различает их только порт. Поэтому программа опознаёт
// экран сама: по ключу из паспорта (производитель, модель, серийный, ИМЯ) и по «месту» (`SlotID`), которое назначил
// владелец. Размеры в пикселях и миллиметрах в ключ не входят: в середине сборки набора они меняются.
// ═══════════════════════════════════════════════════════════════════════════════

/// Ключ экрана из паспорта. Не меняется между подключениями, пока не сменится сам монитор.
public struct DisplayKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var vendor: UInt32
    public var model: UInt32
    public var serial: UInt32
    public var name: String

    public init(vendor: UInt32, model: UInt32, serial: UInt32, name: String) {
        self.vendor = vendor
        self.model = model
        self.serial = serial
        self.name = DisplayEvidence.normalized(name)
    }

    public init(_ evidence: DisplayEvidence) {
        self.init(vendor: evidence.vendor, model: evidence.model, serial: evidence.serial, name: evidence.name)
    }

    public var description: String { "\(vendor):\(model):\(serial):\(name)" }

    public static func < (lhs: DisplayKey, rhs: DisplayKey) -> Bool {
        lhs.description < rhs.description
    }

    /// Тот же физический монитор по паспорту без имени (для случая «имя изменилось»).
    func sameHardware(as other: DisplayKey) -> Bool {
        vendor == other.vendor && model == other.model && serial == other.serial
    }
}

/// «Это место — вот этот экран»: запись реестра мест. У близнецов (одинаковый ключ) различает номер `ordinal`.
public struct SlotAssignment: Codable, Sendable, Hashable {
    public var slot: SlotID
    public var key: DisplayKey
    public var ordinal: Int

    public init(slot: SlotID, key: DisplayKey, ordinal: Int) {
        self.slot = slot
        self.key = key
        self.ordinal = ordinal
    }
}

/// Ручная правка владельца: «этот физический экран (по номеру блока и/или UUID системы) — вот это место».
/// Побеждает всё остальное; нужна для близнецов, которых система путает.
public struct DisplayOverride: Codable, Sendable, Hashable {
    public var slot: SlotID
    public var key: DisplayKey
    public var unit: UInt32?
    public var systemUUID: String?

    public init(slot: SlotID, key: DisplayKey, unit: UInt32? = nil, systemUUID: String? = nil) {
        self.slot = slot
        self.key = key
        self.unit = unit
        self.systemUUID = systemUUID
    }

    func matches(_ display: ObservedDisplay) -> Bool {
        guard display.key == key else { return false }
        if let unit, unit != display.evidence.unit { return false }
        if let systemUUID, systemUUID != display.evidence.systemUUID { return false }
        return unit != nil || systemUUID != nil
    }
}

/// Итог опознания одного экрана.
public struct Resolution: Sendable, Hashable {
    public enum Tier: String, Sendable, Hashable {
        /// Владелец указал вручную.
        case override
        /// Единственный экран с таким ключом.
        case uniqueKey
        /// Близнецы: различены по номеру блока, потом по номеру экрана в системе. Эвристика — система сама их путает.
        case ordinalAmongTwins
        /// Паспорт тот же, а имя другое: спросить владельца, не угадывать.
        case nameChanged
        /// Новый экран, которого нет в реестре.
        case unknown
    }

    public enum Confidence: String, Sendable, Hashable {
        case high
        /// Постоянную запись раскладки по такому опознанию делать нельзя: только на сеанс.
        case low
    }

    public var runtimeID: UInt32
    public var key: DisplayKey
    /// Место, если опознан; иначе nil.
    public var slot: SlotID?
    /// Номер среди экранов с тем же ключом (у единственного — 0).
    public var ordinal: Int
    public var tier: Tier
    public var confidence: Confidence
    /// Для `.nameChanged`: места, которые занимали экраны с тем же паспортом, но другим именем.
    public var candidates: [SlotID]

    /// «Токен» экрана для отпечатка и профилей: `ключ#номер`.
    public var token: String { "\(key)#\(ordinal)" }
}

public enum IdentityResolver {
    /// Опознаёт экраны. Порядок результата — как у `displays`. Два экрана не получают одно место:
    /// второму претенденту место не достаётся (он становится `.unknown`).
    public static func resolve(
        displays: [ObservedDisplay],
        assignments: [SlotAssignment],
        overrides: [DisplayOverride] = []
    ) -> [Resolution] {
        let ordinals = Ordinals.assign(displays)
        var results: [Resolution] = displays.map { display in
            let ordinal = ordinals[display.runtimeID] ?? 0
            let key = display.key
            let twinsCount = displays.filter { $0.key == key }.count

            if let override = overrides.first(where: { $0.matches(display) }) {
                return Resolution(runtimeID: display.runtimeID, key: key, slot: override.slot, ordinal: ordinal,
                                  tier: .override, confidence: .high, candidates: [])
            }

            let sameKey = assignments.filter { $0.key == key }
            if sameKey.count == 1, twinsCount == 1, let only = sameKey.first {
                return Resolution(runtimeID: display.runtimeID, key: key, slot: only.slot, ordinal: ordinal,
                                  tier: .uniqueKey, confidence: .high, candidates: [])
            }
            if sameKey.count > 1 || twinsCount > 1, let match = sameKey.first(where: { $0.ordinal == ordinal }) {
                // Близнецы: номер блока — эвристика. Если живых близнецов столько же, сколько записей, соответствие
                // правдоподобно, но система сама их путает — уверенность низкая в любом случае.
                return Resolution(runtimeID: display.runtimeID, key: key, slot: match.slot, ordinal: ordinal,
                                  tier: .ordinalAmongTwins, confidence: .low, candidates: [])
            }
            if sameKey.isEmpty {
                let renamed = assignments.filter { $0.key.sameHardware(as: key) && $0.key != key }
                if !renamed.isEmpty {
                    return Resolution(runtimeID: display.runtimeID, key: key, slot: nil, ordinal: ordinal,
                                      tier: .nameChanged, confidence: .low, candidates: renamed.map(\.slot))
                }
            }
            return Resolution(runtimeID: display.runtimeID, key: key, slot: nil, ordinal: ordinal,
                              tier: .unknown, confidence: .low, candidates: [])
        }

        // Одно место — одному экрану: при столкновении остаётся тот, чьё опознание надёжнее (раньше в порядке уровней).
        let rank: [Resolution.Tier: Int] = [.override: 0, .uniqueKey: 1, .ordinalAmongTwins: 2, .nameChanged: 3, .unknown: 4]
        var owner: [SlotID: Int] = [:]
        for (index, result) in results.enumerated() {
            guard let slot = result.slot else { continue }
            if let current = owner[slot] {
                let currentRank = rank[results[current].tier] ?? 9
                let newRank = rank[result.tier] ?? 9
                if newRank < currentRank {
                    results[current] = results[current].demoted()
                    owner[slot] = index
                } else {
                    results[index] = result.demoted()
                }
            } else {
                owner[slot] = index
            }
        }
        return results
    }

    public static func resolve(snapshot: DisplaySnapshot, assignments: [SlotAssignment], overrides: [DisplayOverride] = []) -> [Resolution] {
        resolve(displays: snapshot.active, assignments: assignments, overrides: overrides)
    }
}

extension Resolution {
    fileprivate func demoted() -> Resolution {
        var copy = self
        copy.slot = nil
        copy.tier = .unknown
        copy.confidence = .low
        return copy
    }
}

/// Номера экранов среди тех, у кого одинаковый ключ: сначала по номеру блока системы, потом по номеру экрана.
enum Ordinals {
    static func assign(_ displays: [ObservedDisplay]) -> [UInt32: Int] {
        var result: [UInt32: Int] = [:]
        let groups = Dictionary(grouping: displays, by: \.key)
        for (_, group) in groups {
            let sorted = group.sorted {
                ($0.evidence.unit, $0.runtimeID) < ($1.evidence.unit, $1.runtimeID)
            }
            for (index, display) in sorted.enumerated() {
                result[display.runtimeID] = index
            }
        }
        return result
    }
}

/// Предложение мест для экранов, которых нет в реестре.
public enum SlotNamer {
    /// Номер экрана системы → предлагаемое место. Встроенный — «ноутбук»; имена на `-L`/`-M`/`-R` — «левая»/«средняя»/«правая»;
    /// иначе — имя из паспорта (пустое — «экран»). Повторы получают номер: «экран 2». `taken` — уже занятые места реестра.
    public static func proposals(for displays: [ObservedDisplay], taken: Set<SlotID> = []) -> [UInt32: SlotID] {
        var used = taken
        var result: [UInt32: SlotID] = [:]
        let ordered = displays.sorted { ($0.evidence.unit, $0.runtimeID) < ($1.evidence.unit, $1.runtimeID) }
        for display in ordered {
            let base = baseName(for: display)
            var candidate = base
            var number = 1
            while used.contains(SlotID(candidate)) {
                number += 1
                candidate = "\(base) \(number)"
            }
            used.insert(SlotID(candidate))
            result[display.runtimeID] = SlotID(candidate)
        }
        return result
    }

    static func baseName(for display: ObservedDisplay) -> String {
        if display.evidence.isBuiltin { return "ноутбук" }
        let name = display.evidence.name
        if let suffix = positionSuffix(of: name) {
            switch suffix {
            case "l": return "левая"
            case "m": return "средняя"
            default: return "правая"
            }
        }
        return name.isEmpty ? "экран" : name
    }

    /// `TriFold-L`, `tri_fold M`, `Панель R` → "l" / "m" / "r".
    private static func positionSuffix(of name: String) -> String? {
        let lowered = name.lowercased()
        guard lowered.count >= 2, let last = lowered.last, "lmr".contains(last) else { return nil }
        let separator = lowered[lowered.index(lowered.endIndex, offsetBy: -2)]
        guard separator == "-" || separator == "_" || separator == " " else { return nil }
        return String(last)
    }
}
