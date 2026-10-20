import CoreFoundation
import Foundation
import MonitorWindows

/// Значение CoreFoundation (ответ системы о столах, значение из файла настроек) → простое дерево для разбора. Вид КАЖДОГО элемента
/// проверяется по `CFGetTypeID` до приведения: массив, словарь (только со строковыми ключами), строка, число, флаг; всё прочее —
/// `.other`, и разбор считает такой ответ мусором, а программа не падает на незнакомом виде (после обновления macOS ответ может
/// поменяться). Глубина ограничена: столам глубже пяти уровней не нужно.
enum PropertyListTree {
    static let maximumDepth = 16

    static func tree(_ value: AnyObject, depth: Int = 0) -> SpacesPlist {
        guard depth < maximumDepth else { return .other }
        let type = CFGetTypeID(value)
        if type == CFArrayGetTypeID() {
            let array = unsafeDowncast(value, to: CFArray.self)
            let count = CFArrayGetCount(array)
            var items: [SpacesPlist] = []
            items.reserveCapacity(max(count, 0))
            for index in 0..<max(count, 0) {
                guard let raw = CFArrayGetValueAtIndex(array, index) else {
                    items.append(.other)
                    continue
                }
                items.append(tree(Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue(), depth: depth + 1))
            }
            return .array(items)
        }
        if type == CFDictionaryGetTypeID() {
            let dictionary = unsafeDowncast(value, to: CFDictionary.self)
            let count = max(CFDictionaryGetCount(dictionary), 0)
            var keys = [UnsafeRawPointer?](repeating: nil, count: count)
            var values = [UnsafeRawPointer?](repeating: nil, count: count)
            CFDictionaryGetKeysAndValues(dictionary, &keys, &values)
            var result: [String: SpacesPlist] = [:]
            for index in 0..<count {
                guard let rawKey = keys[index], let rawValue = values[index] else { return .other }
                let key = Unmanaged<AnyObject>.fromOpaque(rawKey).takeUnretainedValue()
                guard CFGetTypeID(key) == CFStringGetTypeID() else { return .other }
                let name = unsafeDowncast(key, to: CFString.self) as String
                result[name] = tree(Unmanaged<AnyObject>.fromOpaque(rawValue).takeUnretainedValue(), depth: depth + 1)
            }
            return .dictionary(result)
        }
        if type == CFStringGetTypeID() {
            return .string(unsafeDowncast(value, to: CFString.self) as String)
        }
        if type == CFNumberGetTypeID() {
            let number = unsafeDowncast(value, to: CFNumber.self)
            if CFNumberIsFloatType(number) {
                var real = 0.0
                guard CFNumberGetValue(number, .float64Type, &real) else { return .other }
                return .real(real)
            }
            var integer: Int64 = 0
            guard CFNumberGetValue(number, .sInt64Type, &integer) else { return .other }
            return .integer(integer)
        }
        if type == CFBooleanGetTypeID() {
            return .bool(CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self)))
        }
        return .other
    }
}
