import Foundation

/// Один JSON-файл с данными: атомарная запись, копия предыдущей версии рядом (`.bak`), битый файл не роняет программу.
///
/// Порядок чтения: основной файл → копия `.bak` → «нет данных». Битый основной файл откладывается в сторону
/// (`<имя>.bad-<время>`), чтобы его можно было разобрать, а следующая запись легла на чистое место.
/// Версию схемы (`schemaVersion`) и решение «чужая схема — только чтение» хранит сама модель данных, не хранилище.
public struct JSONStore<Value: Codable & Sendable>: Sendable {
    public enum Loaded: Sendable {
        /// Файла нет (первый запуск).
        case missing
        case loaded(Value)
        /// Основной файл не прочитался, взята копия `.bak`.
        case recoveredFromBackup(Value)
        /// Не прочитался ни основной файл, ни копия. Битый файл отложен сюда (если удалось).
        case corrupt(movedTo: URL?)

        /// Значение, если оно есть (прочитано или восстановлено).
        public var value: Value? {
            switch self {
            case .loaded(let value), .recoveredFromBackup(let value): value
            case .missing, .corrupt: nil
            }
        }
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var backupURL: URL {
        url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".bak")
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public func load(now: Date = Date()) -> Loaded {
        let fileManager = FileManager.default
        let decoder = Self.makeDecoder()
        let hasPrimary = fileManager.fileExists(atPath: url.path)
        if hasPrimary {
            if let data = try? Data(contentsOf: url), let value = try? decoder.decode(Value.self, from: data) {
                return .loaded(value)
            }
        }
        // Основной файл нечитаем или его нет — пробуем копию.
        if let data = try? Data(contentsOf: backupURL), let value = try? decoder.decode(Value.self, from: data) {
            if hasPrimary { StoreFile.quarantine(url, now: now) }
            return .recoveredFromBackup(value)
        }
        guard hasPrimary else { return .missing }
        return .corrupt(movedTo: StoreFile.quarantine(url, now: now))
    }

    /// Пишет файл. Прежнее содержимое (если оно читается) остаётся рядом копией `.bak`.
    public func save(_ value: Value) throws {
        let data = try Self.makeEncoder().encode(value)
        let decoder = Self.makeDecoder()
        if let previous = try? Data(contentsOf: url), (try? decoder.decode(Value.self, from: previous)) != nil {
            try StoreFile.write(previous, to: backupURL)
        }
        try StoreFile.write(data, to: url)
    }
}
