import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Строка «Доступ к окнам» в «Настройках» (бывшая панель «Права» — владелец 09.11.2026: права — «единоразовое действие», значка в
// шапке им не нужно): что проверила программа, слово состояния, пояснение (только когда доступа нет) и кнопки. Чистая функция от
// состояния права: тексты и набор кнопок проверяются без экрана. Нужно программе одно право — «Универсальный доступ».
// Выдан — «выдан» и ничего больше; не выдан — «Выдать доступ…» и «Проверить»; сброшен после обновления — «Открыть настройки» и
// «Проверить» («выдан прежней сборке» словами не пишем: «сборка» — не слово для человека); не проверен — «Проверить».
//
// ⛔ Кнопка «Выдать доступ…» (`request` здесь и под крупным «Нужен доступ к окнам») — единственный путь к системному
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
    /// Слово состояния справа: «выдан», «не выдан», «включите заново».
    public var value: String
    public var mark: Mark
    /// Пояснение под строкой; пусто — пояснять нечего (доступ выдан).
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
        let title = "Доступ к окнам"
        let symbol = "accessibility"
        let basics = "Нужен, чтобы двигать окна."
        if isChecking {
            return PermissionRow(id: accessibilityID, symbol: symbol, title: title, value: "проверяю…", mark: .checking, detail: "")
        }
        switch state {
        case .unknown:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "не проверен", mark: .checking,
                detail: basics,
                actions: [.recheck], primary: .recheck
            )
        case .granted:
            return PermissionRow(id: accessibilityID, symbol: symbol, title: title, value: "выдан", mark: .granted, detail: "")
        case .notGranted:
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "не выдан", mark: .missing,
                detail: "\(basics) Нажмите «Выдать доступ…» и включите \(appName) в списке.",
                actions: [.request, .recheck], primary: .request
            )
        case .grantedToEarlierBuild:
            // Переключатель в настройках может быть и включён, и выключен: совет годится для обоих.
            return PermissionRow(
                id: accessibilityID, symbol: symbol, title: title, value: "включите заново", mark: .earlierBuild,
                detail: "macOS сбросила его после обновления. Выключите и снова включите \(appName) в списке.",
                actions: [.openSettings, .recheck], primary: .openSettings
            )
        }
    }
}
