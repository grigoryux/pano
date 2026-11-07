import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Второй вход монитора: один монитор подключён к Mac дважды — напрямую (HDMI, USB-C) и ещё раз через DisplayLink. В новом тройном
// мониторе владельца чип DisplayLink ведёт картинку и к правой панели, и ко второму входу средней (замер 07.11.2026: «TriFold-M»
// напрямую, серийный 0, и «TriFold-M    » через DisplayLink, серийный 76). macOS считает второй вход отдельным экраном: невидимый
// рабочий стол, на который уходят окна (04.11 туда ушло 8 окон).
//
// Ошибочная пометка хуже никакой: подозрение строгое (`DuplicateSuspicion`), а в действие его превращает только решение владельца
// (`DuplicateDecision`): «Спрятать» — второй вход становится видеоповтором оригинала насовсем, и после сна PANO прячет его сама в цикле
// применения; «Это другой монитор» — подозрение снимается; «Показать» — повтор снимается. Чистые функции: ни системы, ни часов.
// ═══════════════════════════════════════════════════════════════════════════════

/// Решение владельца о паре «второй вход — оригинал». Хранится в `layouts.json` (схема 2), по одному на второй вход.
public struct DuplicateDecision: Codable, Sendable, Hashable {
    /// Второй вход (через драйвер).
    public var duplicate: DisplayKey
    /// Оригинал (напрямую).
    public var original: DisplayKey
    /// `true` — «Спрятать»: держать второй вход видеоповтором оригинала. `false` — «Это другой монитор» или «Показать».
    public var hide: Bool
    public var decidedAt: Date

    public init(duplicate: DisplayKey, original: DisplayKey, hide: Bool, decidedAt: Date) {
        self.duplicate = duplicate
        self.original = original
        self.hide = hide
        self.decidedAt = decidedAt
    }

    /// Решение о ЭТОЙ паре: совпадают оба ключа.
    func concerns(duplicate: DisplayKey, original: DisplayKey) -> Bool {
        self.duplicate == duplicate && self.original == original
    }
}

/// Подозрение: два экрана рабочего стола — один и тот же монитор.
public struct DuplicateSuspect: Sendable, Hashable {
    /// Второй вход — тот, что через драйвер.
    public var duplicate: ObservedDisplay
    /// Оригинал — тот, что напрямую.
    public var original: ObservedDisplay
    /// Решение владельца об этой паре (совпали оба ключа); nil — ещё не решено.
    public var decision: DuplicateDecision?

    public init(duplicate: ObservedDisplay, original: ObservedDisplay, decision: DuplicateDecision? = nil) {
        self.duplicate = duplicate
        self.original = original
        self.decision = decision
    }

    /// Владелец ещё не решил: пока так, «Запомнить» отказывает (набор запоминается только после решения).
    public var isUndecided: Bool { decision == nil }
}

public enum DuplicateSuspicion {
    /// Кто на кого похож: имя, производитель и модель (серийный номер у второго входа свой).
    private struct Likeness: Hashable {
        var name: String
        var vendor: UInt32
        var model: UInt32
    }

    /// Подозрения среди экранов РАБОЧЕГО СТОЛА — строго: внешние с именем, одинаковые имя, производитель и модель; в группе ровно двое,
    /// один подключён напрямую, другой через драйвер, ключи разные. Любое «неизвестно» в группе — подозрения нет; трое одинаковых — нет
    /// (кто чей второй вход, не понять); другой производитель — другая группа. Решение владельца прикладывается к паре, только если
    /// совпадают ОБА ключа (у пары с другим оригиналом своё решение).
    /// - Parameters:
    ///   - connections: как подключён каждый экран (`DisplayConnections.classify`); нет сведений — «неизвестно».
    ///   - decisions: решения владельца (`LayoutDocument.duplicates`).
    public static func suspects(
        in snapshot: DisplaySnapshot, connections: [UInt32: DisplayConnection], decisions: [DuplicateDecision] = []
    ) -> [DuplicateSuspect] {
        let named = snapshot.active.filter { !$0.evidence.isBuiltin && !$0.evidence.name.isEmpty }
        let groups = Dictionary(grouping: named) {
            Likeness(name: $0.evidence.name, vendor: $0.evidence.vendor, model: $0.evidence.model)
        }
        var result: [DuplicateSuspect] = []
        for members in groups.values where members.count == 2 {
            let kinds = members.map { connections[$0.runtimeID] ?? .unknown }
            guard !kinds.contains(.unknown),
                  let original = members.first(where: { connections[$0.runtimeID] == .direct }),
                  let duplicate = members.first(where: { connections[$0.runtimeID] == .driver }),
                  original.key != duplicate.key else { continue }
            let decision = decisions.last { $0.concerns(duplicate: duplicate.key, original: original.key) }
            result.append(DuplicateSuspect(duplicate: duplicate, original: original, decision: decision))
        }
        return result.sorted { $0.duplicate.runtimeID < $1.duplicate.runtimeID }
    }
}

