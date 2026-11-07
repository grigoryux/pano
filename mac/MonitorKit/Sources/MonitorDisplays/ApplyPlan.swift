import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// План применения раскладки. Строится чистой функцией (`ApplyPlanner`) и выполняется портом `LayoutApplier`.
// Здесь только значения: ничего не касается системы.
// ═══════════════════════════════════════════════════════════════════════════════

/// Как записать конфигурацию экранов в систему.
public enum ApplyOption: String, Sendable, Equatable {
    /// До выхода из системы: после выхода возвращается прежняя сохранённая в системе раскладка.
    case forSession
    /// Запись в системное хранилище раскладок (то же, что делают «Системные настройки → Мониторы»): система сама
    /// потом подтверждает нашу раскладку. Только для полного набора с однозначным опознанием.
    case permanently
}

public struct ModeStep: Sendable, Equatable {
    public var runtimeID: UInt32
    public var slot: SlotID
    public var from: ModeSpec
    public var to: ModeSpec
    /// Нужного режима у экрана нет, взят ближайший.
    public var substituted: Bool
}

public struct OriginStep: Sendable, Equatable {
    public var runtimeID: UInt32
    /// nil — экран не из профиля (телевизор).
    public var slot: SlotID?
    public var from: CGPoint
    public var to: CGPoint
}

/// Видеоповтор: экран начинает повторять картинку другого (второй вход монитора прячется, `Duplicates.swift`) или перестаёт («Показать»).
public struct MirrorStep: Sendable, Equatable, Hashable {
    /// Экран, который начинает или перестаёт повторять другой: второй вход.
    public var runtimeID: UInt32
    /// Чью картинку повторять — оригинал. nil — снять повтор: экран снова сам по себе.
    public var masterID: UInt32?
    /// Место оригинала: метка шага в журнале и словах отказа (`mirror:средняя`); nil — места нет.
    public var masterSlot: SlotID?

    public init(runtimeID: UInt32, masterID: UInt32?, masterSlot: SlotID?) {
        self.runtimeID = runtimeID
        self.masterID = masterID
        self.masterSlot = masterSlot
    }

    /// Метка шага: `mirror:<место оригинала>`, без места — `mirror:#<номер второго входа>`.
    public var label: String { "mirror:\(masterSlot?.rawValue ?? "#\(runtimeID)")" }
}

public struct ApplyPlan: Sendable, Equatable {
    public var profileID: UUID
    public var fingerprint: String
    public var modeSteps: [ModeStep]
    /// Положения у ВСЕХ активных экранов, а не только у сдвигаемых: система молча двигает любой экран, чьё положение
    /// не названо, и закрывает зазоры. Второй вход, который прячется (`mirrorSteps`), не назван: у повтора своего положения нет.
    public var originSteps: [OriginStep]
    /// Экраны не из профиля, которые пришлось переставить, чтобы не мешали.
    public var parkedExtras: [UInt32]
    public var option: ApplyOption
    /// Все экраны профиля на месте.
    public var isComplete: Bool
    /// Видеоповторы — первыми в транзакции: спрятать второй вход (решение владельца) или снять повтор.
    public var mirrorSteps: [MirrorStep] = []

