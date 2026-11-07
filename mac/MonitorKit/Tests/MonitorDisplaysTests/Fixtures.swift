import CoreGraphics
import Foundation
import MonitorCore
@testable import MonitorDisplays

/// Данные из замеров 19.10.2026 на MacBook Pro M2 Max: встроенный экран и три панели TriFold. Левая и средняя —
/// напрямую по USB-C, правая — через DisplayLink. У всех трёх панелей одинаковые производитель (BOE, 0x9E5) и модель
/// (0x1D34); серийные номера 3, 3 и 156; различает их только имя из паспорта.
enum Fixture {
    static let builtinEvidence = DisplayEvidence(
        name: "Built-in Retina Display", vendor: 0x610, model: 0xA051, serial: 4_251_086_178, unit: 0, isBuiltin: true)

    static func builtin(id: UInt32 = 1, active: Bool = true) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id, evidence: builtinEvidence, isActive: active,
            bounds: CGRect(x: 0, y: 0, width: 2056, height: 1329),
            mode: ModeSpec(width: 2056, height: 1329, pixelWidth: 4112, pixelHeight: 2658, hz: 120))
    }

    static func panelMode(_ width: Int, _ height: Int) -> ModeSpec {
        ModeSpec(width: width, height: height, pixelWidth: width, pixelHeight: height, hz: 60)
    }

    static func left(id: UInt32 = 2, origin: CGPoint = CGPoint(x: -2048, y: -1280), mode: ModeSpec? = nil) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-L", vendor: 0x9E5, model: 0x1D34, serial: 3, unit: 1, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: origin, size: CGSize(width: 2048, height: 1280)),
            mode: mode ?? panelMode(2048, 1280))
    }

    static func middle(id: UInt32 = 4, origin: CGPoint = CGPoint(x: 0, y: -1280)) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-M", vendor: 0x9E5, model: 0x1D34, serial: 3, unit: 3, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: origin, size: CGSize(width: 2048, height: 1280)),
            mode: panelMode(2048, 1280))
    }

    /// Имя приходит с хвостом из четырёх пробелов, как отдаёт система.
    static func right(id: UInt32 = 10, origin: CGPoint = CGPoint(x: 2056, y: -1421)) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-R    ", vendor: 0x9E5, model: 0x1D34, serial: 156, unit: 5, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: origin, size: CGSize(width: 2560, height: 1600)),
            mode: panelMode(2560, 1600))
    }

    /// Чужой монитор (телевизор по HDMI).
    static func television(id: UInt32 = 30) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "LG TV", vendor: 0x1E6D, model: 0x5B11, serial: 1, unit: 7, isBuiltin: false),
            isActive: true,
            bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080),
            mode: ModeSpec(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, hz: 30))
    }

    /// Полный набор: ноутбук и три панели, расставленные так, как владелец поставил их в 15:30.
    static func good(rightID: UInt32 = 10, capturedAt: Date = Date(timeIntervalSince1970: 1_760_000_000)) -> DisplaySnapshot {
        DisplaySnapshot(
            capturedAt: capturedAt,
            displays: [builtin(), left(), middle(), right(id: rightID)],
            mainID: 1)
    }

    /// Двое НАСТОЯЩИХ близнецов: одно имя, один паспорт, различает только номер блока.
    static func twin(id: UInt32, unit: UInt32, origin: CGPoint) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "Dell U2723QE", vendor: 0x10AC, model: 0xA0E7, serial: 77, unit: unit, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: origin, size: CGSize(width: 2560, height: 1440)),
            mode: panelMode(2560, 1440))
    }

    static let slots: [SlotAssignment] = [
        SlotAssignment(slot: "ноутбук", key: DisplayKey(builtinEvidence), ordinal: 0),
        SlotAssignment(slot: "левая", key: DisplayKey(left().evidence), ordinal: 0),
        SlotAssignment(slot: "средняя", key: DisplayKey(middle().evidence), ordinal: 0),
        SlotAssignment(slot: "правая", key: DisplayKey(right().evidence), ordinal: 0),
    ]

    /// Профиль, снятый с полного набора (места — по реестру `assignments`).
    static func profile(
        from snapshot: DisplaySnapshot = good(), name: String = "Дом", savedAt: Date = Date(timeIntervalSince1970: 1_760_000_000),
        assignments: [SlotAssignment] = slots
    ) -> DisplayProfile {
        let active = snapshot.active
        let ordinals = Ordinals.assign(active)
        let resolutions = IdentityResolver.resolve(displays: active, assignments: assignments)
        let layouts = zip(active, resolutions).map { display, resolution in
            SlotLayout(
                slot: resolution.slot ?? "?", key: display.key, ordinal: ordinals[display.runtimeID] ?? 0,
                origin: display.bounds.origin, mode: display.mode, isMain: display.runtimeID == snapshot.mainID)
        }
        return DisplayProfile(name: name, fingerprint: DisplaySetFingerprint.make(for: active), layouts: layouts, savedAt: savedAt)
    }

    /// Средняя пришла с запасным паспортом без имени (замер 24.10.2026: «RGT», 2013, только 1920×1080).
    static func unnamed(id: UInt32 = 40) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "", vendor: 0x48F4, model: 0x2013, serial: 0, unit: 9, isBuiltin: false),
            isActive: true,
            bounds: CGRect(x: 0, y: -1080, width: 1920, height: 1080),
            mode: panelMode(1920, 1080))
    }
}

