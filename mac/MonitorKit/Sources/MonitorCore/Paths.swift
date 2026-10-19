import Foundation

/// Где лежат данные и журнал. В тестах и самопроверке — временная папка.
public struct MonitorPaths: Sendable, Equatable {
    /// Профили, настройки: `~/Library/Application Support/agency.uxcode.monitor[.dev]`.
    public var dataRoot: URL
    /// Журнал событий: `~/Library/Logs/Monitor[-dev]`.
    public var logsRoot: URL
    public var home: URL

    public init(dataRoot: URL, logsRoot: URL, home: URL) {
        self.dataRoot = dataRoot
        self.logsRoot = logsRoot
        self.home = home
    }

    /// Идентификатор выпускной сборки. Менять нельзя: он входит в требование подписи и в выданное право Accessibility.
    public static let releaseBundleIdentifier = "agency.uxcode.monitor"

    /// Настоящие пути на этом Mac. Сборка Debug (`….dev`) живёт в своих папках и не мешает выпускной.
    /// Чужой идентификатор (тестовый процесс) считается выпускным: тесты обязаны брать `temporary`.
    public static func live(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> MonitorPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let own = (bundleIdentifier?.hasPrefix(releaseBundleIdentifier) == true) ? bundleIdentifier! : releaseBundleIdentifier
        let isRelease = own == releaseBundleIdentifier
        return MonitorPaths(
            dataRoot: home.appending(path: "Library/Application Support/\(own)", directoryHint: .isDirectory),
            logsRoot: home.appending(path: "Library/Logs/\(isRelease ? "Monitor" : "Monitor-dev")", directoryHint: .isDirectory),
            home: home
        )
    }

    /// Все пути внутри одной временной папки.
    public static func temporary(root: URL) -> MonitorPaths {
        MonitorPaths(
            dataRoot: root.appending(path: "data", directoryHint: .isDirectory),
            logsRoot: root.appending(path: "logs", directoryHint: .isDirectory),
            home: root.appending(path: "home", directoryHint: .isDirectory)
        )
    }

    /// Раскладки экранов по наборам.
    public var layoutsFile: URL { dataRoot.appending(path: "layouts.json") }
    /// Профили окон по наборам.
    public var windowsFile: URL { dataRoot.appending(path: "windows.json") }
    /// Настройки программы.
    public var settingsFile: URL { dataRoot.appending(path: "settings.json") }
    /// Журнал событий (JSON Lines).
    public var eventsFile: URL { logsRoot.appending(path: "events.jsonl") }
}