    public var changesAnything: Bool {
        !modeSteps.isEmpty || originSteps.contains { $0.from != $0.to } || !mirrorSteps.isEmpty
    }
}

public enum ApplyFailure: Error, Sendable, Equatable {
    /// Условие не выполнено: нет профиля, не хватает экранов, файл только для чтения.
    case precondition(String)
    /// Итоговая расстановка недопустима: зазор, перекрытие, нет экрана в (0, 0).
    case planInvalid(String)
    /// У экрана нет нужного режима и подходящей замены.
    case modeUnavailable(slot: SlotID, wanted: ModeSpec)
    /// Система вернула ошибку на таком-то шаге.
    case cg(step: String, code: Int32)
    /// После применения получилось не то, что ждали.
    case mismatch(String)
    /// macOS вернула своё после нашего применения (после одного повтора).
    case overriddenByMacOS
    /// Слишком много применений за короткое время.
    case rateLimited
}

/// Применяет план к системе. Настоящий — `DisplayLayoutApplier` поверх `DisplayConfigAPI` (CoreGraphics,
/// MonitorMac/Displays/); в тестах — подставной мир.
public protocol LayoutApplier: Sendable {
    func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure>
}

/// Какие режимы есть у экрана (для подбора режима из профиля и для выбора разрешения владельцем). Только чтение.
public protocol ModeCatalog: Sendable {
    func modes(for runtimeID: UInt32) async -> [ModeSpec]
    /// Те же режимы с пометками системы («по умолчанию», «родной»): из них строятся варианты разрешения (`ModeChoices`).
    func catalog(for runtimeID: UInt32) async -> [CatalogMode]
}

extension ModeCatalog {
    /// Каталог без пометок системы: «по умолчанию» тогда выбирается по размеру (`ModeChoices`).
    public func catalog(for runtimeID: UInt32) async -> [CatalogMode] {
        await modes(for: runtimeID).map { CatalogMode(spec: $0) }
    }
}

// MARK: - Допустимость расстановки

public enum Arrangement {
    /// Проверяет итоговую расстановку. nil — допустима. Правила системы: ровно один экран в (0, 0) (он главный),
    /// экраны не перекрываются, и все связаны общими краями (между экранами нет зазоров).
    public static func validate(_ rects: [UInt32: CGRect]) -> String? {
        guard !rects.isEmpty else { return "нет экранов" }
        let atOrigin = rects.filter { $0.value.origin == .zero }
        guard atOrigin.count == 1 else { return "ровно один экран должен стоять в (0, 0), а их \(atOrigin.count)" }
        let ids = rects.keys.sorted()
        for (index, first) in ids.enumerated() {
            for second in ids[(index + 1)...] {
                let overlap = rects[first]!.intersection(rects[second]!)
                if !overlap.isNull, overlap.width > 0, overlap.height > 0 {
                    return "экраны #\(first) и #\(second) перекрываются"
                }
            }
        }
        var reached: Set<UInt32> = [atOrigin.keys.first!]
        var frontier = [atOrigin.keys.first!]
        while let current = frontier.popLast() {
            for other in ids where !reached.contains(other) && touch(rects[current]!, rects[other]!) {
                reached.insert(other)
                frontier.append(other)
            }
        }
        if reached.count != ids.count {
            let lost = ids.filter { !reached.contains($0) }.map { "#\($0)" }.joined(separator: ", ")
            return "нет общего края с остальными: \(lost)"
        }
        return nil
    }

    /// Экраны касаются краями (с общим отрезком ненулевой длины).
    static func touch(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let sideBySide = (a.maxX == b.minX || b.maxX == a.minX) && overlapY > 0
        let stacked = (a.maxY == b.minY || b.maxY == a.minY) && overlapX > 0
        return sideBySide || stacked
    }
}

// MARK: - Для журнала

/// Отказ применения в виде коротких меток для журнала: вид (`cg`, `mismatch`, …) и при нужде шаг, код, место, причина. Описание
/// значения Swift (`cg(step: "origin:левая", code: 1001)`) в журнале не годится: окно переводит журнал на русский по меткам.
/// В полях — только места экранов, числа и русские пояснения слоя; имён приложений и заголовков окон здесь нет.
enum ApplyFailureLog {
    static func fields(_ failure: ApplyFailure) -> [String: LogValue] {
        switch failure {
        case .precondition(let message):
            ["failure": .string("precondition"), "reason": .string(message)]
        case .planInvalid(let message):
            ["failure": .string("plan_invalid"), "reason": .string(message)]
        case .modeUnavailable(let slot, let wanted):
            ["failure": .string("mode_unavailable"), "slots": .string(slot.rawValue), "mode": .string("\(wanted.width)×\(wanted.height)")]
        case .cg(let step, let code):
            ["failure": .string("cg"), "step": .string(step), "code": .int(Int(code))]
        case .mismatch(let message):
            ["failure": .string("mismatch"), "reason": .string(message)]
        case .overriddenByMacOS:
            ["failure": .string("overridden_by_macos")]
        case .rateLimited:
            ["failure": .string("rate_limited")]
        }
    }
}
