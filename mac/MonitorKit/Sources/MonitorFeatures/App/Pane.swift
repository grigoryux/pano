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
        case .profiles: "Профили"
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
    /// «Новый профиль»: мониторы и окна сейчас — новым профилем с этим именем (пустое — по порядку: «Третий»); он становится выбранным,
    /// а предложение взять профили прежних мониторов считается решённым.
    case createProfile(name: String)
    /// «Запомнить сюда, как всё стоит сейчас» (меню карточки профиля): выбрать этот профиль, НЕ двигая окна, и «Запомнить» в него.
    case rememberInto(String)
    /// Нажатие на карточку профиля — целиком: другой выбрать и поставить всё, как в нём (мониторы, если стоят не так, затем окна);
    /// выбранный — то же, что «Вернуть».
    case applyArrangement(String)
    /// «Взять»: профили прежних мониторов (набор `from`) — этим мониторам; удалось — предложение решено навсегда.
    case carryOverArrangements(from: String)
    /// «Не нужно»: не брать профили прежних мониторов (набор `from`) — предложение решено навсегда.
    case declineCarryOver(String)
    /// «Спрятать»: второй вход монитора (плитка с этим местом) становится видеоповтором оригинала насовсем.
    case hideDuplicate(SlotID)
    /// «Это другой монитор»: плитка с этим местом — не второй вход, больше не спрашивать.
    case notDuplicate(SlotID)
    /// «Показать» (в «Настройках»): снять видеоповтор со спрятанного второго входа монитора (место оригинала).
    case showDuplicate(SlotID)
    /// Поставить экрану (по месту) разрешение (`DisplayModeOption.id`) и запомнить его в раскладке.
    case setMode(SlotID, String)
    /// Запустить DisplayLink Manager: без него мониторы DisplayLink не появляются (фокус не берёт, окон не открывает).
    case startDisplayLink
    /// Скачать официальный установщик DisplayLink Manager с сайта производителя, проверить подпись и открыть его (по нажатию владельца).
    case installDisplayLink
    /// «Системные настройки → Конфиденциальность → Запись экрана»: там DisplayLink Manager разрешают показывать картинку.
    case openScreenRecordingSettings
    /// «Системные настройки → Строка меню»: там можно убрать значок DisplayLink Manager (он продолжит работать).
    case openMenuBarSettings
}

/// Ссылки на разделы «Системных настроек», которые открывает окно по нажатию владельца.
public enum SystemSettingsLinks {
    /// Конфиденциальность и безопасность → Запись экрана и системного звука.
    public static let screenRecording = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
    /// Строка меню (в macOS 26 — раздел «Строка меню», внутри — «Разрешить в строке меню»).
    public static let menuBar = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
}
