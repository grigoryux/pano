import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Как экран подключён к Mac — напрямую или через драйвер. У экрана, подключённого напрямую (USB-C, HDMI), есть свой видеовыход
// Mac: система держит на этом выходе запись с паспортом экрана (производитель, модель, серийный номер) и пометкой «внешний».
// Экран, который показывает программа-драйвер (DisplayLink: картинка сжимается и идёт по USB; а также AirPlay и Sidecar), своего
// видеовыхода не имеет. Замер 21.10.2026 на Mac владельца: у TriFold-L и TriFold-M запись выхода есть, у TriFold-R (DisplayLink) —
// нет, и серийный номер у неё другой (156 против 3).
//
// Чистая функция: видеовыходы ей передают (живое чтение — `LiveConnectionProbe` в MonitorMac, только чтение реестра устройств).
// Ошибочная пометка «через драйвер» хуже никакой: всё, что не сходится, — «неизвестно».
// ═══════════════════════════════════════════════════════════════════════════════

/// Внешний видеовыход Mac, к которому подключён экран, с паспортом этого экрана.
public struct NativeOutput: Sendable, Hashable {
    public var vendor: UInt64
    public var model: UInt64
    /// Серийный номер из паспорта; `nil` — паспорт его не сообщает (тогда сравнивается с нулём, как его отдаёт CoreGraphics).
    public var serial: UInt64?

    public init(vendor: UInt64, model: UInt64, serial: UInt64?) {
        self.vendor = vendor
        self.model = model
        self.serial = serial
    }
}

/// Как подключён экран.
public enum DisplayConnection: Sendable, Equatable {
    /// Свой видеовыход Mac (встроенный, USB-C, HDMI).
    case direct
    /// Через программу-драйвер: своего видеовыхода нет (DisplayLink, AirPlay, Sidecar).
    case driver
    /// Сказать нельзя: видеовыходы не прочитаны или числа не сходятся.
    case unknown
}

/// Драйвер DisplayLink на этом Mac.
public struct DriverStatus: Sendable, Equatable {
    /// DisplayLink Manager установлен.
    public var installed: Bool
    /// Он запущен: без него экраны DisplayLink не появляются вовсе.
    public var running: Bool
    /// Его USB-адаптер подключён к Mac.
    public var adapterConnected: Bool

    public init(installed: Bool, running: Bool, adapterConnected: Bool) {
        self.installed = installed
        self.running = running
        self.adapterConnected = adapterConnected
    }

    public static let absent = DriverStatus(installed: false, running: false, adapterConnected: false)
}

/// Чтение подключений экранов и состояния драйвера DisplayLink (только чтение) и запуск драйвера по нажатию владельца.
public protocol DisplayConnectionProbing: Sendable {
    /// Внешние видеовыходы Mac, к которым подключены экраны; `nil` — прочитать не удалось (тогда о подключении ничего не утверждаем).
    func nativeOutputs() async -> [NativeOutput]?
    func driverStatus() async -> DriverStatus
    /// Запустить DisplayLink Manager, не забирая фокус. `false` — его нет или он не запустился.
    func startDriver() async -> Bool
}

public enum DisplayConnections {
    /// Паспорт экрана для сверки с видеовыходами: производитель, модель, серийный номер (нет номера — ноль, как у CoreGraphics).
    private struct Passport: Hashable {
        var vendor: UInt64
        var model: UInt64
        var serial: UInt64
    }

    /// Подключение каждого активного экрана (ключ — `runtimeID`). Встроенный — всегда напрямую. Внешние сверяются с видеовыходами по
    /// паспорту: у паспорта выходов не меньше, чем экранов, — напрямую. «Через драйвер» — только когда сходится всё: у таких экранов
    /// выходов с их паспортом нет вовсе, каждый выход нашёл свой экран, близнецов, деливших выходы, нет, и экранов без выхода ровно
    /// столько, на сколько внешних экранов больше, чем выходов. Иначе — «неизвестно»: у экрана напрямую паспорт на выходе бывает
    /// записан иначе, а кто из близнецов через драйвер, не понять. Видеовыходы не прочитаны — «неизвестно» у всех внешних.
    ///
    /// Видеоповтор оценивается вместе с остальными: подключение — дело провода, а не рабочего стола. Без него выход Mac, к которому
    /// подключён повторяющий монитор, остался бы «лишним», и у всех мониторов через драйвер подключение стало бы «неизвестно».
    public static func classify(_ displays: [ObservedDisplay], outputs: [NativeOutput]?) -> [UInt32: DisplayConnection] {
        var result: [UInt32: DisplayConnection] = [:]
        let connected = displays.filter { $0.isActive || $0.mirrorOf != nil }
        let external = connected.filter { !$0.evidence.isBuiltin }
        for display in connected where display.evidence.isBuiltin { result[display.runtimeID] = .direct }
        guard let outputs else {
            for display in external { result[display.runtimeID] = .unknown }
            return result
        }
        func passport(_ display: ObservedDisplay) -> Passport {
            Passport(vendor: UInt64(display.evidence.vendor), model: UInt64(display.evidence.model), serial: UInt64(display.evidence.serial))
        }
        let outputCounts = Dictionary(
            outputs.map { (Passport(vendor: $0.vendor, model: $0.model, serial: $0.serial ?? 0), 1) }, uniquingKeysWith: +)
        let groups = Dictionary(grouping: external, by: passport)
        var candidates: [ObservedDisplay] = []
        var ambiguous = false
        for (key, members) in groups {
            let available = outputCounts[key] ?? 0
            if available >= members.count {
                for display in members { result[display.runtimeID] = .direct }
            } else if available == 0 {
                candidates += members
            } else {
                // Близнецы делят меньше выходов, чем их самих: кто из них через драйвер — не понять.
                ambiguous = true
                for display in members { result[display.runtimeID] = .unknown }
            }
        }
        let strayOutputs = outputCounts.keys.contains { groups[$0] == nil }
        let withoutOutput = external.count - outputs.count
        let certain = !ambiguous && !strayOutputs && withoutOutput > 0 && candidates.count == withoutOutput
        for display in candidates { result[display.runtimeID] = certain ? .driver : .unknown }
        return result
    }
}
