import Foundation
import MonitorCore
import MonitorDesign

/// Панели единственного окна программы: главная страница и три панели справа. Отдельной сцены `Settings` нет. Журнала в окне нет
/// (владелец 21.10.2026: смотреть журнал ему незачем) — файл журнала остаётся для разбора неполадок.
public enum Pane: String, CaseIterable, Sendable, Identifiable {
    case now
    case profiles
    case permissions
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .now: "Сейчас"
        case .profiles: "Расстановки"
        case .permissions: "Права"
        case .settings: "Настройки"
        }
    }

    /// Значок панели — из общего словаря значков (`PanoIcon`), по смыслу.
    public var symbol: String {
        switch self {
        case .now: "display.2"
        case .profiles: PanoIcon.profiles
        case .permissions: PanoIcon.access
        case .settings: PanoIcon.settings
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
    /// «Запомнить как новую»: экраны и окна сейчас — новой расстановкой («Расстановка N»), она становится выбранной.
    case saveNewArrangement
    /// Включить расстановку: выбрать её и сразу вернуть окна, как в ней.
    case switchArrangement(String)
    /// Поставить экрану (по месту) разрешение (`DisplayModeOption.id`) и запомнить его в раскладке.
    case setMode(SlotID, String)
    /// Запустить DisplayLink Manager: без него мониторы DisplayLink не появляются (фокус не берёт, окон не открывает).
    case startDisplayLink
}
