import AppKit
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Порты: через них окно разговаривает со службами. Настоящие слои экранов и окон подключаются позже
// адаптерами (их пишет тот, кто собирает программу из слоёв): адаптер переводит внутренние типы слоя в простые
// значения из `PortValues.swift`. `MonitorFeatures` слоёв не импортирует — поэтому всё здесь проверяется без
// экрана, на подставных службах (`Fakes.swift`).
//
// Правила для адаптеров:
//  • методы не вызываются из `body` вида и не по таймеру окна: только по нажатию владельца или по событию службы;
//  • потоки состояний отдают ТЕКУЩЕЕ значение первым, потом каждое изменение (`AsyncStream` с буфером в одно значение);
//  • ничего про приложения и заголовки окон наружу не уходит.
// ═══════════════════════════════════════════════════════════════════════════════

/// Слой экранов: состояние, текущие экраны, сохранённые раскладки, сохранить / показать разницу / применить.
public protocol DisplayControlling: Sendable {
    /// Поток состояний слоя: первым — текущее, дальше — каждое изменение.
    func stateUpdates() -> AsyncStream<DisplayLayerState>

    /// Экраны сейчас: подключённые и «призраки» (есть в сохранённом наборе, но не подключены). Окна на холсте
    /// добавляет слой окон — здесь `ghosts` пуст.
    func currentMonitors() async -> MonitorsCanvasModel

    /// Все сохранённые раскладки (по одной на набор экранов).
    func profiles() async -> [DisplayProfileSummary]

    /// «Сохранить текущую раскладку» — для текущего набора экранов.
    func saveCurrentLayout() async -> ActionResult

    /// «Показать, что изменится»: разница между текущей и сохранённой раскладкой; `nil` — сравнивать не с чем.
    func previewDiff() async -> LayoutDiff?

    /// «Применить сейчас»: полный цикл слоя — дождаться, пока набор устоится (3–6 с тишины, до 45 с, если больший профиль ждёт недостающий
    /// экран), и записать сохранённую раскладку (сама запись — одна транзакция). Возвращается, когда цикл дошёл до конца или вышел срок (90 с).
    func applyNow() async -> ActionResult

    /// Автовосстановление: включено ли. Выключенное — режим тени (программа лишь пишет в журнал, что сделала бы).
    func setAutoApply(_ on: Bool) async

    /// Паузы ожидания (настройки). Применяются к следующему ожиданию.
    func setTuning(_ tuning: RestoreTuning) async

    /// Удалить раскладку набора (`DisplayProfileSummary.id`).
    func deleteProfile(_ id: String) async -> ActionResult

    /// Живая проверка записи: экраны сдвигаются на сеанс и возвращаются (около 25 секунд). Только по нажатию владельца,
    /// после подтверждения; пока идёт, слой экранов ничего другого не делает.
    func checkWrite(_ check: WriteCheck) async -> ActionResult

    /// Разрешения, которые можно поставить подключённому экрану (по месту), без повторов, от большего к меньшему; пусто — экрана нет
    /// или система не ответила. Только чтение.
    func modeOptions(for slot: SlotID) async -> [DisplayModeOption]

    /// Поставить экрану разрешение (по нажатию владельца) и запомнить его в раскладке набора: иначе «Возвращать после сна» вернуло бы
    /// прежнее. Соседние экраны остаются вплотную. Отказ словами — если набор не подтверждён, идёт другое действие или проверка.
    func setMode(_ optionID: String, for slot: SlotID) async -> ActionResult

    /// Запустить DisplayLink Manager (по нажатию владельца, без захвата фокуса): без него мониторы DisplayLink не появляются.
    func startDisplayLink() async -> ActionResult

    /// Установить DisplayLink Manager (только по нажатию владельца): PANO скачивает официальный установщик с сайта DisplayLink (Synaptics),
    /// проверяет подпись (DisplayLink Corp, заверен Apple) и открывает его — дальше человек проходит шаги «Установщика» macOS сам
    /// (лицензию принимает там же). Итог: `.done` — установщик открыт (установлен DisplayLink Manager будет позже, когда человек дойдёт
    /// до конца); `.nothingToDo` — уже установлен; `.refused` — скачать или проверить не вышло, открыта страница загрузок в браузере;
    /// `.failed` — причина словами: нет интернета, скачивание прервано или уже идёт, не открылась даже страница. `progress` — доля
    /// скачанного 0…1: только вперёд, не чаще 10 раз в секунду, может прийти не на главном потоке.
    func installDisplayLink(progress: @escaping @Sendable (Double) -> Void) async -> ActionResult

    /// «Спрятать» (по нажатию владельца): второй вход монитора — плитка холста с местом `slot` и `CanvasMonitor.duplicateOf` — становится
    /// видеоповтором оригинала насовсем; решение запоминается, и после сна PANO прячет его сама (при «Возвращать после сна», «Вернуть»).
    /// `.done` — спрятан; `.nothingToDo` — и так спрятан (решение запомнено); `.refused` — не второй вход или идёт другое действие;
    /// `.failed` — macOS не спрятала (ничего не запомнено).
    func hideDuplicate(_ slot: SlotID) async -> ActionResult

    /// «Это другой монитор»: запомнить, что плитка `slot` — не второй вход; экраны не меняются.
    func notDuplicate(_ slot: SlotID) async -> ActionResult

