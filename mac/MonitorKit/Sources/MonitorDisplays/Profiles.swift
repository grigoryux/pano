import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Профили раскладки: для какого набора экранов как стоят экраны. Профиль сохраняется ТОЛЬКО по явному действию
// владельца («Сохранить текущую раскладку»): автообучения нет.
// ═══════════════════════════════════════════════════════════════════════════════

/// Как стоит один экран профиля.
public struct SlotLayout: Codable, Sendable, Hashable {
    public var slot: SlotID
    public var key: DisplayKey
    /// Номер среди экранов с тем же ключом (у единственного — 0).
    public var ordinal: Int
    /// Левый верхний угол в общем пространстве точек.
    public var origin: CGPoint
    public var mode: ModeSpec
    /// Главный экран (с меню и Dock): тот, чей левый верхний угол в (0, 0).
    public var isMain: Bool

    public init(slot: SlotID, key: DisplayKey, ordinal: Int, origin: CGPoint, mode: ModeSpec, isMain: Bool) {
        self.slot = slot
        self.key = key
        self.ordinal = ordinal
        self.origin = origin
        self.mode = mode
        self.isMain = isMain
    }

    public var token: String { "\(key)#\(ordinal)" }
}

public struct DisplayProfile: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// Отпечаток набора, для которого снят профиль.
    public var fingerprint: String
    public var layouts: [SlotLayout]
    public var savedAt: Date

    public init(id: UUID = UUID(), name: String, fingerprint: String, layouts: [SlotLayout], savedAt: Date) {
        self.id = id
        self.name = name
        self.fingerprint = fingerprint
        self.layouts = layouts
        self.savedAt = savedAt
    }

    /// Токены экранов, без которых профиль неполон.
    public var requiredTokens: [String] { layouts.map(\.token).sorted() }
}

/// Файл `layouts.json`.
///
/// Схема 2 — решения владельца о вторых входах (`duplicates`). Прежние сборки знают только схему 1 и файл схемы 2 не трогают (для них
/// он «от более новой версии»: только чтение) — иначе они переписали бы его без решений, и второй вход снова стал бы «не решён». Файл
/// схемы 1 читается своим разбором (решений в нём нет): синтезированный не прочитал бы его, и `JSONStore` отложил бы файл как битый —
/// владелец потерял бы раскладки и реестр мест. Записывается всегда нынешняя схема (`LayoutStore`).
public struct LayoutDocument: Codable, Sendable, Equatable {
    public static let currentSchema = 2

    public var schemaVersion: Int
    /// Реестр мест: какой экран какое место занимает. Общий для всех профилей.
    public var assignments: [SlotAssignment]
    public var overrides: [DisplayOverride]
    public var profiles: [DisplayProfile]
    /// Автоприменение. По умолчанию ВЫКЛЮЧЕНО: сначала режим тени (только журнал).
    public var autoApply: Bool
    /// Решения владельца о вторых входах мониторов: по одному на второй вход (ключ `duplicate`).
    public var duplicates: [DuplicateDecision]

    public init(
        schemaVersion: Int = LayoutDocument.currentSchema,
        assignments: [SlotAssignment] = [],
        overrides: [DisplayOverride] = [],
        profiles: [DisplayProfile] = [],
        autoApply: Bool = false,
        duplicates: [DuplicateDecision] = []
    ) {
        self.schemaVersion = schemaVersion
        self.assignments = assignments
        self.overrides = overrides
        self.profiles = profiles
        self.autoApply = autoApply
        self.duplicates = duplicates
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, assignments, overrides, profiles, autoApply, duplicates
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Поля схемы 1 обязательны, как и прежде: файл без них битый (откладывается в сторону), а не пустой лист.
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        assignments = try container.decode([SlotAssignment].self, forKey: .assignments)
        overrides = try container.decode([DisplayOverride].self, forKey: .overrides)
        profiles = try container.decode([DisplayProfile].self, forKey: .profiles)
        autoApply = try container.decode(Bool.self, forKey: .autoApply)
        // Схема 2: в файле схемы 1 решений о вторых входах нет.
        duplicates = try container.decodeIfPresent([DuplicateDecision].self, forKey: .duplicates) ?? []
    }

    /// Файл записан более новой версией программы: читаем, но не пишем.
    public var isReadOnly: Bool { schemaVersion > Self.currentSchema }
}

// MARK: - Подбор профиля

public struct PartialMatch: Sendable, Equatable {
    public var profile: DisplayProfile
    /// Каких экранов профиля сейчас нет на месте.
    public var missing: [DisplayKey]
}

public enum MatchResult: Sendable, Equatable {
    /// Все экраны профиля на месте. Лишние экраны (например, телевизор) не мешают.
    case complete(DisplayProfile)
    /// Часть экранов профиля на месте, остальные ещё не пришли.
    case partial(PartialMatch)
    case unknown
}