// MARK: - Новый тройной монитор (07.11.2026)

/// Новый тройной монитор владельца (замер 07.11.2026, только чтение): имена панелей прежние, производитель другой (25684 против
/// 2533), модель та же (7476). Левая и средняя — напрямую (серийный 0), правая — через DisplayLink (116). Ещё один «TriFold-M» через
/// DisplayLink (серийный 76, 1280×720 чёткий, в (-4152, -2160)) — невидимый второй вход средней панели: левую он касается только углом.
extension Fixture {
    static let newVendor: UInt32 = 25684
    static let newModel: UInt32 = 7476

    static func newPanel(id: UInt32, name: String, serial: UInt32, unit: UInt32, origin: CGPoint) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: name, vendor: newVendor, model: newModel, serial: serial, unit: unit, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: origin, size: CGSize(width: 2560, height: 1440)),
            mode: panelMode(2560, 1440))
    }

    static func newLeft(id: UInt32 = 3) -> ObservedDisplay {
        newPanel(id: id, name: "TriFold-L", serial: 0, unit: 1, origin: CGPoint(x: -2872, y: -1440))
    }

    static func newMiddle(id: UInt32 = 2) -> ObservedDisplay {
        newPanel(id: id, name: "TriFold-M", serial: 0, unit: 3, origin: CGPoint(x: -312, y: -1440))
    }

    static func newRight(id: UInt32 = 6) -> ObservedDisplay {
        newPanel(id: id, name: "TriFold-R    ", serial: 116, unit: 4, origin: CGPoint(x: 2248, y: -1440))
    }

    /// Второй вход средней через DisplayLink. Номер блока у него МЕНЬШЕ, чем у настоящей средней: порядок по блокам отдал бы ему её место.
    /// `mirrorOf` — он видеоповтор этого экрана (после «Спрятать»): стоит там же, где оригинал, а имени `NSScreen` может не прислать.
    static func phantom(id: UInt32 = 5, mirrorOf: UInt32? = nil, named: Bool = true) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(
                name: named ? "TriFold-M    " : "", vendor: newVendor, model: newModel, serial: 76, unit: 2, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: mirrorOf == nil ? CGPoint(x: -4152, y: -2160) : CGPoint(x: -312, y: -1440), size: CGSize(width: 1280, height: 720)),
            mode: ModeSpec(width: 1280, height: 720, pixelWidth: 2560, pixelHeight: 1440, hz: 60),
            mirrorOf: mirrorOf)
    }

    /// Пять экранов владельца на 07.11.2026 (второй вход виден); `phantomMirrorOf` — второй вход спрятан повтором этого экрана.
    static func newTriple(phantomMirrorOf: UInt32? = nil, phantomNamed: Bool = true) -> [ObservedDisplay] {
        [builtin(), newMiddle(), newLeft(), phantom(mirrorOf: phantomMirrorOf, named: phantomNamed), newRight()]
    }

    static func newTripleSnapshot(phantomMirrorOf: UInt32? = nil, phantomNamed: Bool = true) -> DisplaySnapshot {
        DisplaySnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_760_000_000),
            displays: newTriple(phantomMirrorOf: phantomMirrorOf, phantomNamed: phantomNamed), mainID: 1)
    }

    /// Видеовыходы Mac при новом тройном: два выхода с паспортом левой и средней (серийный 0); у DisplayLink своих выходов нет.
    static let newTripleOutputs = [
        NativeOutput(vendor: UInt64(newVendor), model: UInt64(newModel), serial: 0),
        NativeOutput(vendor: UInt64(newVendor), model: UInt64(newModel), serial: 0),
    ]

    /// Реестр мест после «Запомнить» на новом тройном поверх прежнего: прежние записи как были, новые — те же места по именам.
    static let sharedSlots: [SlotAssignment] = slots + [
        SlotAssignment(slot: "средняя", key: newMiddle().key, ordinal: 0),
        SlotAssignment(slot: "левая", key: newLeft().key, ordinal: 0),
        SlotAssignment(slot: "средняя 2", key: phantom().key, ordinal: 0),
        SlotAssignment(slot: "правая", key: newRight().key, ordinal: 0),
    ]

    /// Реестр мест нового тройного после «Спрятать» и «Запомнить»: ноутбук и три панели, у второго входа места нет.
    static let newSlots: [SlotAssignment] = [
        SlotAssignment(slot: "ноутбук", key: DisplayKey(builtinEvidence), ordinal: 0),
        SlotAssignment(slot: "левая", key: newLeft().key, ordinal: 0),
        SlotAssignment(slot: "средняя", key: newMiddle().key, ordinal: 0),
        SlotAssignment(slot: "правая", key: newRight().key, ordinal: 0),
    ]

    /// Раскладка нового тройного, запомненная после «Спрятать»: четыре экрана рабочего стола, второй вход — повтор средней.
    static func newProfile() -> DisplayProfile {
        profile(from: newTripleSnapshot(phantomMirrorOf: newMiddle().runtimeID, phantomNamed: false), name: "Новый", assignments: newSlots)
    }

    /// Решение владельца «Спрятать»: второй вход (серийный 76) — повтор настоящей средней (серийный 0).
    static func hidePhantom(_ hide: Bool = true) -> DuplicateDecision {
        DuplicateDecision(duplicate: phantom().key, original: newMiddle().key, hide: hide, decidedAt: Date(timeIntervalSince1970: 1_760_000_000))
    }

    /// Шаг повтора, которым PANO прячет второй вход (номер 5) за настоящую среднюю (номер 2).
    static let hideStep = MirrorStep(runtimeID: 5, masterID: 2, masterSlot: "средняя")
}

extension ObservedDisplay {
    /// Тот же экран, ставший видеоповтором `master` (стоит там же, где оригинал); `named: false` — `NSScreen` не прислал ему имени.
    func mirroring(_ master: ObservedDisplay, named: Bool = true) -> ObservedDisplay {
        var copy = self
        copy.mirrorOf = master.runtimeID
        copy.bounds.origin = master.bounds.origin
        if !named { copy.evidence.name = "" }
        return copy
    }
}

/// Временная папка на один тест; убирается сама.
final class TempDirectory: @unchecked Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "monitor-displays-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appending(path: name)
    }
}
