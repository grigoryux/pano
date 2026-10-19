import Foundation
import MonitorCore
import MonitorDisplays
import MonitorWindows

/// Самопроверки собранной программы. Запускаются флагами командной строки до того, как поднимается
/// интерфейс: окон нет, значка в строке меню и в Dock нет, экраны, окна и настройки системы не меняются.
/// Код 75 — «проверить нельзя, и это не вина программы» (нет сессии пользователя, нет права Accessibility):
/// гейт показывает такой шаг как «пропущено», а не красным.
public enum SelfChecks {
    public static let skipped: Int32 = 75

    /// `--self-check`: чистая логика собранной программы во временной папке.
    public static func logic() -> Int32 {
        let root = FileManager.default.temporaryDirectory.appending(path: "monitor-selfcheck-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        var failures = 0
        func check(_ name: String, _ passed: Bool) {
            print("\(passed ? "ok     " : "ПРОВАЛ ") \(name)")
            if !passed { failures += 1 }
        }

        let paths = MonitorPaths.temporary(root: root)
        check("пути: данные и журнал раздельно", paths.dataRoot != paths.logsRoot && paths.eventsFile.pathExtension == "jsonl")

        struct Doc: Codable, Sendable, Equatable {
            var schemaVersion = 1
            var items: [String]
        }
        let store = JSONStore<Doc>(url: paths.layoutsFile)
        let doc = Doc(items: ["левая", "средняя", "правая"])
        do {
            try store.save(doc)
            check("хранилище: запись и чтение", store.load().value == doc)
            check("хранилище: права файла 0600", StoreFile.permissions(paths.layoutsFile) == 0o600)
            check("хранилище: права папки 0700", StoreFile.permissions(paths.dataRoot) == 0o700)
        } catch {
            check("хранилище: запись (\(error))", false)
        }

        let log = JSONLEventLog(url: paths.eventsFile)
        log.record(LogEvent("selfcheck.start", ["pid": .int(Int(ProcessInfo.processInfo.processIdentifier))]))
        let lines = (try? String(contentsOf: paths.eventsFile, encoding: .utf8))?.split(separator: "\n").count ?? 0
        check("журнал: строка на событие", lines == 1 && log.failures == 0)

        check("слой экранов подключён", MonitorDisplaysModule.name == "MonitorDisplays")
        check("слой окон подключён", MonitorWindowsModule.name == "MonitorWindows")

        print(failures == 0 ? "самопроверка: всё в порядке" : "самопроверка: провалов \(failures)")
        return failures == 0 ? 0 : 1
    }

    /// `--smoke-displays`: только чтение — какие экраны видит программа, их ключи и набор. M1.
    public static func displays() -> Int32 {
        print("--smoke-displays: ещё не реализовано (этап M1)")
        return skipped
    }

    /// `--smoke-windows`: только чтение — сколько окон видит Accessibility против оконного сервера. M2.
    public static func windows() -> Int32 {
        print("--smoke-windows: ещё не реализовано (этап M2)")
        return skipped
    }

    /// `--dry-run-plan`: что программа сделала бы с сохранённой раскладкой; любая запись запрещена. M3.
    public static func dryRunPlan() -> Int32 {
        print("--dry-run-plan: ещё не реализовано (этап M3)")
        return skipped
    }
}
