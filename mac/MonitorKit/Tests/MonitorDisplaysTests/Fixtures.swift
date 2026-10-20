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

    /// Профиль, снятый с полного набора.
    static func profile(from snapshot: DisplaySnapshot = good(), name: String = "Дом", savedAt: Date = Date(timeIntervalSince1970: 1_760_000_000)) -> DisplayProfile {
        let active = snapshot.active
        let ordinals = Ordinals.assign(active)
        let resolutions = IdentityResolver.resolve(displays: active, assignments: slots)
        let layouts = zip(active, resolutions).map { display, resolution in
            SlotLayout(
                slot: resolution.slot ?? "?", key: display.key, ordinal: ordinals[display.runtimeID] ?? 0,
                origin: display.bounds.origin, mode: display.mode, isMain: display.runtimeID == snapshot.mainID)
        }
        return DisplayProfile(name: name, fingerprint: DisplaySetFingerprint.make(for: active), layouts: layouts, savedAt: savedAt)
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
