import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// «Не вернула 5 окон» под карточками профилей (решение владельца 09.11.2026): вместо «2 окна: программа закрыта; 2 окна: на другом
// столе; и ещё 1» — список: значок и имя программы, причина словами и что будет дальше. Чистые функции от списка окон итога
// (`WindowRestoreReport.missing`) — вид только рисует строки.
//
// Что будет дальше, зависит от «Возвращать после сна»: включено — окно отложенной записи встанет само (программу открыли, на стол
// перешли); выключено — повтор только пишет в журнал, и окну нужен «Вернуть».
// ═══════════════════════════════════════════════════════════════════════════════

/// Строка списка: программа (значок и имя — по идентификатору пакета у системы), сколько её окон и почему они не вернулись.
public struct MissingWindowRow: Sendable, Equatable, Identifiable {
    /// Номер первого окна строки: окна одной программы с одной причиной (и одним столом) сложены в одну строку.
    public var id: String
    public var bundleID: String
    /// Сколько окон этой программы не вернулось по этой причине.
    public var windows: Int
    /// «2 окна» — когда окон больше одного; одно — `nil` (число не пишем).
    public var count: String?
    /// Почему и что дальше: «программа закрыта — вернётся, когда откроете».
    public var reason: String

    public init(id: String, bundleID: String, windows: Int, count: String?, reason: String) {
        self.id = id
        self.bundleID = bundleID
        self.windows = windows
        self.count = count
        self.reason = reason
    }
}

public enum MissingWindowsPresenter {
    /// Ссылка под списком: вернуть окна, как стояли до этого «Вернуть».
    public static let undo = "Отменить — поставить окна, как было до «Вернуть»"
    /// Свернуть список.
    public static let hide = "Скрыть"

    /// «Не вернула 5 окон»; список пуст — `nil` (показывать нечего).
    public static func title(_ missing: [MissingWindow]) -> String? {
        missing.isEmpty ? nil : "Не вернула \(RussianText.windows(missing.count))"
    }

    /// Строки по порядку окон (его задаёт мост: по причине, затем по столу); окна одной программы с одной причиной и одним столом —
    /// одной строкой с числом.
    public static func rows(_ missing: [MissingWindow], autoRestore: Bool) -> [MissingWindowRow] {
        struct Key: Hashable {
            var bundleID: String
            var kind: PartialReason.Kind
            var desktop: Int?
        }
        var order: [Key] = []
        var groups: [Key: (id: String, windows: Int)] = [:]
        for window in missing {
            let key = Key(bundleID: window.bundleID, kind: window.kind, desktop: window.desktop)
            if let group = groups[key] {
                groups[key] = (group.id, group.windows + 1)
            } else {
                order.append(key)
                groups[key] = (window.id, 1)
            }
        }
        return order.compactMap { key in
            guard let group = groups[key] else { return nil }
            return MissingWindowRow(
                id: group.id, bundleID: key.bundleID, windows: group.windows, count: group.windows > 1 ? RussianText.windows(group.windows) : nil,
                reason: reason(key.kind, desktop: key.desktop, autoRestore: autoRestore))
        }
    }

    /// Причина словами и что дальше.
    public static func reason(_ kind: PartialReason.Kind, desktop: Int?, autoRestore: Bool) -> String {
        switch kind {
        case .appNotRunning:
            autoRestore ? "программа закрыта — вернётся, когда откроете" : "программа закрыта — откройте её и нажмите «Вернуть»"
        case .otherSpace:
            (desktop.map { "окно на рабочем столе \($0)" } ?? "окно на другом рабочем столе")
                + (autoRestore ? ": встанет само, когда перейдёте туда" : ": перейдите туда и нажмите «Вернуть»")
        case .windowNotFound: "окна нет: его закрыли"
        case .displayMissing: "его монитор не подключён"
        case .minimizedOrFullscreen: "свёрнуто или во весь экран — не трогаю"
        case .appNotResponding: "программа не отвечает"
        case .couldNotMove: "не получилось сдвинуть"
        case .ambiguousTwins: "похожие окна — не тронула"
        }
    }

    /// Имя программы для строки: из системы (`AppIconProviding.name`), иначе — «Программа» (сам идентификатор пакета не показываем).
    public static func appName(_ resolved: String?) -> String {
        guard let resolved, !resolved.trimmingCharacters(in: .whitespaces).isEmpty else { return "Программа" }
        return resolved
    }
}
