import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Значки программы — одним словарём, по СМЫСЛУ действия, а не по картинке. Один знак — одно значение: у «Вернуть» и
// «Отменить» разные стрелки (раньше это была одна и та же стрелка под двумя именами), доступ к окнам — знак Универсального доступа,
// как в Системных настройках, профили — сгруппированные окна. `display.2` — два монитора: значок в строке меню и состояние
// «ждём мониторы». Что каждый знак есть в системе, проверяет тест.
// ═══════════════════════════════════════════════════════════════════════════════

public enum PanoIcon {
    /// «Запомнить»: сохранить, как стоят экраны и окна.
    public static let remember = "square.and.arrow.down"
    /// «Вернуть»: вернуть экраны и окна, как запомнено.
    public static let restore = "arrow.counterclockwise"
    /// «Отменить»: отменить последний возврат окон (обычная стрелка отмены).
    public static let undo = "arrow.uturn.backward"
    /// Профили: где какие окна стоят (взять профили прежних мониторов).
    public static let profiles = "rectangle.3.group"
    /// «Настройки».
    public static let settings = "gearshape"
    /// Доступ к окнам: Универсальный доступ (знак Системных настроек).
    public static let access = "accessibility"
    /// «Открыть окно».
    public static let openWindow = "macwindow"
    /// «Выйти».
    public static let quit = "power"
    /// Яркость: меньше и больше.
    public static let brightnessLow = "sun.min"
    public static let brightnessHigh = "sun.max"
    /// Встроенный экран и внешний.
    public static let builtInDisplay = "laptopcomputer"
    public static let externalDisplay = "display"
    /// Стол программы во весь экран.
    public static let fullScreen = "arrow.up.left.and.arrow.down.right"
    /// «Перезапустить» (поверх стоит новая сборка).
    public static let relaunch = "arrow.clockwise.circle.fill"
    /// Закрыть панель или сообщение, отменить набранное имя.
    public static let close = "xmark.circle.fill"
    /// Сохранить набранное имя.
    public static let confirm = "checkmark.circle.fill"
    /// Окно (запасной знак, когда у приложения нет значка).
    public static let window = "macwindow"
    /// Действие идёт.
    public static let busy = "ellipsis"
    /// Разрешение экрана (список на карточке экрана).
    public static let resolution = "aspectratio"
    /// DisplayLink: картинка идёт монитору по USB — кабель с видеоразъёмом и USB на концах («Запустить DisplayLink Manager»).
    public static let displayLink = "cable.connector.video"
    /// Второй вход монитора: тот же монитор подключён дважды («TriFold-M подключён дважды», «Спрятать»).
    public static let duplicate = "rectangle.on.rectangle"

    /// Все значки словаря — для проверки, что каждый есть в системе.
    public static let all: [String] = [
        remember, restore, undo, profiles, settings, access, openWindow, quit,
        brightnessLow, brightnessHigh, builtInDisplay, externalDisplay, fullScreen, relaunch, close, confirm, window, busy, resolution, displayLink,
        duplicate,
    ]
}