/// Почему профиль — не этот набор, хотя его мониторы (часть или все) на месте.
public enum CandidateRejection: Sendable, Equatable {
    /// Монитор профиля заменили: рядом чужой монитор с именем недостающего (новый тройной монитор, другая панель «TriFold-R»).
    case replaced
    /// Другой стол: из профиля на месте только встроенный экран, а рядом чужие мониторы (ноутбук принесли к другому набору).
    case otherDesk
}

public enum ProfileMatcher {
    /// Подбор по составу. Подходит профиль, у которого все экраны есть среди присутствующих; из подходящих побеждает
    /// самый большой (потом самый свежий). Если подходящего нет, но часть экранов профиля уже на месте — `.partial`.
    public static func match(snapshot: DisplaySnapshot, document: LayoutDocument) -> MatchResult {
        let candidates = candidates(snapshot: snapshot, document: document)
        if let complete = candidates.complete { return .complete(complete) }
        if let partial = candidates.partial { return .partial(partial) }
        return .unknown
    }

    /// Обе стороны сразу: лучший подходящий профиль и лучший ещё не полный, который БОЛЬШЕ подходящего.
    /// Стабилизатор (M3) по ним решает: применять меньший профиль или ждать большего. Профиль, про который чужие мониторы говорят
    /// «это другой набор» (`rejection`), не кандидат вовсе: незнакомый набор через 10 с — «не запомнено», а не 45 с «ждём ещё 3».
    ///
    /// Второй вход с решением владельца «прятать» (`document.duplicates`) в набор не входит, пока его оригинал на рабочем столе
    /// (`DuplicateHides.excludedKeys`), и чужим не считается никогда (`DuplicateHides.rememberedKeys`): после сна DisplayLink поднимается
    /// раньше панели напрямую, и второй вход с именем недостающей средней иначе выглядел бы её заменой — «другой набор».
    /// - Parameter notStrangers: ещё ключи мониторов, которые чужими не считаются (передаётся в `rejection`).
    public static func candidates(
        snapshot: DisplaySnapshot, document: LayoutDocument, notStrangers: Set<DisplayKey> = []
    ) -> (complete: DisplayProfile?, partial: PartialMatch?) {
        let excluded = DuplicateHides.excludedKeys(in: snapshot, decisions: document.duplicates)
        let present = Set(DisplaySetFingerprint.tokens(for: snapshot.displays, excluding: excluded))
        let notStrangers = notStrangers.union(DuplicateHides.rememberedKeys(document.duplicates))
        let offDesktop = switchedOffTokens(snapshot)
        var bestComplete: DisplayProfile?
        var bestPartial: (match: PartialMatch, overlap: Int)?

        for profile in document.profiles {
            let required = Set(profile.requiredTokens)
            guard !required.isEmpty else { continue }
            let missing = required.subtracting(present)
            if missing.isEmpty {
                if rejection(profile: profile, snapshot: snapshot, notStrangers: notStrangers) != nil { continue }
                if let current = bestComplete {
                    if (profile.layouts.count, profile.savedAt) > (current.layouts.count, current.savedAt) { bestComplete = profile }
                } else {
                    bestComplete = profile
                }
            } else {
                // Не хватает только экранов, которые система видит, но держит не на рабочем столе (закрытая крышка, видеоповтор): они
                // не «придут», ждать их нечего, и профиль с ними — не кандидат (для такого набора нужна своя раскладка).
                if switchedOff(missing, of: profile, in: snapshot, offDesktop: offDesktop) == missing { continue }
                let overlap = required.count - missing.count
                guard overlap > 0 else { continue }
                if rejection(profile: profile, snapshot: snapshot, notStrangers: notStrangers) != nil { continue }
                let missingKeys = profile.layouts.filter { missing.contains($0.token) }.map(\.key)
                let match = PartialMatch(profile: profile, missing: missingKeys)
                if let current = bestPartial {
                    if (overlap, -missing.count, profile.savedAt) > (current.overlap, -current.match.missing.count, current.match.profile.savedAt) {
                        bestPartial = (match, overlap)
                    }
                } else {
                    bestPartial = (match, overlap)
                }
            }
        }
        // «Частичный» интересен, только если он больше подходящего: меньший профиль уже применим сейчас.
        if let complete = bestComplete, let partial = bestPartial, partial.match.profile.layouts.count <= complete.layouts.count {
            bestPartial = nil
        }
        return (bestComplete, bestPartial?.match)
    }

