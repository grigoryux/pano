import AppKit
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Значки приложений из системы: по идентификатору пакета окно берёт настоящий значок (Telegram, Safari, Figma…), как в Dock.
// Идентификатор нужен только для значка; в журнал и файлы он не попадает.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public protocol AppIconProviding: AnyObject {
    /// Значок приложения; `nil` — приложения нет в системе (удалено): вид рисует запасной знак.
    func icon(forBundleID bundleID: String) -> NSImage?
}

/// Значков нет (тесты и состояния без системы): везде запасной знак.
@MainActor
public final class NoAppIcons: AppIconProviding {
    public static let shared = NoAppIcons()
    public init() {}
    public func icon(forBundleID bundleID: String) -> NSImage? { nil }
}

/// Настоящие значки: `NSWorkspace` ищет приложение по идентификатору пакета. Ответы запоминаются (в том числе «нет такого»):
/// вид перерисовывается часто, а поиск приложения на диске — нет.
@MainActor
public final class SystemAppIcons: AppIconProviding {
    private var cache: [String: NSImage?] = [:]

    public init() {}

    public func icon(forBundleID bundleID: String) -> NSImage? {
        if let known = cache[bundleID] { return known }
        var image: NSImage?
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        cache[bundleID] = image
        return image
    }
}
