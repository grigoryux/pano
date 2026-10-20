import ApplicationServices
import CoreGraphics
import Foundation
import Synchronization

// Мелочи чтения Accessibility. Открытые вызовы только: закрытое (получение номера окна из элемента) не используется,
// окна опознаются сравнением элементов (`CFEqual`), заголовки берутся из Accessibility, а не из оконного сервера.

enum AX {
    /// Сколько ждём ответа приложения на одно обращение.
    static let messagingTimeout: Float = 0.8

    /// Таймаут на системном элементе — умолчание для всего процесса. Таймаут на отдельном элементе действует только на
    /// ЭТОТ объект (не на другие объекты, равные ему по `CFEqual`), поэтому `setTimeout` ставится ещё и на каждый
    /// элемент, который читается или двигается.
    static let processConfigured: Void = {
        _ = AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
    }()

    static func setTimeout(_ element: AXUIElement) {
        _ = AXUIElementSetMessagingTimeout(element, messagingTimeout)
    }

    /// Нестандартные, но давно работающие имена, которых нет среди констант SDK.
    static let fullScreenAttribute = "AXFullScreen"

    // MARK: Разбор значений

    static func point(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgPoint else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(axValue, .cgPoint, &point) ? point : nil
    }

    static func size(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgSize else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(axValue, .cgSize, &size) ? size : nil
    }

    static func string(_ value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFString.self) as String
    }

    /// Булево значение: приложения отдают его как `CFBoolean`, а иные — числом 0/1.
    static func bool(_ value: CFTypeRef?) -> Bool? {
        guard let value else { return nil }
        let type = CFGetTypeID(value)
        if type == CFBooleanGetTypeID() {
            return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
        }
        if type == CFNumberGetTypeID() {
            var number: Int32 = 0
            guard CFNumberGetValue(unsafeDowncast(value, to: CFNumber.self), .sInt32Type, &number) else { return nil }
            return number != 0
        }
        return nil
    }

    /// Адрес документа окна: Accessibility отдаёт его строкой или ссылкой.
    static func document(_ value: CFTypeRef?) -> String? {
        if let text = string(value) { return text.isEmpty ? nil : text }
        guard let value, CFGetTypeID(value) == CFURLGetTypeID() else { return nil }
        return (unsafeDowncast(value, to: CFURL.self) as URL).absoluteString
    }

    /// Значения из `AXUIElementCopyMultipleAttributeValues`: ошибка по атрибуту приходит особым значением, оно
    /// ни одним из разборщиков выше не распознаётся и даёт `nil`.
    static func items(_ values: CFArray, count: Int) -> [CFTypeRef?] {
        let available = CFArrayGetCount(values)
        return (0..<count).map { index in
            guard index < available, let pointer = CFArrayGetValueAtIndex(values, index) else { return nil }
            let object = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            return CFGetTypeID(object) == CFNullGetTypeID() ? nil : object
        }
    }

    static func pointValue(_ point: CGPoint) -> AXValue? {
        var copy = point
        return AXValueCreate(.cgPoint, &copy)
    }

    static func sizeValue(_ size: CGSize) -> AXValue? {
        var copy = size
        return AXValueCreate(.cgSize, &copy)
    }
}

/// Номера окон (`WindowHandle.token`). Один счётчик на весь процесс: если актор приложения будет создан заново (процесс
/// на время выпал из списка опрашиваемых), он не раздаст чужим окнам номера, уже известные слою окон.
enum AXTokens {
    private static let counter = Mutex<UInt64>(0)

    static func next() -> UInt64 {
        counter.withLock { value in
            value += 1
            return value
        }
    }
}
