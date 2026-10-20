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
public struct LayoutDocument: Codable, Sendable, Equatable {
    public static let currentSchema = 1

    public var schemaVersion: Int
    /// Реестр мест: какой экран какое место занимает. Общий для всех профилей.
    public var assignments: [SlotAssignment]
    public var overrides: [DisplayOverride]
    public var profiles: [DisplayProfile]
    /// Автоприменение. По умолчанию ВЫКЛЮЧЕНО: сначала режим тени (только журнал).
    public var autoApply: Bool

    public init(
        schemaVersion: Int = LayoutDocument.currentSchema,
        assignments: [SlotAssignment] = [],
        overrides: [DisplayOverride] = [],
        profiles: [DisplayProfile] = [],
        autoApply: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.assignments = assignments
        self.overrides = overrides
        self.profiles = profiles
        self.autoApply = autoApply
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
    /// Стабилизатор (M3) по ним решает: применять меньший профиль или ждать большего.
    public static func candidates(snapshot: DisplaySnapshot, document: LayoutDocument) -> (complete: DisplayProfile?, partial: PartialMatch?) {
        let present = Set(DisplaySetFingerprint.tokens(for: snapshot.displays))
        let switchedOff = switchedOffTokens(snapshot)
        var bestComplete: DisplayProfile?
        var bestPartial: (match: PartialMatch, overlap: Int)?

        for profile in document.profiles {
            let required = Set(profile.requiredTokens)
            guard !required.isEmpty else { continue }
            let missing = required.subtracting(present)
            if missing.isEmpty {
                if let current = bestComplete {
                    if (profile.layouts.count, profile.savedAt) > (current.layouts.count, current.savedAt) { bestComplete = profile }
                } else {
                    bestComplete = profile
                }
            } else {
                // Не хватает только экранов, которые система видит, но держит выключенными (закрытая крышка): они не «придут», ждать
                // их нечего, и профиль с ними — не кандидат (для набора с закрытой крышкой нужна своя раскладка).
                if missing.isSubset(of: switchedOff) { continue }
                let overlap = required.count - missing.count
                guard overlap > 0 else { continue }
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

    /// Токены экранов, которые подключены, но выключены: встроенный при закрытой крышке.
    static func switchedOffTokens(_ snapshot: DisplaySnapshot) -> Set<String> {
        let inactive = snapshot.displays.filter { !$0.isActive }
        let ordinals = Ordinals.assign(inactive)
        return Set(inactive.map { "\($0.key)#\(ordinals[$0.runtimeID] ?? 0)" })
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
