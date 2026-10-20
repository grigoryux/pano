import Foundation
import MonitorCore
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Настройки окна: автовосстановление и паузы ожидания. Хозяин значений — модель приложения: она читает их при запуске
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

    public init(autoRestore: Bool = false, tuning: RestoreTuning = .standard) {
        self.autoRestore = autoRestore
        self.tuning = tuning
    }

    /// Версия схемы файла. Файл более новой версии не перезаписывается (чужая схема — только чтение).
    public static let schemaVersion = 1

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, autoRestore, tuning
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoRestore = try container.decodeIfPresent(Bool.self, forKey: .autoRestore) ?? false
        tuning = try container.decodeIfPresent(RestoreTuning.self, forKey: .tuning) ?? .standard
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(autoRestore, forKey: .autoRestore)
        try container.encode(tuning, forKey: .tuning)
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