    /// «Показать» (в «Настройках»): снять повтор со спрятанного второго входа монитора `originalSlot` (`CanvasMonitor.hiddenDuplicate`)
    /// и запомнить «не прятать».
    func showDuplicate(_ originalSlot: SlotID) async -> ActionResult
}

/// Слой окон: состояние и счётчики, призраки окон на экранах, сохранить / вернуть / отменить.
public protocol WindowControlling: Sendable {
    func stateUpdates() -> AsyncStream<WindowLayerState>

    /// Призраки окон профиля текущего набора по слотам (в долях экрана).
    func ghosts() async -> [WindowGhost]

    /// Рабочие столы каждого экрана, приложения на каждом столе и окна для холста (по последнему опросу, без нового).
    func desks() async -> DesksSnapshot

    /// Окно программы открыто (`true`) или закрыто: пока оно открыто, слой окон держит свежими столы и окна для холста
    /// (это дороже, поэтому без окна — не держит).
    func setDesksWatched(_ watched: Bool) async

    /// «Сохранить окна для этого набора». `pinned` — закрепить (по кнопке владельца); без него — обновить «последний хороший».
    func saveWindows(pinned: Bool) async -> ActionResult

    /// «Применить окна». `dryRun` — ничего не двигать, лишь сказать, сколько окон сдвинула бы.
    func restoreNow(dryRun: Bool) async -> WindowRestoreReport

    /// «Отменить»: вернуть окна, как были до последнего восстановления.
    func undo() async -> ActionResult

    /// Владелец перетащил призрак на холсте: запомнить новое положение окна в профиле.
    func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult

    /// Какие окна записаны для каждого набора (ключ — отпечаток набора).
    func profileInfo() async -> [WindowProfileInfo]

    /// Удалить окна набора вместе с его раскладкой.
    func deleteWindows(setID: String) async -> ActionResult

    /// «Запомнить как новую»: окна набора сейчас (все рабочие столы, как у «Запомнить») — новой расстановкой с этим именем; она
    /// становится выбранной. Набор экранов не подтверждён — отказ словами.
    func saveNewArrangement(named name: String) async -> ActionResult

    /// Выбрать расстановку (её вернут «Вернуть» и «Возвращать после сна»). Окна не двигает: это делает «Вернуть».
    func selectArrangement(_ id: String) async -> ActionResult

    /// Переименовать расстановку (пустое имя — отказ).
    func renameArrangement(_ id: String, to name: String) async -> ActionResult

    /// Удалить расстановку. Выбранной становится соседняя; последнюю удалить можно — тогда окна набора не запомнены.
    func deleteArrangement(_ id: String) async -> ActionResult

    /// «Перенести»: расстановки набора `setID` (прежние мониторы) — копиями в подтверждённый набор (`WindowLayerState.confirmedSetID`),
    /// у которого своих расстановок нет. Выбранной становится копия `arrangementID` (нажатая капсула), без него — копия выбранной у
    /// прежнего набора. Окна не двигает. `.done(count:)` — сколько перенесено; отказ — словами («у этих мониторов уже есть свои
    /// расстановки», «мониторы не совпадают с прежними — расстановки не подойдут»).
    func adoptArrangements(from setID: String, selecting arrangementID: String?) async -> ActionResult
}

/// Право «Универсальный доступ».
///
/// ⛔ Системный запрос — только `requestFromOwnerAction()`, и вызывает его одна кнопка в окне. Проба ничего не
/// показывает: это настоящее чтение окон Finder (одного `AXIsProcessTrusted` мало — у залипшего права он врёт).
public protocol PermissionChecking: Sendable {
    func probe() async -> PermissionState

    /// Показать системный запрос права. Только из обработчика нажатия владельца.
    @MainActor func requestFromOwnerAction()

    /// Открыть Настройки → Универсальный доступ (по нажатию владельца).
    @MainActor func openAccessibilitySettings()
}

public extension PermissionChecking {
    @MainActor func openAccessibilitySettings() {
        NSWorkspace.shared.open(PermissionLinks.accessibilityPane)
    }
}

/// «Открывать при входе в Mac» (системный список объектов входа).
@MainActor
public protocol LoginItemControlling: AnyObject {
    var state: LoginItemState { get }
    func set(_ on: Bool)
    /// Перечитать у системы: владелец мог переключить в Системных настройках.
    func refresh()
    /// Открыть «Системные настройки → Основные → Объекты входа» (только по нажатию владельца): там разрешают запуск при входе.
    func openSettings()
}

public extension LoginItemControlling {
    func openSettings() {
        NSWorkspace.shared.open(LoginItemLinks.settings)
    }
}

/// Ссылки на системные настройки входа.
public enum LoginItemLinks {
    /// Системные настройки → Основные → Объекты входа.
    public static let settings = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
}

/// Где хранятся настройки окна (автовосстановление, паузы).
public protocol SettingsStoring: Sendable {
    func load() -> AppSettingsValues
    func save(_ values: AppSettingsValues)
}

/// Часы модели: «сейчас» и сон. В тестах — ручные (`ManualClock` из `MonitorCore`), в программе — системные.
public struct TimeSource: Sendable {
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }

    public static let system = TimeSource(now: { Date() }, sleep: { try await Task.sleep(for: $0) })
}
