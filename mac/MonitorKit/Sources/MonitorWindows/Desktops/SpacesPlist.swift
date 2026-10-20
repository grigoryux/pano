import Foundation

/// Значение из ответа системы о столах или из файла настроек, переведённое в простое дерево. Живой источник строит его сам,
/// проверяя вид КАЖДОГО элемента (массив, словарь, строка, число, флаг); всё прочее — `.other`, и разбор считает такой ответ
/// мусором, а не падает. Дерево живёт только в памяти, пока идёт разбор.
public indirect enum SpacesPlist: Sendable, Equatable {
    case array([SpacesPlist])
    case dictionary([String: SpacesPlist])
    case string(String)
    case integer(Int64)
    case real(Double)
    case bool(Bool)
    /// Любой другой вид значения (данные, дата, незнакомый тип).
    case other

    public subscript(key: String) -> SpacesPlist? {
        if case .dictionary(let dictionary) = self { return dictionary[key] }
        return nil
    }

    public var arrayValue: [SpacesPlist]? {
        if case .array(let items) = self { return items }
        return nil
    }

    public var isDictionary: Bool {
        if case .dictionary = self { return true }
        return false
    }

    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// Целое число. Дробное с целым значением тоже годится (файл настроек иногда хранит номера так).
    public var integerValue: Int64? {
        switch self {
        case .integer(let value): return value
        case .real(let value) where value == value.rounded() && abs(value) < 9e15: return Int64(value)
        default: return nil
        }
    }

    /// Флаг: `true`/`false` или число 1/0 (так ключи настроек тоже пишутся).
    public var boolValue: Bool? {
        switch self {
        case .bool(let flag): return flag
        case .integer(let value): return value != 0
        default: return nil
        }
    }
}
