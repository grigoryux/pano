import Darwin
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Новую версию поставили поверх открытой программы.
//
// Запущенная копия работает по-старому, а на месте её исполняемого файла уже другой (установка меняет пакет
// целиком — у файла новый номер) или никакого. Программа сама замечает подмену и предлагает перезапуститься
// («Перезапустить» в меню и в окне): `install.sh --wait` постоянно живущей программе в строке меню не подходит.
//
// Перенесено из DeskOS (`LimitsFeatures/App/InstalledCopy.swift`, коммит 0e5337c).
// ═══════════════════════════════════════════════════════════════════════════════

/// Поверх открытой программы стоит другая сборка.
public struct InstalledUpdate: Equatable, Sendable {
    /// «0.2.0 (75)»; `nil` — не прочиталась.
    public var version: String?

    public init(version: String?) {
        self.version = version
    }
}

/// Исполняемый файл запущенной программы: каким он был при запуске и что лежит на его месте сейчас.
public struct InstalledCopy: Sendable, Equatable {
    /// Пути, с которых программу запустили.
    public let executable: URL
    public let bundle: URL
    /// Номер файла при запуске; `nil` — прочитать не вышло (тогда подмену не ищем).
    let launched: FileID?

    struct FileID: Equatable, Sendable {
        let device: Int64
        let inode: UInt64
    }

    public init(executable: URL, bundle: URL) {
        self.executable = executable
        self.bundle = bundle
        launched = Self.fileID(executable.path)
    }

    /// Эта программа — пакет, из которого её запустили.
    public static func current() -> InstalledCopy? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return InstalledCopy(executable: executable, bundle: Bundle.main.bundleURL)
    }

    /// На месте запущенной копии лежит ДРУГОЙ файл — поставили новую сборку; `nil` — всё та же.
    /// Файла нет вовсе (программу перенесли, удалили или идёт подмена) — тоже `nil`: «Перезапустить»
    /// открыла бы пустой путь, и программа просто закрылась бы.
    public func update() -> InstalledUpdate? {
        guard let launched, let now = Self.fileID(executable.path), now != launched else { return nil }
        return InstalledUpdate(version: Self.version(of: bundle))
    }

    static func fileID(_ path: String) -> FileID? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return FileID(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }

    /// «0.2.0 (75)» из Info.plist на диске: `Bundle` помнит то, что было при запуске.
    static func version(of bundle: URL) -> String? {
        let plist = bundle.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let short = info["CFBundleShortVersionString"] as? String, !short.isEmpty
        else { return nil }
        guard let build = info["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }
}
