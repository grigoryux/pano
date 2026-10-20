import Foundation
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Журнал событий. Одна строка JSON на событие (`events.jsonl`), по нему потом разбирается, что происходило при
// переподключении: когда пришёл колбэк, какой набор экранов, что применено.
//
// ⛔ В журнал не попадают имена приложений, заголовки окон и содержимое: только числа, ключи экранов, флаги и
// короткие метки. Типы значений это не проверяют — правило держит автор события.
//
// Принятые виды событий (поле `kind`):
//   display.reconfig   пришёл колбэк CoreGraphics (флаги, число экранов)
//   display.set        снимок набора (ключи экранов, режимы, границы)
//   power.sleep / power.wake / power.screens.sleep / power.screens.wake
//   coordinator.*      переходы стабилизатора
//   apply.*            применение раскладки (план, итог, повтор, откат)
//   window.*           снимки и восстановление окон (только счётчики)
// ═══════════════════════════════════════════════════════════════════════════════

/// Значение поля события: число, строка, флаг.
public enum LogValue: Sendable, Equatable, Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

extension LogValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

public struct LogEvent: Sendable, Equatable, Codable {
    public var time: Date
    public var kind: String
    public var fields: [String: LogValue]

    public init(_ kind: String, _ fields: [String: LogValue] = [:], at time: Date = Date()) {
        self.time = time
        self.kind = kind
        self.fields = fields
    }
}

/// Куда писать события. Запись не бросает и не ждёт: журнал никогда не роняет работу.
public protocol EventSink: Sendable {
    func record(_ event: LogEvent)
}

public struct NullEventSink: EventSink {
    public init() {}
    public func record(_ event: LogEvent) {}
}

/// Журнал в памяти — для тестов и самопроверки.
public final class MemoryEventLog: EventSink, @unchecked Sendable {
    private let storage = Mutex<[LogEvent]>([])

    public init() {}

    public func record(_ event: LogEvent) {
        storage.withLock { $0.append(event) }
    }

    public var events: [LogEvent] {
        storage.withLock { $0 }
    }

    public func kinds() -> [String] {
        events.map(\.kind)
    }
}

/// Журнал в файле `events.jsonl`: строка на событие, права 0600, при превышении размера файл сдвигается
/// (`.1`, `.2`, …) и хранится несколько последних.
public final class JSONLEventLog: EventSink, @unchecked Sendable {
    public let url: URL
    private let maxBytes: Int
    private let keep: Int
    private let lock = Mutex<Int>(0)  // число неудачных записей

    public init(url: URL, maxBytes: Int = 5_000_000, keep: Int = 3) {
        self.url = url
        self.maxBytes = max(1_000, maxBytes)
        self.keep = max(1, keep)
    }

    /// Сколько записей не удалось (диск полон, нет прав). Для самопроверки.
    public var failures: Int {
        lock.withLock { $0 }
    }

    public func record(_ event: LogEvent) {
        guard var line = try? Self.encoder().encode(event) else { return }
        line.append(0x0A)
        lock.withLock { failures in
            do {
                if StoreFile.size(url) + line.count > maxBytes { rotate() }
                try StoreFile.append(line, to: url)
            } catch {
                failures += 1
            }
        }
    }

    private func rotate() {
        let directory = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory.appendingPathComponent("\(name).\(keep)"))
        for index in stride(from: keep - 1, through: 1, by: -1) {
            let from = directory.appendingPathComponent("\(name).\(index)")
            let to = directory.appendingPathComponent("\(name).\(index + 1)")
            if fileManager.fileExists(atPath: from.path) { try? fileManager.moveItem(at: from, to: to) }
        }
        try? fileManager.moveItem(at: url, to: directory.appendingPathComponent("\(name).1"))
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "не дата: \(text)")
            }
            return date
        }
        return decoder
    }
}
