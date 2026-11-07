import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Что программа знает об экране: режим, паспорт (кто это), снимок набора экранов. Чистые значения без обращений
// к системе: настоящие экраны читает `LiveDisplayProbe` (MonitorMac), а всё остальное работает на этих типах.
// ═══════════════════════════════════════════════════════════════════════════════

/// Режим экрана. Логическое разрешение (в точках) и физическое (в пикселях) вместе: у Retina они различаются.
public struct ModeSpec: Codable, Sendable, Hashable {
    public var width: Int
    public var height: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Частота, Гц. 0 — система её не сообщает (так отвечают некоторые виртуальные экраны); подставлять нельзя.
    public var hz: Double

    public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, hz: Double) {
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hz = hz
    }

    /// Режим «Retina»: пикселей больше, чем точек.
    public var isHiDPI: Bool { pixelWidth > width }

    /// Тот же режим с допуском по частоте. Если одна из частот неизвестна (0), по частоте не сравниваем.
    public func isClose(to other: ModeSpec, hzTolerance: Double = 0.5) -> Bool {
        guard width == other.width, height == other.height, pixelWidth == other.pixelWidth, pixelHeight == other.pixelHeight else {
            return false
        }
        if hz == 0 || other.hz == 0 { return true }
        return abs(hz - other.hz) <= hzTolerance
    }
}

/// Паспорт экрана: то, что экран сообщает о себе сам. Имя берётся из паспорта монитора (EDID).
public struct DisplayEvidence: Codable, Sendable, Hashable {
    /// Имя без пробелов по краям (у `TriFold-R` из паспорта приходит хвост из четырёх пробелов).
    /// У встроенного экрана пусто: его системное имя зависит от языка и ничего не опознаёт.
    public var name: String
    public var vendor: UInt32
    public var model: UInt32
    public var serial: UInt32
    /// Номер блока в системе (`CGDisplayUnitNumber`): у близнецов — единственное, что их различает.
    public var unit: UInt32
    public var isBuiltin: Bool
    /// Физические размеры в миллиметрах, если система их знает. В ключ не входят: у виртуальных экранов это догадка.
    public var physicalSizeMM: CGSize?
    /// UUID экрана в системе. Подсказка: система выдаёт его по порту и памяти, меняется при смене порта.
    public var systemUUID: String?

    public init(
        name: String,
        vendor: UInt32,
        model: UInt32,
        serial: UInt32,
        unit: UInt32,
        isBuiltin: Bool,
        physicalSizeMM: CGSize? = nil,
        systemUUID: String? = nil
    ) {
        self.name = isBuiltin ? "" : Self.normalized(name)
        self.vendor = vendor
        self.model = model
        self.serial = serial
        self.unit = unit
        self.isBuiltin = isBuiltin
        self.physicalSizeMM = physicalSizeMM
        self.systemUUID = systemUUID
    }

    /// Убирает пробелы, переводы строк и нулевые символы по краям.
    public static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0}")))
    }
}

/// Экран, как его увидела проба в этот момент.
public struct ObservedDisplay: Sendable, Hashable {
    /// `CGDirectDisplayID` на сейчас. У панели DisplayLink меняется при каждом переподключении: ключом быть не может.
    public var runtimeID: UInt32
    public var evidence: DisplayEvidence
    /// Экран включён (система его рисует). Встроенный при закрытой крышке — нет.
    public var isActive: Bool
    /// Экран повторяет картинку другого (видеоповтор): номер экрана-оригинала (`CGDisplayMirrorsDisplay`); `nil` — сам по себе.
    /// Программный повтор (DisplayLink) система держит включённым, но своего места на рабочем столе у него нет, а имени от `NSScreen`
    /// может не прийти вовсе.
    public var mirrorOf: UInt32?
    /// Границы в общем пространстве точек (начало — левый верхний угол главного экрана, Y вниз).
    public var bounds: CGRect
    public var mode: ModeSpec

    public init(runtimeID: UInt32, evidence: DisplayEvidence, isActive: Bool, bounds: CGRect, mode: ModeSpec, mirrorOf: UInt32? = nil) {
        self.runtimeID = runtimeID
        self.evidence = evidence
        self.isActive = isActive
        self.mirrorOf = mirrorOf
        self.bounds = bounds
        self.mode = mode
    }

    public var key: DisplayKey { DisplayKey(evidence) }

    /// Экран на рабочем столе: включён и не повторяет другой. Только такие экраны составляют «набор» и стоят в раскладке.
    public var isOnDesktop: Bool { isActive && mirrorOf == nil }
}

/// Все экраны, которые система видела в момент пробы.
public struct DisplaySnapshot: Sendable, Hashable {
    public var capturedAt: Date
    public var displays: [ObservedDisplay]
    /// Главный экран (с меню и Dock) на момент пробы.
    public var mainID: UInt32?

    public init(capturedAt: Date, displays: [ObservedDisplay], mainID: UInt32? = nil) {
        self.capturedAt = capturedAt
        self.displays = displays
        self.mainID = mainID
    }

    /// Экраны рабочего стола (включены и не повторяют другой): именно они составляют «набор».
    public var active: [ObservedDisplay] { displays.filter(\.isOnDesktop) }

    /// Видеоповторы: подключены, но картинку берут у другого экрана. Ни в набор, ни в раскладку не входят.
    public var mirrored: [ObservedDisplay] { displays.filter { $0.mirrorOf != nil } }

    /// Подпись состояния: номера, активность, повтор, имена, режимы и положения. Одинаковая подпись два раза подряд = ничего не менялось.
    public var signature: String {
        displays
            .sorted { $0.runtimeID < $1.runtimeID }
            .map { display in
                let b = display.bounds
                let m = display.mode
                // Имя входит в подпись: имя монитора из NSScreen может прийти позже границ, и его появление — тоже перемена. Повтор — тоже:
                // экран стал видеоповтором (или перестал) — набор другой, даже если границы те же.
                return "\(display.runtimeID):\(display.isActive ? 1 : 0):m\(display.mirrorOf ?? 0):\(display.evidence.name):\(Int(b.origin.x)),\(Int(b.origin.y)),\(Int(b.width))x\(Int(b.height)):\(m.pixelWidth)x\(m.pixelHeight)@\(m.hz)"
            }
            .joined(separator: ";") + "|main=\(mainID.map(String.init) ?? "-")"
    }
}

/// Источник снимков экранов. Настоящий — `LiveDisplayProbe` (MonitorMac); в тестах — подставной.
public protocol DisplayProbe: Sendable {
    func snapshot() async -> DisplaySnapshot
}
