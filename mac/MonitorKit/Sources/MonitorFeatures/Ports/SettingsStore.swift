import Foundation
import MonitorCore
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Настройки окна: автовосстановление, паузы ожидания, затемнение, стекло, скорость курсора и решённые предложения переноса профилей.
// Хозяин значений — модель приложения: она читает их при запуске
// и передаёт слою экранов (`setAutoApply`, `setTuning`), так что сохраняются они и без настоящих служб.
//
// Файл — `settings.json` в папке данных (`MonitorPaths.settingsFile`): версия схемы, атомарная запись, копия `.bak`,
// битый файл откладывается в сторону (`JSONStore`), а настройки возвращаются к умолчанию.
// ═══════════════════════════════════════════════════════════════════════════════

public struct AppSettingsValues: Sendable, Equatable, Codable {
    /// Автовосстановление. По умолчанию ВЫКЛЮЧЕНО (решение 8 плана): первые дни программа лишь пишет в журнал,
    /// что сделала бы; включает владелец.
    public var autoRestore: Bool
    public var tuning: RestoreTuning
    /// Затемнение экранов, проценты 0…70 по МЕСТАМ экранов («левая»): место держится, пока экран отключён, и возвращается вместе с ним.
    /// Нулей в словаре нет.
    public var dimming: [String: Int]
    /// «Стекло окна»: 0 — самое плотное (подложка 92 %), 1 — самое прозрачное стекло (как ползунок в DeskOS). По умолчанию 0,55.
    public var windowGlass: Double
    public var pointerSpeed: PointerSpeedSetting
    /// Предложения «Взять профили прежних мониторов», о которых владелец уже решил, — по набору-ИСТОЧНИКУ (отпечаток прежних мониторов):
    /// «Взять» (удалось), «Не нужно» или свой профиль на новых мониторах. Решённое не предлагается больше никогда: удалённые профили сами
    /// не возвращаются (владелец 09.11.2026). Без повторов, по порядку решения.
    public var carryOverHandled: [String]

    public init(
        autoRestore: Bool = false, tuning: RestoreTuning = .standard, dimming: [String: Int] = [:],
        windowGlass: Double = WindowGlassDefaults.standard, pointerSpeed: PointerSpeedSetting = PointerSpeedSetting(),
        carryOverHandled: [String] = []
    ) {
        self.autoRestore = autoRestore
        self.tuning = tuning
        self.dimming = Self.cleaned(dimming)
        self.windowGlass = WindowGlassDefaults.clamped(windowGlass)
        self.pointerSpeed = PointerSpeedSetting(enabled: pointerSpeed.enabled, percent: pointerSpeed.percent)
        self.carryOverHandled = Self.unique(carryOverHandled)
    }

    /// Без повторов, порядок первого появления (файл могли править руками).
    static func unique(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }
    }

    /// Проценты приводятся к шагу и пределу, нули выбрасываются: файл настроек могли править руками.
    static func cleaned(_ dimming: [String: Int]) -> [String: Int] {
        dimming.compactMapValues { percent in
            let value = DimmingRules.clamped(percent)
            return value > 0 ? value : nil
        }
    }

    /// Версия схемы файла. Файл более новой версии не перезаписывается (чужая схема — только чтение).
    public static let schemaVersion = 1

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, autoRestore, tuning, dimming, windowGlass, pointerSpeed, carryOverHandled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoRestore = try container.decodeIfPresent(Bool.self, forKey: .autoRestore) ?? false
        tuning = try container.decodeIfPresent(RestoreTuning.self, forKey: .tuning) ?? .standard
        dimming = Self.cleaned(try container.decodeIfPresent([String: Int].self, forKey: .dimming) ?? [:])
        pointerSpeed = try container.decodeIfPresent(PointerSpeedSetting.self, forKey: .pointerSpeed) ?? PointerSpeedSetting()
        // Новое поле: файл прежней версии его не знает — тогда стекло по умолчанию (версия схемы та же, старые сборки читают файл).
        windowGlass = WindowGlassDefaults.clamped(try container.decodeIfPresent(Double.self, forKey: .windowGlass) ?? WindowGlassDefaults.standard)
        // Так же решения о переносе профилей: в файле прежней версии их нет — ничего не решено.
        carryOverHandled = Self.unique(try container.decodeIfPresent([String].self, forKey: .carryOverHandled) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(autoRestore, forKey: .autoRestore)
        try container.encode(tuning, forKey: .tuning)
        try container.encode(dimming, forKey: .dimming)
        try container.encode(windowGlass, forKey: .windowGlass)
        try container.encode(pointerSpeed, forKey: .pointerSpeed)
        try container.encode(carryOverHandled, forKey: .carryOverHandled)
    }
}

/// «Стекло окна» по умолчанию и пределы (то же правило, что рисует окно: `WindowGlassRule` в оформлении).
public enum WindowGlassDefaults {
    public static let standard = 0.55
    public static let step = 0.05

    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return standard }
        return min(max(value, 0), 1)
    }
}

/// Настройки в памяти процесса: тесты и листы состояний (на диск ничего не пишется).
public final class MemorySettingsStore: SettingsStoring, @unchecked Sendable {
    private let storage: Mutex<AppSettingsValues>

    public init(_ values: AppSettingsValues = AppSettingsValues()) {
        storage = Mutex(values)
    }

    public func load() -> AppSettingsValues { storage.withLock { $0 } }
    public func save(_ values: AppSettingsValues) { storage.withLock { $0 = values } }
}

/// Настройки в файле `settings.json`.
public final class JSONSettingsStore: SettingsStoring, @unchecked Sendable {
    private struct Probe: Decodable {
        var schemaVersion: Int?
    }

    private let store: JSONStore<AppSettingsValues>
    /// Файл записан более новой версией программы: читаем, но не затираем.
    private let readOnly = Mutex(false)

    public init(url: URL) {
        store = JSONStore(url: url)
    }

    public func load() -> AppSettingsValues {
        if let data = try? Data(contentsOf: store.url),
           let probe = try? JSONDecoder().decode(Probe.self, from: data),
           let version = probe.schemaVersion, version > AppSettingsValues.schemaVersion {
            readOnly.withLock { $0 = true }
        }
        return store.load().value ?? AppSettingsValues()
    }

    public func save(_ values: AppSettingsValues) {
        guard !readOnly.withLock({ $0 }) else { return }
        try? store.save(values)
    }
}
