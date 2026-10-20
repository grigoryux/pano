import Foundation

/// Панели единственного окна программы. Отдельной сцены `Settings` нет: настройки — одна из панелей.
public enum Pane: String, CaseIterable, Sendable, Identifiable {
    case now
    case profiles
    case permissions
    case journal
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .now: "Сейчас"
        case .profiles: "Профили"
        case .permissions: "Права"
        case .journal: "Журнал"
        case .settings: "Настройки"
        }
    }

    /// Значок панели (SF Symbols).
    public var symbol: String {
        switch self {
        case .now: "display.2"
        case .profiles: "rectangle.stack"
        case .permissions: "hand.raised"
        case .journal: "list.bullet.rectangle"
        case .settings: "gearshape"
        }
    }
}

/// Всё, что владелец может сделать из меню или окна. Одни и те же команды ведут и системное меню, и кнопки окна.
///
/// ⛔ `requestPermission` — ЕДИНСТВЕННЫЙ путь к системному запросу права: его запускает только нажатие кнопки владельцем.
/// Запуск, открытие панели, проба и опрос запроса не вызывают.
public enum AppCommand: Sendable, Hashable {
    /// «Запомнить»: раскладка экранов и окна этого набора — одним нажатием (две пары кнопок были лишним путём).
    case remember
    /// «Вернуть»: раскладка экранов, затем окна — одним нажатием.
    case restore
    case saveLayout
    case previewChanges
    case applyLayout
    case saveWindows
    case applyWindows
    case undo
    case setAutoRestore(Bool)
    /// Открыть окно (на заданной панели; `nil` — на той, что была).
    case openWindow(Pane?)
    case requestPermission
    case openAccessibilitySettings
    case recheckPermission
    case relaunch
    case quit
}
