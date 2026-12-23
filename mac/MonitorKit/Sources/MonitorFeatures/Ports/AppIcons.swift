import AppKit
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Значки и имена приложений из системы: по идентификатору пакета окно берёт настоящий значок (Telegram, Safari, Figma…), как в Dock,
// и имя программы, как в Finder («Почта», «Safari»). Идентификатор нужен только для этого; в журнал и файлы он не попадает, и сам он
// человеку не показывается: имени нет — «Программа» (`MissingWindowsPresenter.appName`).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public protocol AppIconProviding: AnyObject {
    /// Значок приложения; `nil` — приложения нет в системе (удалено): вид рисует запасной знак.
    func icon(forBundleID bundleID: String) -> NSImage?

    /// Имя программы, как его показывает Finder (на языке системы, без «.app»); `nil` — приложения нет в системе.
    func name(forBundleID bundleID: String) -> String?

    /// Главный цвет значка — для плашки окна на макете; `nil` — значка нет или он чёрно-белый: окно нейтральное.
    func tint(forBundleID bundleID: String) -> IconTint?
}

public extension AppIconProviding {
    func tint(forBundleID bundleID: String) -> IconTint? { nil }
}

/// Значков и имён нет (тесты и состояния без системы): везде запасной знак и «Программа».
@MainActor
public final class NoAppIcons: AppIconProviding {
    public static let shared = NoAppIcons()
    public init() {}
    public func icon(forBundleID bundleID: String) -> NSImage? { nil }
    public func name(forBundleID bundleID: String) -> String? { nil }
}

/// Настоящие значки и имена: `NSWorkspace` ищет приложение по идентификатору пакета. Ответы запоминаются (в том числе «нет такого»):
/// вид перерисовывается часто, а поиск приложения на диске — нет.
@MainActor
public final class SystemAppIcons: AppIconProviding {
    private var icons: [String: NSImage?] = [:]
    private var names: [String: String?] = [:]
    private var tints: [String: IconTint?] = [:]

    public init() {}

    public func icon(forBundleID bundleID: String) -> NSImage? {
        if let known = icons[bundleID] { return known }
        var image: NSImage?
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        icons[bundleID] = image
        return image
    }

    public func name(forBundleID bundleID: String) -> String? {
        if let known = names[bundleID] { return known }
        var name: String?
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            name = Self.displayName(FileManager.default.displayName(atPath: url.path))
        }
        names[bundleID] = name
        return name
    }

    public func tint(forBundleID bundleID: String) -> IconTint? {
        if let known = tints[bundleID] { return known }
        let tint = icon(forBundleID: bundleID).flatMap { IconTint.of($0) }
        tints[bundleID] = tint
        return tint
    }

    /// Имя из Finder без «.app» (Finder показывает его, если у владельца включены расширения); пустое — `nil`.
    nonisolated static func displayName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces) }
        return name.isEmpty ? nil : name
    }
}

/// Значки и имена для тестов и листов: имена — заданные (по умолчанию — программ заготовок, как их показывает Finder на русском), значков
/// нет (у настоящих встречается чистый жёлтый, а детектор «запрещающего знака» листов принял бы его за брак).
@MainActor
public final class FixtureAppIcons: AppIconProviding {
    public var names: [String: String]

    public init(names: [String: String] = MonitorFixtures.appNames) {
        self.names = names
    }

    public func icon(forBundleID bundleID: String) -> NSImage? { nil }
    public func name(forBundleID bundleID: String) -> String? { names[bundleID] }
}