    /// Чистое правило «другой набор». Чужие — мониторы рабочего стола, внешние, с именем и не из профиля (безымянный не в счёт: обычно
    /// это монитор, которому macOS не дала имени, и окно говорит «не узнан»). Профиль отбрасывается, когда чужие есть и у кого-то из них
    /// имя недостающего монитора (`.replaced`) или из профиля на рабочем столе только встроенный экран (`.otherDesk`). У полного профиля
    /// недостающих нет — для него только второе: иначе запомненный «только ноутбук» проглатывал бы любой новый набор как «ноутбук и
    /// лишние». Просто опоздавший монитор (чужих нет) и «поздняя правая плюс телевизор» — по-прежнему ожидание.
    /// - Parameter notStrangers: ключи мониторов, которые чужими не считаются: вторые входы с решением владельца «прятать» (их добавляет
    ///   `candidates` из документа).
    public static func rejection(
        profile: DisplayProfile, snapshot: DisplaySnapshot, notStrangers: Set<DisplayKey> = []
    ) -> CandidateRejection? {
        let required = Set(profile.requiredTokens)
        let onDesktop = snapshot.active
        let ordinals = Ordinals.assign(onDesktop)
        func token(_ display: ObservedDisplay) -> String { "\(display.key)#\(ordinals[display.runtimeID] ?? 0)" }
        let strangers = onDesktop.filter { display in
            !display.evidence.isBuiltin && !display.evidence.name.isEmpty && !required.contains(token(display))
                && !notStrangers.contains(display.key)
        }
        guard !strangers.isEmpty else { return nil }
        let members = onDesktop.filter { required.contains(token($0)) }
        let present = Set(members.map(token))
        let missingNames = Set(profile.layouts.filter { !present.contains($0.token) }.map(\.key.name))
        if strangers.contains(where: { missingNames.contains($0.evidence.name) }) { return .replaced }
        if !members.isEmpty, members.allSatisfy(\.evidence.isBuiltin) { return .otherDesk }
        return nil
    }

    /// Токены экранов, которые подключены, но не на рабочем столе: встроенный при закрытой крышке, видеоповтор.
    static func switchedOffTokens(_ snapshot: DisplaySnapshot) -> Set<String> {
        let off = snapshot.displays.filter { !$0.isOnDesktop }
        let ordinals = Ordinals.assign(off)
        return Set(off.map { "\($0.key)#\(ordinals[$0.runtimeID] ?? 0)" })
    }

    /// Какие из недостающих экранов профиля на деле подключены, но не на рабочем столе. Видеоповтор, которому `NSScreen` не прислал
    /// имени (ключ без имени), узнаётся по паспорту (`sameHardware`): каждый такой повтор — за один экран профиля, не за всех близнецов.
    static func switchedOff(
        _ missing: Set<String>, of profile: DisplayProfile, in snapshot: DisplaySnapshot, offDesktop: Set<String>
    ) -> Set<String> {
        var result = missing.intersection(offDesktop)
        var namelessMirrors = snapshot.mirrored.filter { !$0.evidence.isBuiltin && $0.evidence.name.isEmpty }.map(\.key)
        for layout in profile.layouts.sorted(by: { $0.token < $1.token })
        where missing.contains(layout.token) && !result.contains(layout.token) {
            guard let index = namelessMirrors.firstIndex(where: { $0.sameHardware(as: layout.key) }) else { continue }
            namelessMirrors.remove(at: index)
            result.insert(layout.token)
        }
        return result
    }

    /// Токены экранов профиля, которые подключены, но не на рабочем столе (закрытая крышка, видеоповтор, в том числе безымянный): их не
    /// рисуют «призраком» — они на месте, просто не показывают свою картинку.
    public static func switchedOffMembers(of profile: DisplayProfile, in snapshot: DisplaySnapshot) -> Set<String> {
        switchedOff(Set(profile.requiredTokens), of: profile, in: snapshot, offDesktop: switchedOffTokens(snapshot))
    }

    /// Привязка экранов профиля к живым экранам по токену `ключ#номер`.
    public struct Binding: Sendable, Equatable {
        public var layout: SlotLayout
        /// nil — такого экрана сейчас нет.
        public var display: ObservedDisplay?
    }

    public static func bind(snapshot: DisplaySnapshot, profile: DisplayProfile) -> [Binding] {
        let active = snapshot.active
        let ordinals = Ordinals.assign(active)
        var byToken: [String: ObservedDisplay] = [:]
        for display in active {
            byToken["\(display.key)#\(ordinals[display.runtimeID] ?? 0)"] = display
        }
        return profile.layouts.map { Binding(layout: $0, display: byToken[$0.token]) }
    }

    /// Активные экраны, которых нет в профиле (телевизор, чужой монитор): их не трогаем.
    public static func extras(snapshot: DisplaySnapshot, profile: DisplayProfile) -> [ObservedDisplay] {
        let required = Set(profile.requiredTokens)
        let active = snapshot.active
        let ordinals = Ordinals.assign(active)
        return active.filter { !required.contains("\($0.key)#\(ordinals[$0.runtimeID] ?? 0)") }
    }
}
