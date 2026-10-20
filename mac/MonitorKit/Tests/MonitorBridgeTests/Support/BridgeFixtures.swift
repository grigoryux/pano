import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import Synchronization

/// Массив под замком в виде класса: `Mutex` нельзя копировать, а в замыкание нужна ссылка.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { mutex.withLock { body(&$0) } }
}

/// Временная папка на один тест; убирается сама.
final class TempDir: @unchecked Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "monitor-bridge-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appending(path: name) }
}

/// Данные из замеров 19.10.2026: встроенный экран и три панели TriFold (левая и средняя — напрямую, правая — через DisplayLink;
/// у всех трёх одинаковые производитель и модель, различает только имя из паспорта).
enum Screens {
    static func builtin(id: UInt32 = 1, active: Bool = true) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "Built-in Retina Display", vendor: 0x610, model: 0xA051, serial: 4_251_086_178, unit: 0, isBuiltin: true),
            isActive: active,
            bounds: CGRect(x: 0, y: 0, width: 2056, height: 1329),
            mode: ModeSpec(width: 2056, height: 1329, pixelWidth: 4112, pixelHeight: 2658, hz: 120))
    }

    static func panelMode(_ width: Int, _ height: Int) -> ModeSpec {
        ModeSpec(width: width, height: height, pixelWidth: width, pixelHeight: height, hz: 60)
    }

    static func left(id: UInt32 = 2, origin: CGPoint = CGPoint(x: -2048, y: -1280)) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-L", vendor: 0x9E5, model: 0x1D34, serial: 3, unit: 1, isBuiltin: false),
            isActive: true, bounds: CGRect(origin: origin, size: CGSize(width: 2048, height: 1280)), mode: panelMode(2048, 1280))
    }

    static func middle(id: UInt32 = 4, origin: CGPoint = CGPoint(x: 0, y: -1280)) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-M", vendor: 0x9E5, model: 0x1D34, serial: 3, unit: 3, isBuiltin: false),
            isActive: true, bounds: CGRect(origin: origin, size: CGSize(width: 2048, height: 1280)), mode: panelMode(2048, 1280))
    }

    /// Имя приходит с хвостом из четырёх пробелов, как отдаёт система.
    static func right(id: UInt32 = 10, origin: CGPoint = CGPoint(x: 2056, y: -1421)) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "TriFold-R    ", vendor: 0x9E5, model: 0x1D34, serial: 156, unit: 5, isBuiltin: false),
            isActive: true, bounds: CGRect(origin: origin, size: CGSize(width: 2560, height: 1600)), mode: panelMode(2560, 1600))
    }

    /// Чужой монитор (телевизор по HDMI).
    static func television(id: UInt32 = 30) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "LG TV", vendor: 0x1E6D, model: 0x5B11, serial: 1, unit: 7, isBuiltin: false),
            isActive: true, bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080), mode: panelMode(1920, 1080))
    }

    /// Экран, имя которого система ещё не прислала (пустое имя).
    static func unnamed(id: UInt32 = 40) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: "", vendor: 0x1E6D, model: 0x5B11, serial: 1, unit: 9, isBuiltin: false),
            isActive: true, bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080), mode: panelMode(1920, 1080))
    }

    static func good() -> [ObservedDisplay] { [builtin(), left(), middle(), right()] }

    /// Как macOS расставила после пробуждения: левая и средняя поменялись местами.
    static func swapped() -> [ObservedDisplay] {
        [builtin(), left(origin: CGPoint(x: 8, y: -1280)), middle(origin: CGPoint(x: -2040, y: -1280)), right()]
    }

    static func snapshot(_ displays: [ObservedDisplay], main: UInt32? = 1) -> DisplaySnapshot {
        DisplaySnapshot(capturedAt: Date(timeIntervalSince1970: 1_760_000_000), displays: displays, mainID: main)
    }
}

extension ObservedDisplay {
    func movedTo(_ origin: CGPoint) -> ObservedDisplay {
        var copy = self
        copy.bounds.origin = origin
        return copy
    }
}
