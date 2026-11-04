import Foundation
import IOKit
import IOKit.hidsystem
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума: живой слой. Публичные функции IOKit (`IOHIDSetCFTypeParameter`, `IOHIDSetAccelerationWithKey`,
// как у «Системных настроек»), без перехвата движений, синтетических событий и права «Универсальный доступ». Ключ пользовательских
// кривых взят из открытого исходника Apple (IOHIDPointerScrollFilter) — в заголовках SDK его нет. Писать скорость можно только
// здесь: за этим следит scripts/lint.sh. Порядок работы и правила безопасности — `PointerSpeedSession`.
//
// Кривые общие для ВСЕХ указывающих устройств (так устроена система, у неё нет кривых «для одной мыши»): пока ступень стоит, мышь
// ходит по тем же кривым, что трекпад. Штатные кривые берутся у трекпада (или мыши) Apple.
// ═══════════════════════════════════════════════════════════════════════════════

/// Живая скорость курсора: один actor, все обращения к системе идут по очереди.
public actor LivePointerSpeed {
    private let session: PointerSpeedSession
    private let sink: any EventSink
    private var lastReport: String?

    /// `folder` — данные этой копии PANO (в ней запись «систему менял я»), `home` — домашняя папка (там искать прежнюю фоновую программу).
    public init(folder: URL, home: URL, sink: any EventSink = NullEventSink()) {
        self.session = PointerSpeedSession(system: HIDPointerSystem(folder: folder, home: home))
        self.sink = sink
    }

    init(system: any PointerSpeedSystem, sink: any EventSink = NullEventSink()) {
        self.session = PointerSpeedSession(system: system)
        self.sink = sink
    }

    public func configure(_ setting: PointerSpeedSetting) -> PointerSpeedState { report(session.configure(setting)) }
    public func refresh() -> PointerSpeedState { report(session.refresh()) }
    public func stop() -> PointerSpeedState { report(session.stop()) }

    /// В журнал — только смена состояния и короткая метка отказа (раз в 5 секунд «всё так же» писать незачем).
    private func report(_ state: PointerSpeedState) -> PointerSpeedState {
        let label: String = switch state {
        case .off: "off"
        case .legacyHelperRunning: "legacy"
        case .active: "active"
        case .needsMaximum: "needsMaximum"
        case .failed: "failed"
        }
        let failure = session.lastFailureCode
        let line = failure.map { "\(label):\($0)" } ?? label
        if line != lastReport {
            var fields: [String: LogValue] = ["state": .string(label)]
            if let failure { fields["failure"] = .string(failure) }
            sink.record(LogEvent("pointer.speed", fields))
            lastReport = line
        }
        return state
    }
}

/// Настоящая система: IOKit, настройки macOS, файл записи и прежняя фоновая программа.
final class HIDPointerSystem: PointerSpeedSystem {
    private let curvesKey = "UserPointerAccelCurvesKey"
    private let recoveryFile: URL
    private let legacy: LegacyPointerAgent

    init(folder: URL, home: URL) {
        recoveryFile = folder.appending(path: "pointer-recovery.json")
        legacy = LegacyPointerAgent(home: home, folder: folder)
    }

    private func withConnection<T>(_ body: (io_connect_t) throws -> T) throws -> T {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { throw PointerSpeedFailure.unavailable }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else {
            throw PointerSpeedFailure.unavailable
        }
        defer { IOServiceClose(connection) }
        return try body(connection)
    }

    private func check(_ status: kern_return_t) throws {
        guard status == KERN_SUCCESS else { throw PointerSpeedFailure.rejected }
    }

    func snapshot() throws -> PointerSnapshot {
        try withConnection { connection in
            var raw: Unmanaged<CFTypeRef>?
            let status = IOHIDCopyCFTypeParameter(connection, curvesKey as CFString, &raw)
            let value = raw?.takeRetainedValue()
            var curves: [PointerAccelerationCurve.Curve] = []
            switch status {
            case KERN_SUCCESS:
                if let value {
                    guard let parsed = Self.curves(from: value) else { throw PointerSpeedFailure.unreadable }
                    curves = parsed
                }
            case kIOReturnNotReady:
                // Пользовательских кривых нет: на ключ, которого никто не задавал, система отвечает «не готово» (замер 29.10.2026).
                break
            default:
                throw PointerSpeedFailure.unreadable
            }
            var acceleration: [PointerDevice: Double] = [:]
            for device in PointerDevice.allCases {
                // Скорость устройства лежит числом 16.16 (замер 29.10.2026: тот же результат, что у устаревшего IOHIDGetAccelerationWithKey).
                var stored: Unmanaged<CFTypeRef>?
                guard IOHIDCopyCFTypeParameter(connection, device.rawValue as CFString, &stored) == KERN_SUCCESS,
                      let number = stored?.takeRetainedValue() as? NSNumber else { continue }
                let value = Double(number.int64Value) / 65536
                if value.isFinite { acceleration[device] = value }
            }
            guard !acceleration.isEmpty else { throw PointerSpeedFailure.unreadable }
            return PointerSnapshot(curves: curves, acceleration: acceleration)
        }
    }

    /// Список кривых из ответа системы (массив словарей с числами). Числа приходят как CFNumber любого размера: разбираем терпимо, как
    /// и сама система. Не тот вид — `nil`.
    static func curves(from value: Any) -> [PointerAccelerationCurve.Curve]? {
        guard let array = value as? [[String: Any]] else { return nil }
        return array.map { $0.compactMapValues { ($0 as? NSNumber)?.intValue } }
    }

    func stockCurves() throws -> [PointerAccelerationCurve.Curve] {
        for name in ["AppleMultitouchTrackpadHIDEventDriver", "AppleMultitouchDevice"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                let property = IORegistryEntryCreateCFProperty(entry, "HIDAccelCurves" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                IOObjectRelease(entry)
                if let property, let curves = Self.curves(from: property), !curves.isEmpty { return curves }
                entry = IOIteratorNext(iterator)
            }
        }
        throw PointerSpeedFailure.noStock
    }

    func preferences() -> [PointerDevice: Double] {
        // Долгоживущий процесс сам не увидит ползунок, переставленный в «Системных настройках», без этой сверки.
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        var values: [PointerDevice: Double] = [:]
        for device in PointerDevice.allCases {
            if let number = CFPreferencesCopyValue(
                device.preferenceKey as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            ) as? NSNumber, number.doubleValue.isFinite {
                values[device] = number.doubleValue
            }
        }
        return values
    }

    func setCurves(_ curves: [PointerAccelerationCurve.Curve]) throws {
        try withConnection { try check(IOHIDSetCFTypeParameter($0, curvesKey as CFString, curves as CFArray)) }
    }

    /// Запись — устаревшей, но открытой `IOHIDSetAccelerationWithKey`: именно ею прежний помощник ставил 3,5 на этом Mac (проверено вживую
    /// 27.10.2026), а общий `IOHIDSetCFTypeParameter` для скорости вживую не пробовали. Единственное предупреждение компилятора в проекте.
    func setAcceleration(_ value: Double, for device: PointerDevice) throws {
        try withConnection { try check(IOHIDSetAccelerationWithKey($0, device.rawValue as CFString, value)) }
    }

    func loadRecovery() throws -> PointerRecovery? {
        guard FileManager.default.fileExists(atPath: recoveryFile.path) else { return nil }
        guard let data = try? Data(contentsOf: recoveryFile) else { throw PointerSpeedFailure.unreadable }
        // Повреждённая запись — всё равно запись: PANO меняла систему, а что стояло раньше, неизвестно (вернём по настройкам системы).
        return (try? JSONDecoder().decode(PointerRecovery.self, from: data)) ?? PointerRecovery(acceleration: [:])
    }

    func saveRecovery(_ recovery: PointerRecovery?) throws {
        if let recovery {
            try StoreFile.write(JSONEncoder().encode(recovery), to: recoveryFile)
        } else if FileManager.default.fileExists(atPath: recoveryFile.path) {
            try FileManager.default.removeItem(at: recoveryFile)
        }
    }

    var hasLegacyAgent: Bool { legacy.isInstalled }
    func retireLegacyAgent() throws { try legacy.retire() }
}
