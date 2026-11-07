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

    // MARK: Новый тройной монитор (07.11.2026)

    /// Новый тройной монитор владельца (замер 07.11.2026): имена панелей прежние, производитель другой (25684), модель та же (7476).
    /// Левая и средняя — напрямую (серийный 0), правая — через DisplayLink (116); второй «TriFold-M» через DisplayLink (76) — невидимый
    /// второй вход средней, в (-4152, -2160), касается левой только углом.
    static func newPanel(id: UInt32, name: String, serial: UInt32, unit: UInt32, origin: CGPoint) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(name: name, vendor: 25684, model: 7476, serial: serial, unit: unit, isBuiltin: false),
            isActive: true, bounds: CGRect(origin: origin, size: CGSize(width: 2560, height: 1440)), mode: panelMode(2560, 1440))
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

    /// Второй вход средней (номер блока меньше, чем у настоящей средней). `mirrorOf` — спрятан повтором этого экрана: стоит там же,
    /// где средняя, имени от `NSScreen` нет.
    static func phantom(id: UInt32 = 5, mirrorOf: UInt32? = nil) -> ObservedDisplay {
        ObservedDisplay(
            runtimeID: id,
            evidence: DisplayEvidence(
                name: mirrorOf == nil ? "TriFold-M    " : "", vendor: 25684, model: 7476, serial: 76, unit: 2, isBuiltin: false),
            isActive: true,
            bounds: CGRect(origin: mirrorOf == nil ? CGPoint(x: -4152, y: -2160) : CGPoint(x: -312, y: -1440), size: CGSize(width: 1280, height: 720)),
            mode: ModeSpec(width: 1280, height: 720, pixelWidth: 2560, pixelHeight: 1440, hz: 60),
            mirrorOf: mirrorOf)
    }

    /// Пять экранов владельца на 07.11.2026; `phantomMirrorOf` — второй вход спрятан повтором этого экрана.
    static func newTriple(phantomMirrorOf: UInt32? = nil) -> [ObservedDisplay] {
        [builtin(), newMiddle(), newLeft(), phantom(mirrorOf: phantomMirrorOf), newRight()]
    }

    /// Видеовыходы Mac при новом тройном: два с паспортом левой и средней (серийный 0); у DisplayLink своих выходов нет.
    static let newTripleOutputs = [NativeOutput(vendor: 25684, model: 7476, serial: 0), NativeOutput(vendor: 25684, model: 7476, serial: 0)]
}

extension ObservedDisplay {
    func movedTo(_ origin: CGPoint) -> ObservedDisplay {
        var copy = self
        copy.bounds.origin = origin
        return copy
    }
}
