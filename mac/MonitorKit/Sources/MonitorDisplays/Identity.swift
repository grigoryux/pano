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
        // У каждого опознания — номер записи, которая дала место (в реестре или среди правок; -1 — места нет): он решает столкновение
        // равных по надёжности.
        var results: [(resolution: Resolution, entry: Int)] = displays.map { display in
            let ordinal = ordinals[display.runtimeID] ?? 0
            let key = display.key
            let twinsCount = displays.filter { $0.key == key }.count

            if let index = overrides.firstIndex(where: { $0.matches(display) }) {
                return (Resolution(runtimeID: display.runtimeID, key: key, slot: overrides[index].slot, ordinal: ordinal,
                                   tier: .override, confidence: .high, candidates: []), index)
            }

            let sameKey = assignments.indices.filter { assignments[$0].key == key }
            if sameKey.count == 1, twinsCount == 1, let only = sameKey.first {
                return (Resolution(runtimeID: display.runtimeID, key: key, slot: assignments[only].slot, ordinal: ordinal,
                                   tier: .uniqueKey, confidence: .high, candidates: []), only)
            }
            if sameKey.count > 1 || twinsCount > 1, let match = sameKey.first(where: { assignments[$0].ordinal == ordinal }) {
                // Близнецы: номер блока — эвристика. Если живых близнецов столько же, сколько записей, соответствие
                // правдоподобно, но система сама их путает — уверенность низкая в любом случае.
                return (Resolution(runtimeID: display.runtimeID, key: key, slot: assignments[match].slot, ordinal: ordinal,
                                   tier: .ordinalAmongTwins, confidence: .low, candidates: []), match)
            }
            if sameKey.isEmpty {
                let renamed = assignments.filter { $0.key.sameHardware(as: key) && $0.key != key }
                if !renamed.isEmpty {
                    return (Resolution(runtimeID: display.runtimeID, key: key, slot: nil, ordinal: ordinal,
                                       tier: .nameChanged, confidence: .low, candidates: renamed.map(\.slot)), -1)
                }
            }
            return (Resolution(runtimeID: display.runtimeID, key: key, slot: nil, ordinal: ordinal,
                               tier: .unknown, confidence: .low, candidates: []), -1)
        }

        // Одно место — одному экрану: при столкновении остаётся тот, чьё опознание надёжнее (раньше в порядке уровней), а при равной
        // надёжности — тот, чья запись новее (дальше в реестре или среди правок). Одно место делят одноимённые мониторы (новый тройной
        // монитор занял места прежнего), и итог не должен зависеть от порядка, в котором система перечислила экраны.
        let rank: [Resolution.Tier: Int] = [.override: 0, .uniqueKey: 1, .ordinalAmongTwins: 2, .nameChanged: 3, .unknown: 4]
        var owner: [SlotID: Int] = [:]
        for index in results.indices {
            guard let slot = results[index].resolution.slot else { continue }
            guard let current = owner[slot] else {
                owner[slot] = index
                continue
            }
            let challenger = (rank[results[index].resolution.tier] ?? 9, -results[index].entry)
            let holder = (rank[results[current].resolution.tier] ?? 9, -results[current].entry)
            if challenger < holder {
                results[current].resolution = results[current].resolution.demoted()
                owner[slot] = index
            } else {
                results[index].resolution = results[index].resolution.demoted()
            }
        }
        return results.map(\.resolution)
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
    /// Претенденты на одно место: то же место по имени и то же имя монитора.
    private struct Rivals: Hashable {
        var base: String
        var name: String
    }

    /// Номер экрана системы → предлагаемое место. Встроенный — «ноутбук»; имена на `-L`/`-M`/`-R` — «левая»/«средняя»/«правая»;
    /// иначе — имя из паспорта (пустое — «экран»). Повторы получают номер: «экран 2».
    ///
    /// Место из реестра (оно записано за другим монитором, сейчас не подключённым) экран получает, только если у всех записей этого места
    /// то же имя монитора, что у экрана (новый тройной монитор с теми же именами панелей — снова «левая / средняя / правая»), и экран —
    /// единственный претендент: один такой среди называемых или единственный подключённый напрямую, когда остальные — через драйвер
    /// (второй вход монитора через DisplayLink). Безымянный внешний чужого места не берёт. Номера («средняя 2») мест реестра не повторяют.
    /// - Parameters:
    ///   - taken: места подключённых и опознанных экранов: их не получает никто.
    ///   - registry: реестр мест (`LayoutDocument.assignments`).
    ///   - connections: как подключён каждый экран. Первыми называются подключённые напрямую (и встроенный), потом неизвестные, потом
    ///     через драйвер; нет сведений — как «неизвестно».
    public static func proposals(
        for displays: [ObservedDisplay], taken: Set<SlotID> = [], registry: [SlotAssignment] = [],
        connections: [UInt32: DisplayConnection] = [:]
    ) -> [UInt32: SlotID] {
        func rank(_ display: ObservedDisplay) -> Int {
            if display.evidence.isBuiltin { return 0 }
            switch connections[display.runtimeID] {
            case .direct: return 0
            case .driver: return 2
            case .unknown, nil: return 1
            }
        }
        let registered = Set(registry.map(\.slot))
        let rivals = Dictionary(grouping: displays) { Rivals(base: baseName(for: $0), name: $0.key.name) }

        /// Место реестра `slot` — того же монитора по имени, и этот экран на него единственный претендент.
        func mayShare(_ slot: SlotID, _ display: ObservedDisplay) -> Bool {
            let name = display.key.name
            guard display.evidence.isBuiltin || !name.isEmpty else { return false }
            guard registry.allSatisfy({ $0.slot != slot || $0.key.name == name }) else { return false }
            let others = (rivals[Rivals(base: baseName(for: display), name: name)] ?? []).filter { $0.runtimeID != display.runtimeID }
            if others.isEmpty { return true }
            return connections[display.runtimeID] == .direct && others.allSatisfy { connections[$0.runtimeID] == .driver }
        }

        var used = taken
        var result: [UInt32: SlotID] = [:]
        let ordered = displays.sorted {
            (rank($0), $0.evidence.unit, $0.runtimeID) < (rank($1), $1.evidence.unit, $1.runtimeID)
        }
        for display in ordered {
            let base = baseName(for: display)
            let own = SlotID(base)
            if !used.contains(own), !registered.contains(own) || mayShare(own, display) {
                used.insert(own)
                result[display.runtimeID] = own
                continue
            }
            var number = 2
            while used.contains(SlotID("\(base) \(number)")) || registered.contains(SlotID("\(base) \(number)")) {
                number += 1
            }
            let numbered = SlotID("\(base) \(number)")
            used.insert(numbered)
            result[display.runtimeID] = numbered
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
