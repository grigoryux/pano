import Foundation

/// «Место» экрана в расстановке владельца: «левая», «средняя», «правая», «ноутбук». Это не номер экрана
/// системы (он меняется при каждом подключении) и не UUID: место назначает владелец, и профили окон
/// привязаны к нему, а не к номеру. Лежит в общем модуле, чтобы слои экранов и окон не зависели друг от друга.
public struct SlotID: Hashable, Comparable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    public static func < (lhs: SlotID, rhs: SlotID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Словари с ключом `SlotID` пишутся в JSON объектом, а не списком пар.
extension SlotID: CodingKeyRepresentable {
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public var codingKey: any CodingKey {
        Key(stringValue: rawValue)
    }

    public init?<T: CodingKey>(codingKey: T) {
        self.init(codingKey.stringValue)
    }
}
