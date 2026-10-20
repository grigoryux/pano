import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Чек-лист прав на панели «Права» (по образцу «Защиты» в DeskOS): по строке на право, у каждой — что проверила
// программа, одно слово состояния, пояснение и кнопки. Чистая функция от состояния права: тексты и набор кнопок
// проверяются без экрана.
//
// ⛔ Кнопка «Выдать доступ…» (`request`) — единственный путь к системному запросу. Всё остальное (проверка,
// открытие настроек, опрос) запроса не вызывает.
// ═══════════════════════════════════════════════════════════════════════════════

/// Кнопка строки чек-листа.
public enum PermissionAction: Sendable, Equatable {
    /// Показать системный запрос (только по нажатию).
    case request
    /// Открыть Настройки → Универсальный доступ.
    case openSettings
    /// Проверить ещё раз (тихо, без запроса).
    case recheck

    public var title: String {
        switch self {
        case .request: "Выдать доступ…"
        case .openSettings: "Открыть настройки"
        case .recheck: "Проверить"
        }
    }

    /// Команда модели, которую запускает кнопка.
    public var command: AppCommand {
        switch self {
        case .request: .requestPermission
        case .openSettings: .openAccessibilitySettings
        case .recheck: .recheckPermission
        }
    }
}

public struct PermissionRow: Sendable, Equatable, Identifiable {
    public enum Mark: Sendable, Equatable {
        case granted
        case missing
        case earlierBuild
        case checking
        /// Программе это право не нужно (строка нужна, чтобы владелец это видел).
        case notNeeded
    }

    public var id: String
    public var symbol: String
    public var title: String
    /// Слово состояния справа: «Выдано», «Не выдано», «Выдано прежней сборке».
    public var value: String
    public var mark: Mark
    /// Пояснение под строкой.
    public var detail: String
    public var actions: [PermissionAction]
    /// Какая кнопка — главная (выделена цветом).
    public var primary: PermissionAction?

    public init(
        id: String, symbol: String, title: String, value: String, mark: Mark, detail: String,
        actions: [PermissionAction] = [], primary: PermissionAction? = nil
    ) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.value = value
        self.mark = mark
        self.detail = detail
        self.actions = actions
        self.primary = primary
    }
}

public enum PermissionChecklist {
    public static let accessibilityID = "accessibility"
    public static let screenRecordingID = "screenRecording"

    /// - Parameters:
    ///   - isChecking: проба идёт прямо сейчас — вместо «Не проверено» показываем «Проверяю…».
    ///   - appName: как программа называется в списке системных настроек (у отладочной сборки имя другое); ставит оболочка.
    public static func rows(for state: PermissionState, isChecking: Bool = false, appName: String = "Monitor") -> [PermissionRow] {
        [accessibility(state, isChecking: isChecking, appName: appName), screenRecording]
    }

    static func accessibility(_ state: PermissionState, isChecking: Bool, appName: String) -> PermissionRow {
        let title = "Универсальный доступ"
        let symbol = "accessibility"
        let basics = "Нужен, чтобы программа находила окна и возвращала их на места."
        if isChecking {
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Проверяю…", mark: .checking,
                detail: "\(basics) Читаю окна Finder — так видно, что право действует по-настоящему."
            )
        }
        switch state {
        case .unknown:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Не проверено", mark: .checking,
                detail: "\(basics) Проверка ничего не показывает и ничего не запрашивает.",
                actions: [.recheck], primary: .recheck
            )
        case .granted:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Выдано", mark: .granted,
                detail: "Окна читаются: проверено настоящим чтением. Заголовки окон программа берёт только отсюда.",
                actions: [.recheck]
            )
        case .notGranted:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Не выдано", mark: .missing,
                detail: "\(basics) Нажмите «Выдать доступ…» — macOS покажет запрос; затем включите \(appName) в списке «Универсальный доступ».",
                actions: [.request, .openSettings], primary: .request
            )
        case .grantedToEarlierBuild:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Выдано прежней сборке", mark: .earlierBuild,
                detail: "Раньше право было выдано, а сейчас не действует: переключатель в настройках выключен либо включён для прежней "
                    + "сборки (сменилась подпись). Включите его; если он уже включён — выключите и включите снова или удалите строку \(appName) "
                    + "кнопкой «−» и добавьте заново.",
                actions: [.openSettings, .recheck], primary: .openSettings
            )
        }
    }

    static var screenRecording: PermissionRow {
        PermissionRow(
            id: screenRecordingID, symbol: "rectangle.dashed.badge.record", title: "Запись экрана", value: "Не нужна", mark: .notNeeded,
            detail: "Заголовки окон программа читает через «Универсальный доступ», поэтому macOS не спросит про запись экрана."
        )
    }
}
