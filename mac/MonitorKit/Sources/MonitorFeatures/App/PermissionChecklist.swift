import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Чек-лист прав на панели «Права» (по образцу «Защиты» в DeskOS): по строке на право, у каждой — что проверила
// программа, одно слово состояния, пояснение и кнопки. Чистая функция от состояния права: тексты и набор кнопок
// проверяются без экрана. Нужно программе одно право — «Универсальный доступ»; строки про то, что не нужно, нет.
//
// ⛔ Кнопка «Выдать доступ…» (`request` здесь и призыв состояния «Нужен доступ к окнам») — единственный путь к системному
// запросу. Всё остальное (проверка, открытие настроек, опрос) запроса не вызывает.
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
        /// macOS забыла разрешение (после обновления программы): переключатель нужно выключить и включить снова.
        case earlierBuild
        case checking
        /// Программе это право не нужно.
        case notNeeded
    }

    public var id: String
    public var symbol: String
    public var title: String
    /// Слово состояния справа: «Выдано», «Не выдано», «Нужно включить заново».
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

    /// - Parameters:
    ///   - isChecking: проба идёт прямо сейчас — вместо «Не проверено» показываем «Проверяю…».
    ///   - appName: как программа называется в списке системных настроек (у отладочной сборки имя другое); ставит оболочка.
    public static func rows(for state: PermissionState, isChecking: Bool = false, appName: String = "PANO") -> [PermissionRow] {
        [accessibility(state, isChecking: isChecking, appName: appName)]
    }

    static func accessibility(_ state: PermissionState, isChecking: Bool, appName: String) -> PermissionRow {
        let title = "Универсальный доступ"
        let symbol = "accessibility"
        let basics = "Нужен, чтобы \(appName) находила окна и возвращала их на места."
        if isChecking {
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Проверяю…", mark: .checking,
                detail: "\(basics) Проверяю, видны ли окна."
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
                detail: "Всё в порядке: \(appName) видит и двигает окна.",
                actions: [.recheck]
            )
        case .notGranted:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Не выдано", mark: .missing,
                detail: "\(basics) Нажмите «Выдать доступ…» — macOS покажет запрос; затем включите \(appName) в списке «Универсальный доступ».",
                actions: [.request, .openSettings], primary: .request
            )
        case .grantedToEarlierBuild:
            // Переключатель в настройках может быть и включён, и выключен: совет годится для обоих.
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "Нужно включить заново", mark: .earlierBuild,
                detail: "macOS забыла разрешение после обновления \(appName). Выключите и снова включите \(appName) в списке «Универсальный доступ».",
                actions: [.openSettings, .recheck], primary: .openSettings
            )
        }
    }
}