public enum DuplicateHides {
    /// Что спрятать сейчас: решения «прятать», у которых второй вход и оригинал — каждый ровно один раз — на рабочем столе (второй вход
    /// снова виден: macOS забыла повтор после сна или переподключения). Уже спрятанный (повтор) на рабочем столе не стоит — шага нет.
    /// Подключений координатор не знает: решение владельца принято по строгому подозрению, здесь его только повторяют.
    /// - Parameters:
    ///   - assignments, overrides: реестр мест — для места оригинала в метке шага (`mirror:средняя`).
    public static func pending(
        snapshot: DisplaySnapshot, decisions: [DuplicateDecision], assignments: [SlotAssignment] = [], overrides: [DisplayOverride] = []
    ) -> [MirrorStep] {
        let onDesktop = snapshot.active
        var steps: [MirrorStep] = []
        var resolutions: [Resolution]?
        for decision in decisions where decision.hide {
            let copies = onDesktop.filter { $0.key == decision.duplicate }
            let originals = onDesktop.filter { $0.key == decision.original }
            guard copies.count == 1, originals.count == 1, let copy = copies.first, let original = originals.first,
                  copy.runtimeID != original.runtimeID, !steps.contains(where: { $0.runtimeID == copy.runtimeID }) else { continue }
            let resolved = resolutions ?? IdentityResolver.resolve(snapshot: snapshot, assignments: assignments, overrides: overrides)
            resolutions = resolved
            let slot = resolved.first { $0.runtimeID == original.runtimeID }?.slot
            steps.append(MirrorStep(runtimeID: copy.runtimeID, masterID: original.runtimeID, masterSlot: slot))
        }
        return steps.sorted { $0.runtimeID < $1.runtimeID }
    }

    /// Прятанья, которые можно исполнить по этому снимку и профилю: второй вход и оригинал на рабочем столе, второй вход — не экран
    /// профиля (иначе прятанье сломало бы раскладку). Остальные отбрасываются — так их видят и планировщик, и разница.
    public static func applicable(_ hides: [MirrorStep], snapshot: DisplaySnapshot, profile: DisplayProfile) -> [MirrorStep] {
        guard !hides.isEmpty else { return [] }
        let onDesktop = Set(snapshot.active.map(\.runtimeID))
        let members = Set(ProfileMatcher.bind(snapshot: snapshot, profile: profile).compactMap { $0.display?.runtimeID })
        var seen: Set<UInt32> = []
        return hides.filter { step in
            guard let master = step.masterID, onDesktop.contains(step.runtimeID), onDesktop.contains(master), master != step.runtimeID,
                  !members.contains(step.runtimeID), seen.insert(step.runtimeID).inserted else { return false }
            return true
        }
    }

    /// Второй вход пары спрятан: он видеоповтор оригинала (на рабочем столе) — с ключом второго входа или безымянный (`NSScreen` повтору
    /// имени может не прислать) с тем же паспортом. Поле `hide` решения не важно: это состояние экранов, а не воля владельца.
    public static func isHidden(_ decision: DuplicateDecision, in snapshot: DisplaySnapshot) -> Bool {
        mirror(of: decision, in: snapshot) != nil
    }

    /// Сам повтор второго входа (см. `isHidden`).
    public static func mirror(of decision: DuplicateDecision, in snapshot: DisplaySnapshot) -> ObservedDisplay? {
        let originals = Set(snapshot.active.filter { $0.key == decision.original }.map(\.runtimeID))
        guard !originals.isEmpty else { return nil }
        return snapshot.mirrored.first { mirror in
            guard let master = mirror.mirrorOf, originals.contains(master) else { return false }
            return mirror.key == decision.duplicate || (mirror.evidence.name.isEmpty && mirror.key.sameHardware(as: decision.duplicate))
        }
    }

    /// Второй вход пары — сам по себе на рабочем столе (для «Показать»): с ключом второго входа или безымянный с тем же паспортом.
    public static func isShown(_ decision: DuplicateDecision, in snapshot: DisplaySnapshot) -> Bool {
        snapshot.active.contains {
            $0.key == decision.duplicate || (!$0.evidence.isBuiltin && $0.evidence.name.isEmpty && $0.key.sameHardware(as: decision.duplicate))
        }
    }

    /// Ключи, которые не входят в набор (отпечаток, токены, «чужие»): второй вход с решением «прятать», ПОКА его оригинал на рабочем
    /// столе. macOS вернула его видимым — набор и ключ окон те же, окна возвращаются, пока PANO прячет его снова (иначе неудача повтора
    /// выключала бы возврат окон). Оригинала нет — второй вход не исключается: это уже другой набор.
    public static func excludedKeys(in snapshot: DisplaySnapshot, decisions: [DuplicateDecision]) -> Set<DisplayKey> {
        let onDesktop = Set(snapshot.active.map(\.key))
        return Set(decisions.filter { $0.hide && onDesktop.contains($0.original) }.map(\.duplicate))
    }

    /// Вторые входы с решением «прятать» — без условий: «чужим» (заменой недостающего монитора) такой не бывает никогда, даже пока
    /// оригинала ещё нет (после сна DisplayLink поднимается раньше панели напрямую).
    public static func rememberedKeys(_ decisions: [DuplicateDecision]) -> Set<DisplayKey> {
        Set(decisions.filter(\.hide).map(\.duplicate))
    }

    /// Сколько вторых входов с решением «прятать» сейчас спрятано (для журнала).
    public static func hiddenCount(in snapshot: DisplaySnapshot, decisions: [DuplicateDecision]) -> Int {
        decisions.filter { $0.hide && isHidden($0, in: snapshot) }.count
    }
}
