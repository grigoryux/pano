import Foundation
import MonitorCore
import Observation

// ═══════════════════════════════════════════════════════════════════════════════
// Модель приложения: склеивает службы (экраны, окна, право, вход при загрузке, настройки), выводит общее
// состояние (`RestoreStatus`), хранит выбранную панель и чек-лист прав. Вид только читает её и по нажатию просит
// сделать (`perform`); из `body` службы не вызываются никогда.
//
// Слои экранов и окон модель не знает: только порты (`Ports.swift`). Поэтому всё проверяется на подставных службах.
// Три «выхода к владельцу» (выйти на передний план, открыть окно, выйти из программы) — замыкания, которые ставит
// оболочка приложения; в тестах они пусты, и ни одно нажатие не трогает экран.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Observable
public final class AppModel {
    // MARK: Службы
    let displays: any DisplayControlling
    let windows: any WindowControlling
    let permissions: any PermissionChecking
    let loginItem: any LoginItemControlling
    let settingsStore: any SettingsStoring
    let time: TimeSource
    let installedCheck: (@Sendable () -> InstalledUpdate?)?
    /// Живой слой затемнения экранов; `nil` — затемнения нет (тесты без него, листы состояний).
    let dimmer: (any DimmingControlling)?
    /// Живая скорость курсора выше максимума; `nil` — слоя нет (тесты без него, листы состояний).
    let pointerSpeed: (any PointerSpeedControlling)?

    // MARK: Выходы к владельцу (ставит оболочка приложения)
    /// Выйти на передний план. В программе — `OwnerAction.bringForward`; в тестах пусто.
    @ObservationIgnored public var activateApp: @MainActor () -> Void = {}
    /// Открыть единственное окно (сцена `Window`); ставит вид, у которого есть `openWindow`.
    @ObservationIgnored public var windowOpener: (@MainActor () -> Void)?
    /// Подменённая открывалка окна (тесты панели из строки меню): панель ставит свою открывалку в момент нажатия, и без подмены
    /// тест не узнал бы, дошло ли нажатие «Открыть окно».
    @ObservationIgnored public var windowOpenerOverride: (@MainActor () -> Void)?
    /// Перезапуск: помощник открывает новую копию после нашего выхода. `false` — не получилось, программа остаётся.
    @ObservationIgnored public var relauncher: (@MainActor () -> Bool)?
    /// Выйти из программы.
    @ObservationIgnored public var quitHandler: @MainActor () -> Void = {}
    /// Часовой пояс для «сегодня в 15:30» (в тестах и на листах задан явно).
    @ObservationIgnored public var timeZone: TimeZone = .current
    /// «0.1.0 (12)» — версия работающей программы; ставит оболочка. Нет — строка в настройках не показывается.
    @ObservationIgnored public var versionText: String?
    /// Значки приложений из системы (ставит оболочка; в тестах значков нет — вид рисует запасной знак).
    @ObservationIgnored public var icons: any AppIconProviding = NoAppIcons.shared
    /// Обои мониторов для макета стола (ставит оболочка; в тестах обоев нет — экраны ровного цвета).
    @ObservationIgnored public var wallpapers: any WallpaperProviding = NoWallpapers.shared
    /// Как программа называется в списке системных настроек («Monitor», у отладочной сборки другое имя); ставит оболочка.
    /// Нужно тексту права: «включите Monitor в списке…».
    @ObservationIgnored public var appName = "PANO"

    // MARK: Состояние
    public internal(set) var displayState = DisplayLayerState(status: .idle, hasProfile: false, setIsComplete: false)
    public internal(set) var windowState = WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false)
    public internal(set) var permission: PermissionState = .unknown
    /// Идёт проба права.
    public internal(set) var isProbingPermission = false
    public internal(set) var canvas: MonitorsCanvasModel = .empty
    public internal(set) var profiles: [ProfileRow] = []
    public internal(set) var login = LoginItemState(enabled: false)
    public internal(set) var settings = AppSettingsValues()
    public internal(set) var installedUpdate: InstalledUpdate?
    public internal(set) var relaunching = false
    /// «Сейчас» модели: обновляется при каждом событии и раз в секунду, пока на экране «Ждём TriFold-R · 7 с».
    public internal(set) var now: Date
    /// Что выполняется по нажатию владельца; пока не `nil` — остальные действия не запускаются.
    public internal(set) var activity: Activity?
    public internal(set) var banner: Banner?
    /// Что сделано последним и чем кончилось: меню показывает это строкой 10 минут (окна при этом может не быть).
    public internal(set) var lastAction: LastAction?
    /// Результат «Показать, что изменится» — и того же сухого прогона, пока мышь над «Вернуть» (`beginReturnPreview`): макет показывает,
    /// куда встанут окна.
    public internal(set) var preview: ChangePreview?
    /// Почему окна макета стоят там, куда их вернут, а не там, где они сейчас (`stageShowsReturned`).
    public internal(set) var stageReturn: StageReturn?
    /// Снимок стола летит с макета в карточку профиля: «Запомнить» сработало (`flySnapshot`). Долетел и растворился, или окно закрыли, — `nil`.
    public internal(set) var snapshotFlight: SnapshotFlight?
    @ObservationIgnored var snapshotCounter = 0
    /// Какие окна не вернул последний возврат по нажатию («Вернуть», карточка профиля, «Только окна») и почему — список «Не вернула N окон»
    /// под профилями. Пусто — всё вернулось или показывать нечего. Снимается следующим возвратом, «Отменить», «Запомнить», сменой
    /// выбранного профиля и когда мониторы сменились (сон, переподключение): про другие мониторы итог уже неправда.
    public internal(set) var lastMissing: [MissingWindow] = []
    /// Профиль, удаление которого ждёт подтверждения владельца. Подтвердить можно не раньше чем через `confirmationDelay` после
    /// появления вопроса (быстрый двойной щелчок по той же точке не должен стирать профиль). Вопрос снимается при смене панели,
    /// закрытии окна и когда удаление стало недоступно.
    public internal(set) var pendingDeletion: String? {
        didSet { pendingDeletionSince = pendingDeletion == nil ? nil : time.now() }
    }
    /// Проверка записи раскладки, ждущая подтверждения владельца: экраны на секунды сдвинутся, поэтому одного нажатия мало.
    /// Живёт по тем же правилам, что и `pendingDeletion`.
    public internal(set) var pendingWriteCheck: WriteCheck? {
        didSet { pendingWriteCheckSince = pendingWriteCheck == nil ? nil : time.now() }
    }
    /// Итог последней проверки записи (в этом запуске программы): только «работает» или «не удалось». Отказ («нужны две панели»)
    /// итогом не считается и прежний итог не вытесняет.
    public internal(set) var lastWriteCheck: WriteCheckRecord?
    public internal(set) var isWindowVisible = false
    /// Панель из строки меню открыта.
    public internal(set) var isPanelVisible = false
    /// Стол где-то показан — в окне или в панели из строки меню. Пока показан, слой окон следит за столами, а обои, окна на макете и число
    /// окон не на месте — свежие; спрятано и то и другое — ничего этого программа не читает.
    public var isDeskShown: Bool { isWindowVisible || isPanelVisible }
    /// Расстановка, удаление которой ждёт подтверждения (те же правила, что у `pendingDeletion`).
    public internal(set) var pendingArrangementDeletion: String? {
        didSet { pendingArrangementDeletionSince = pendingArrangementDeletion == nil ? nil : time.now() }
    }
    @ObservationIgnored var pendingArrangementDeletionSince: Date?
    /// Расстановка, которую переименовывают (поле имени в строке), и набираемое имя.
    public internal(set) var renamingArrangement: String? {
        didSet { if renamingArrangement != oldValue { renamingArrangementSince = renamingArrangement == nil ? nil : time.now() } }
    }
    @ObservationIgnored var renamingArrangementSince: Date?
    public var arrangementDraft = ""
    /// Чья карточка профиля открыла меню «···» (`nil` — меню закрыто): «Запомнить сюда», «Переименовать…», «Удалить профиль» с вопросом.
    /// Меню рисует сама страница поверх себя, а не системный поповер: тот — отдельное окно (у невидимого окна тестов он вышел бы на экран
    /// владельца, и его пункты не нажать настоящим нажатием).
    public internal(set) var profileMenu: String?
    /// Когда меню «···» закрылось (по часам модели): второй щелчок двойного по пункту попал бы в карточку под меню и включил бы чужой
    /// профиль — нажатия на карточки раньше `confirmationDelay` после этого не принимаются.
    @ObservationIgnored var profileMenuClosedAt: Date?
    /// Карточка «Новый профиль» открыла поле имени.
    public internal(set) var newProfileOpen = false
    /// Набираемое имя нового профиля (пустое — имя по порядку: «Третий»).
    public var newProfileDraft = ""
    /// Набор мониторов, про который открыты вопросы профилей (удаление, имя, меню, новый профиль) и список «Не вернула N окон»: стал
    /// другим — они уже не про то, что на странице (`dropStaleArrangementQuestions`).
    @ObservationIgnored var arrangementQuestionsSet: String?
    /// С каким профилем сейчас что-то делают по нажатию и что (его карточка говорит «Включаю…», «Возвращаю…», «Запоминаю…»).
    public internal(set) var applyingArrangement: ArrangementApply?
    /// Какая карточка только что стала выбранной нажатием и когда: второй щелчок двойного по ней же (раньше `confirmationDelay`) «Вернуть»
    /// не запускает.
    @ObservationIgnored var arrangementAppliedAt: (id: String, at: Date)?
    /// Сухой прогон «куда встанут окна», пока мышь над «Вернуть»: ждёт короткую паузу (`returnPreviewDelay`) и считает. Снимается уходом
    /// мыши (`endReturnPreview`).
    @ObservationIgnored var returnPreviewTask: Task<Void, Never>?
    /// Тот же прогон, пока он не закончился (даже снятый уходом мыши): слой окон держит его до конца, и «Вернуть» сразу за ним получило бы
    /// «возврат уже идёт» — действия по нажатию сначала дожидаются его (`exclusive`).
    @ObservationIgnored var returnPreviewInFlight: Task<Void, Never>?
    /// Показанное «куда встанут окна» — от наведения на «Вернуть» (его снимает уход мыши), а не от кнопки «Что изменится».
    @ObservationIgnored var previewFromHover = false
    /// Окна по наборам мониторов, как их отдал слой окон (у набора, по которому он работает сейчас, — `isCurrent`): из них — карточки
    /// профилей текущего набора и профили прежних мониторов для «Взять».
    public internal(set) var windowProfiles: [WindowProfileInfo] = []
    /// Разрешения подключённых экранов по местам: перечитываются при открытии окна, после смены разрешения и когда экраны сменились.
    public internal(set) var modeOptions: [SlotID: [DisplayModeOption]] = [:]
    /// Экран, которому сейчас ставят разрешение (у его списка — «Меняю разрешение…»).
    public internal(set) var changingModeSlot: SlotID?
    /// Какие экраны и какого размера были, когда читались разрешения (`modeOptionsKeyNow`).
    @ObservationIgnored var modeOptionsKey: [SlotID: CGSize]?

    // MARK: Настройка DisplayLink (новый Mac)
    /// Установщик DisplayLink Manager скачан и открыт в этом запуске: пока его не прошли, окно говорит «Пройдите шаги установщика».
    public internal(set) var displayLinkInstallerOpened = false
    /// Сколько скачано (0…1), пока идёт «Установить».
    public internal(set) var displayLinkDownload: Double?
    /// DisplayLink Manager запущен, адаптер подключён, а монитор через DisplayLink так и не появился дольше `displayLinkPictureGrace`.
    public internal(set) var displayLinkNoPicture = false
    @ObservationIgnored var displayLinkNoPictureSince: Date?
    /// Монитор через DisplayLink в этом запуске уже показывался: значит, разрешение есть, и пропажа — это провод или сон, а не настройка.
    @ObservationIgnored var displayLinkPictureSeen = false
    /// Когда на холсте появился безымянный внешний монитор (`updateNamelessMonitor`): «не узнан» — только если он простоял
    /// `namelessMonitorGrace`. Таймер по истечении срока обновляет часы модели, чтобы сообщение сменилось само.
    @ObservationIgnored var namelessMonitorSince: Date?
    @ObservationIgnored var namelessMonitorTimer: Task<Void, Never>?
    /// Открыть раздел «Системных настроек» (по нажатию владельца). В программе его ставит оболочка, в тестах — пусто или запись вызовов.
    @ObservationIgnored public var openSystemSettings: @MainActor (URL) -> Void = { _ in }

    public var selectedPane: Pane = .now {
        didSet {
            if selectedPane != .now { inspectorPane = selectedPane }
            if oldValue != selectedPane { paneChanged() }
        }
    }
    /// Что показывает правая панель: последняя открытая (при закрытии панель доигрывает её, а не мигает главной страницей).
    public internal(set) var inspectorPane: Pane = .settings
    /// Какой стол показывает плитка экрана, если владелец выбрал не открытый (точкой под плиткой или строкой карточки). Нет записи —
    /// плитка показывает открытый стол. Сбрасывается, когда выбранный стол стал открытым или пропал, и когда окно закрыли.
    public internal(set) var viewedDesktops: [SlotID: String] = [:]

    /// В настройках раскрыт блок «Для тонкой настройки» (отдельные действия, проверка записи, паузы). Свёрнутый блок вопросов не держит:
    /// «Начать?» из проверки записи не должна дожидаться за закрытой дверью.
    public var settingsAdvancedOpen = false {
        didSet { if oldValue, !settingsAdvancedOpen { pendingWriteCheck = nil } }
    }

    // MARK: Задачи (не наблюдаются)
    @ObservationIgnored var started = false
    @ObservationIgnored var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored var tickerTask: Task<Void, Never>?
    @ObservationIgnored var permissionWatch: Task<Void, Never>?
    @ObservationIgnored var windowWatch: Task<Void, Never>?
    @ObservationIgnored var installedWatch: Task<Void, Never>?
    @ObservationIgnored var bannerTask: Task<Void, Never>?
    @ObservationIgnored var lastActionTask: Task<Void, Never>?
    @ObservationIgnored var reloadTask: Task<Void, Never>?
    /// Номер последнего начатого перечитывания стола и номер того, чей ответ показан: начатое раньше, но закончившее позже, показанного
    /// не перетирает (окна макета уехали бы на прежние места и вернулись).
    @ObservationIgnored var canvasReloadStarted = 0
    @ObservationIgnored var canvasReloadShown = 0
    @ObservationIgnored var bootstrapTask: Task<Void, Never>?
    @ObservationIgnored var actionTasks: [UUID: Task<Void, Never>] = [:]
    /// Фоновое перечитывание при появлении окна и смене панели: `stop()` отменяет их вместе с остальными.
    @ObservationIgnored var backgroundTasks: [UUID: Task<Void, Never>] = [:]
    /// Когда появился вопрос (по часам модели): ответ раньше `confirmationDelay` не принимается.
    @ObservationIgnored var pendingDeletionSince: Date?
    @ObservationIgnored var pendingWriteCheckSince: Date?
    /// Хвост цепочки передач настроек слою экранов: каждая следующая ждёт предыдущую.
    @ObservationIgnored var configPush: Task<Void, Never>?
    /// Цепочка «окно открыто / закрыто» для слоя окон (`pushDesksWatch`).
    @ObservationIgnored var desksWatchPush: Task<Void, Never>?
    @ObservationIgnored var bannerCounter = 0
    /// Затемнение менялось, пока тянули ползунок, и ещё не записано в файл настроек.
    @ObservationIgnored var dimmingNeedsSave = false
    /// «Стекло окна» менялось, пока тянули ползунок, и ещё не записано.
    @ObservationIgnored var windowGlassNeedsSave = false
    /// Прибавка скорости курсора менялась, пока тянули ползунок, и ещё не записана.
    @ObservationIgnored var pointerSpeedNeedsSave = false
    /// Что ступень скорости курсора в системе сейчас (итог слоя; пока слоя нет или выбор выключен — `.off`).
    public internal(set) var pointerSpeedState: PointerSpeedState = .off
    /// Передача выбора слою идёт; выбор мог смениться, пока слой отвечал, — тогда цикл передаёт ещё раз, уже последний.
    @ObservationIgnored var pointerSpeedTask: Task<Void, Never>?
    @ObservationIgnored var pointerSpeedDirty = false
    /// Номер цикла передачи: хвост отменённого цикла не должен стереть ручку нового (как `permissionWatchGeneration`).
    @ObservationIgnored var pointerSpeedGeneration = 0
    /// Выход начат (`stopPointerSpeed`): окно ещё отзывается на нажатия, но ступень больше не ставится.
    @ObservationIgnored var pointerSpeedStopped = false
    /// Сверка ступени с системой раз в несколько секунд (после сна и смены ползунка в «Системных настройках» система возвращает своё).
    @ObservationIgnored var pointerSpeedWatch: Task<Void, Never>?
    @ObservationIgnored var permissionWatchGeneration = 0

    public init(
        displays: any DisplayControlling,
        windows: any WindowControlling,
        permissions: any PermissionChecking,
        loginItem: any LoginItemControlling,
        settings: any SettingsStoring = MemorySettingsStore(),
        time: TimeSource = .system,
        installedCheck: (@Sendable () -> InstalledUpdate?)? = nil,
        dimmer: (any DimmingControlling)? = nil,
        pointerSpeed: (any PointerSpeedControlling)? = nil
    ) {
        self.displays = displays
        self.windows = windows
        self.permissions = permissions
        self.loginItem = loginItem
        self.settingsStore = settings
        self.time = time
        self.installedCheck = installedCheck
        self.dimmer = dimmer
        self.pointerSpeed = pointerSpeed
        self.now = time.now()
    }

    // MARK: Производное состояние

    /// Общее состояние для значка, меню и окна.
    public var status: RestoreStatus {
        RestoreStatus.derive(RestoreInputs(
            permission: permission, display: displayState.status, windows: windowState.status, autoRestore: settings.autoRestore
        ))
    }

    public var presentation: StatusPresentation {
        StatusPresenter.present(
            status, now: now, timeZone: timeZone, autoRestore: settings.autoRestore, misplacedWindows: shownMisplacedWindows,
            missing: missingScreen, setup: displayLinkSetup, duplicate: duplicateScreen, carryOver: carryOverOffer)
    }

    /// Окна не на своих местах — только пока стол показан: тогда слой окон следит за столами и число свежее. Спрятан — слой окна не держит
    /// (только раскладку столов), и заголовок говорит без числа, а не по старому снимку.
    var shownMisplacedWindows: Int { isDeskShown ? canvas.desks.misplacedOnOpenDesktops : 0 }

    /// Второй вход монитора, о котором не решено, — для состояния: чей он и где его плитка. Спрятанный по решению, но показанный macOS
    /// снова, сюда не попадает: вопроса к владельцу нет, PANO спрячет его сама.
    var duplicateScreen: StatusPresenter.DuplicateScreen? {
        guard let tile = undecidedDuplicate, let name = undecidedDuplicateName else { return nil }
        return StatusPresenter.DuplicateScreen(name: name, slot: tile.slot)
    }

    /// Профили прежних мониторов для «Новые мониторы · Взять …?».
    var carryOverOffer: StatusPresenter.CarryOverOffer? {
        carryOverSource.map { StatusPresenter.CarryOverOffer(setID: $0.setID, names: $0.arrangements.map(\.name)) }
    }

    public var actionContext: ActionContext {
        ActionContext(
            permission: permission,
            autoRestore: settings.autoRestore,
            hasLayoutProfile: displayState.hasProfile,
            hasWindowProfile: windowState.hasProfile,
            canUndo: windowState.canUndo,
            setIsComplete: displayState.setIsComplete,
            updateAvailable: installedUpdate != nil,
            updateVersion: installedUpdate?.version,
            // Занятость — из состояний самих слоёв, а не из общего состояния: там отказы выше работы и прячут чужую занятость.
            displayBusy: displayState.status.isBusy,
            windowsBusy: windowState.status.isBusy,
            savedLayoutWaitsForScreens: canvas.monitors.contains { $0.isGhost },
            lastAction: lastAction,
            monitorUnrecognized: missingScreen?.unrecognized == true,
            duplicateUndecided: undecidedDuplicate != nil
        )
    }

    /// Какие действия сейчас можно нажать (меню и окно берут отсюда одно и то же).
    public var availability: ActionAvailability {
        ActionAvailability.make(status: status, context: actionContext)
    }

    public var menuSpec: MenuSpec {
        MenuSpec.make(status: status, headline: panelHeadline, context: actionContext, timeZone: timeZone)
    }

    /// Почему кнопки группы «Мониторы» не нажимаются (нет — всё доступно). Кого не хватает — тот же, что у состояния:
    /// «„Вернуть“ заработает, когда подключится TriFold-R».
    public var layoutHint: String? {
        ActionHints.displays(status: status, context: actionContext, missing: missingScreen, duplicate: undecidedDuplicateName)
    }

    /// То же для группы «Окна».
    public var windowsHint: String? {
        ActionHints.windows(status: status, context: actionContext)
    }

    /// Строка «Доступ к окнам» в «Настройках».
    public var checklist: [PermissionRow] {
        PermissionChecklist.rows(for: permission, isChecking: isProbingPermission, appName: appName)
    }

    /// Профиль, ждущий подтверждения удаления.
    public var pendingDeletionRow: ProfileRow? {
        pendingDeletion.flatMap { id in profiles.first { $0.id == id } }
    }

    // MARK: Запуск и остановка

    /// Запускает подписки на службы и первичную загрузку. Повторный вызов ничего не делает.
    public func start() {
        guard !started else { return }
        started = true
        settings = settingsStore.load()
        login = loginItem.state
        startPointerSpeed()
        refreshClock()
        refreshInstalled()

        let displayStream = displays.stateUpdates()
        streamTasks.append(Task { [weak self] in
            for await state in displayStream {
                guard let self else { return }
                self.apply(display: state)
            }
        })
        let windowStream = windows.stateUpdates()
        streamTasks.append(Task { [weak self] in
            for await state in windowStream {
                guard let self else { return }
                self.apply(windows: state)
            }
        })
        bootstrapTask = Task { [weak self] in
            await self?.bootstrap()
        }
        startInstalledWatch()
        // Окно могло появиться раньше запуска (опросы без `started` не включаются): подхватываем его теперь.
        updatePolling()
    }

    /// Останавливает всё, что запущено `start()`.
    public func stop() {
        started = false
        for task in streamTasks + Array(actionTasks.values) + Array(backgroundTasks.values) { task.cancel() }
        streamTasks = []
        actionTasks = [:]
        backgroundTasks = [:]
        for task in [
            tickerTask, permissionWatch, windowWatch, installedWatch, bannerTask, lastActionTask, reloadTask, bootstrapTask, configPush,
            desksWatchPush, namelessMonitorTimer, pointerSpeedWatch, pointerSpeedTask, returnPreviewTask, returnPreviewInFlight,
        ] { task?.cancel() }
        returnPreviewTask = nil
        returnPreviewInFlight = nil
        pointerSpeedWatch = nil
        pointerSpeedTask = nil
        pointerSpeedGeneration += 1
        namelessMonitorTimer = nil
        namelessMonitorSince = nil
        tickerTask = nil
        permissionWatch = nil
        windowWatch = nil
        installedWatch = nil
        bannerTask = nil
        lastActionTask = nil
        reloadTask = nil
        bootstrapTask = nil
        configPush = nil
        desksWatchPush = nil
    }

    /// Первичная загрузка: настройки уходят слою экранов, проверяется право, читаются экраны и профили, а за ними — обои: первое же
    /// открытие окна или панели — сразу с ними, а не с пустыми экранами на полсекунды.
    func bootstrap() async {
        pushAutoRestore()
        pushTuning()
        await configPush?.value
        await recheckPermission()
        await reloadCanvas()
        await reloadProfiles()
        guard !Task.isCancelled else { return }
        wallpapers.prepare(for: canvas)
    }

    // MARK: События служб

    func apply(display state: DisplayLayerState) {
        displayState = state
        // Мониторы меняются (сон, переподключение, запись положения): итог прежнего «Вернуть» — уже про другое.
        if state.status.isBusy, !lastMissing.isEmpty { lastMissing = [] }
        stateChanged()
        scheduleReload()
    }

    func apply(windows state: WindowLayerState) {
        windowState = state
        // Сразу, не дожидаясь перечитанного списка: карточки на странице уже другого набора (`currentWindows`).
        dropStaleArrangementQuestions()
        stateChanged()
        scheduleReload()
    }

    func stateChanged() {
        refreshClock()
        updateTicker()
        dropStaleQuestions()
    }

    func refreshClock() {
        now = time.now()
    }

    /// Холст и профили перечитываются после каждого изменения состояния (склеивая подряд идущие изменения); пока окно открыто — и
    /// разрешения: после «Вернуть» или переподключения «сейчас» могло стать другим режимом того же размера (чёткий и нечёткий).
    func scheduleReload() {
        guard started else { return }
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            await self?.reloadCanvas()
            if Task.isCancelled { return }
            await self?.reloadProfiles()
            if Task.isCancelled { return }
            if self?.isWindowVisible == true { await self?.reloadModeOptions() }
        }
    }

    func reloadCanvas() async {
        canvasReloadStarted += 1
        let pass = canvasReloadStarted
        async let monitors = displays.currentMonitors()
        async let ghosts = windows.ghosts()
        async let desks = windows.desks()
        let (shown, ghostList, deskList) = await (monitors, ghosts, desks)
        guard !Task.isCancelled, pass > canvasReloadShown else { return }
        canvasReloadShown = pass
        // Не менять значение, когда оно то же: опрос раз в 4 с иначе перерисовывал бы страницу впустую.
        let fresh = MonitorsCanvasModel(monitors: shown.monitors, ghosts: ghostList, desks: deskList, displayLink: shown.displayLink)
        if fresh != canvas { canvas = fresh }
        if isDeskShown { wallpapers.refresh(for: canvas) }
        updateDisplayLinkPicture()
        updateNamelessMonitor()
        dropStalePreview()
        dropStaleViewedDesktops()
        applyDimming()
        reloadModeOptionsIfStale()
    }

    func reloadProfiles() async {
        async let display = displays.profiles()
        async let windowInfo = windows.profileInfo()
        let (summaries, info) = await (display, windowInfo)
        guard !Task.isCancelled else { return }
        if info != windowProfiles { windowProfiles = info }
        profiles = ProfileRow.merge(display: summaries, windows: info)
        if let pending = pendingDeletion, !profiles.contains(where: { $0.id == pending }) { pendingDeletion = nil }
        dropStaleArrangementQuestions()
    }

    // MARK: Секундные «тики»

    /// Пока на экране «Ждём TriFold-R · K с из 45», раз в секунду обновляется `now`; в остальных состояниях таймера нет.
    func updateTicker() {
        if status.isTimeDependent {
            guard tickerTask == nil else { return }
            tickerTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let sleep = self?.time.sleep else { return }
                    do { try await sleep(.seconds(1)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    self.refreshClock()
                    if !self.status.isTimeDependent {
                        self.tickerTask = nil
                        return
                    }
                }
            }
        } else {
            tickerTask?.cancel()
            tickerTask = nil
        }
    }

    // MARK: Окно и панель из строки меню

    /// Панель из строки меню открылась: стол на ней — как сейчас, а не как при прошлом открытии. Окно уже открыто — всё и так свежее.
    public func panelAppeared() {
        guard !isPanelVisible else { return }
        let wasShown = isDeskShown
        isPanelVisible = true
        refreshClock()
        refreshInstalled()
        guard !wasShown else { return }
        pushDesksWatch()
        background { model in
            await model.reloadCanvas()
            guard !Task.isCancelled else { return }
            await model.reloadProfiles()
            guard !Task.isCancelled else { return }
            await model.recheckPermission()
        }
        updatePolling()
    }

    public func panelDisappeared() {
        guard isPanelVisible else { return }
        isPanelVisible = false
        // Ползунок яркости могли бросить, не отпустив: недописанное пишется сейчас.
        persistDimming()
        // Панель закрылась, пока мышь была над её «Вернуть»: ухода мыши уже не будет, а макет в открытом окне так и показывал бы окна на
        // местах, хотя они не там.
        endReturnPreview()
        guard !isWindowVisible else { return }
        pushDesksWatch()
        updatePolling()
    }

    /// Окно появилось на экране: «сейчас» обновляется, данные перечитываются, опросы включаются.
    public func windowAppeared() {
        isWindowVisible = true
        pushDesksWatch()
        // «Сейчас» обновляется событиями слоёв и секундным тиком лишь пока идёт ожидание; в тихий день оно могло отстать на часы,
        // и «Мониторы запомнены сегодня в 15:30» на панели «Профили» после полуночи стало бы неправдой.
        refreshClock()
        refreshInstalled()
        loginItem.refresh()
        login = loginItem.state
        background { model in
            await model.reloadCanvas()
            guard !Task.isCancelled else { return }
            await model.reloadProfiles()
            guard !Task.isCancelled else { return }
            await model.reloadModeOptions()
            guard !Task.isCancelled else { return }
            await model.recheckPermission()
        }
        updatePolling()
    }

    public func windowDisappeared() {
        isWindowVisible = false
        // Окно закрыли с клавиатуры, пока мышь была над «Вернуть»: ухода мыши уже не будет, а открытое снова окно показывает, как всё стоит.
        endReturnPreview()
        snapshotFlight = nil
        // Окно закрыто — вопросы «Начать?» и «Удалить?» остаются без хозяина: при следующем открытии их не должно быть.
        dropQuestions()
        // Выбранный на плитке неоткрытый стол — тоже: открыв окно снова, владелец видит то, что на экранах сейчас.
        viewedDesktops = [:]
        // Ползунок могли бросить, не отпустив (клавиатура, озвучка): недописанное пишется сейчас.
        persistDimming()
        persistWindowGlass()
        persistPointerSpeed()
        pushDesksWatch()
        updatePolling()
    }

    func paneChanged() {
        refreshClock()
        // Ушли с панели — вопрос, заданный на ней, снимается: вернувшись, владелец не должен найти «Начать» или «Забыть» ждущими с прошлого
        // раза. Страница при этом остаётся на месте: поле имени профиля на карточке не пропадает, а меню «···» закрывается (нажатие ушло
        // мимо него).
        pendingDeletion = nil
        pendingWriteCheck = nil
        if profileMenu != nil { closeProfileMenu() }
        switch selectedPane {
        // Строка «Доступ к окнам» в «Настройках» — свежая: право могли выдать или сбросить, пока окно было закрыто.
        case .settings: background { await $0.recheckPermission() }
        case .now: break
        }
        updatePolling()
    }

    /// Запускает фоновую работу, которую `stop()` отменит. Остановленная (не запущенная) модель фоновых задач не заводит.
    /// Прежние задачи не отменяются: проба права, начатая в «Настройках», должна закончиться, даже если владелец уже закрыл их.
    func background(_ body: @escaping @MainActor (AppModel) async -> Void) {
        guard started else { return }
        let id = UUID()
        backgroundTasks[id] = Task { [weak self] in
            guard let self else { return }
            await body(self)
            self.backgroundTasks.removeValue(forKey: id)
        }
    }

    /// Опросы живут, только пока стол показан (окно или панель из строки меню): стол (экраны, окна, рабочие столы) и тихая проверка права —
    /// раз в 4 с, право, пока открыты «Настройки» со строкой «Доступ к окнам», — раз в 2 с до 2 минут. Остановленная модель опросов не
    /// заводит (иначе они пережили бы `stop()` и никто их не отменил бы).
    func updatePolling() {
        guard started else { return }
        // Владелец переключает рабочие столы и двигает окна, а слои сообщают об этом не событием, а при следующем своём опросе:
        // без перечитывания макет и модули мониторов показывали бы вчерашнее.
        let wantsWatch = isDeskShown
        if wantsWatch, windowWatch == nil {
            windowWatch = Task { [weak self] in
                while !Task.isCancelled {
                    guard let sleep = self?.time.sleep else { return }
                    do { try await sleep(.seconds(4)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    await self.reloadCanvas()
                    // Право могли выдать прямо в «Системных настройках», не открывая «Настройки» PANO: пока стол показан и доступа нет,
                    // оно перепроверяется тихо (без системного запроса), и «Нужен доступ к окнам» уходит сам.
                    if self.permission != .granted, !Task.isCancelled { await self.recheckPermission() }
                }
            }
        } else if !wantsWatch {
            windowWatch?.cancel()
            windowWatch = nil
        }
        if isWindowVisible, selectedPane == .settings, permission == .notGranted || permission == .grantedToEarlierBuild, permissionWatch == nil {
            startPermissionWatch()
        }
    }

    // MARK: Право

    /// Тихая проверка права: ничего не показывает и системный запрос не вызывает. `showsProgress` — владелец сам нажал
    /// «Проверить»: на время пробы строка чек-листа говорит «Проверяю…». Фоновые опросы строку не трогают: иначе кнопки в
    /// ней пропадали бы на время каждой пробы раз в две секунды, как раз когда владелец тянется нажать «Выдать доступ…».
    public func recheckPermission(showsProgress: Bool = false) async {
        if showsProgress { isProbingPermission = true }
        let state = await permissions.probe()
        if showsProgress { isProbingPermission = false }
        guard !Task.isCancelled, state != permission else { return }
        permission = state
        stateChanged()
    }

    /// После запроса или открытия настроек владелец переключает право в системе: проверяем раз в 2 с, до 2 минут
    /// или пока право не выдано.
    func startPermissionWatch() {
        permissionWatch?.cancel()
        permissionWatchGeneration += 1
        let generation = permissionWatchGeneration
        permissionWatch = Task { [weak self] in
            var waited = 0
            while !Task.isCancelled, waited < 120 {
                guard let sleep = self?.time.sleep else { return }
                do { try await sleep(.seconds(2)) } catch { return }
                waited += 2
                guard let self, !Task.isCancelled else { return }
                await self.recheckPermission()
                if self.permission == .granted { break }
            }
            // Свой опрос закончился (а не вытеснен новым): освободить место.
            if let self, self.permissionWatchGeneration == generation { self.permissionWatch = nil }
        }
    }

    // MARK: Установленная копия

    func refreshInstalled() {
        installedUpdate = installedCheck?()
    }

    func startInstalledWatch() {
        guard installedCheck != nil else { return }
        installedWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let sleep = self?.time.sleep else { return }
                do { try await sleep(.seconds(30)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.refreshInstalled()
            }
        }
    }

    // MARK: Баннер

    /// Показывает итог действия на 8 секунд (`sticky` — пока владелец сам не закроет) и запоминает его для строки в меню. `toast: false` —
    /// итог уже виден на странице (список «Не вернула N окон» под профилями): всплывающим сообщением он не повторяется, прежнее исчезающее
    /// сообщение убирается (оно было бы про другое; закрепляемое владелец закроет сам), а строка «Последнее действие» в меню остаётся.
    func show(_ message: (text: String, tone: StatusTone), sticky: Bool = false, toast: Bool = true) {
        bannerCounter += 1
        let id = bannerCounter
        guard toast else {
            if banner?.sticky != true {
                bannerTask?.cancel()
                bannerTask = nil
                banner = nil
            }
            remember(message, id: id)
            return
        }
        bannerTask?.cancel()
        bannerTask = nil
        let banner = Banner(id: id, text: message.text, tone: message.tone, sticky: sticky)
        self.banner = banner
        if !sticky {
            bannerTask = Task { [weak self] in
                guard let sleep = self?.time.sleep else { return }
                do { try await sleep(.seconds(8)) } catch { return }
                guard let self, !Task.isCancelled, self.banner?.id == banner.id else { return }
                self.banner = nil
            }
        }
        remember(message, id: id)
    }

    /// Запоминает итог как «последнее действие» на 10 минут: действие из меню при закрытом окне иначе не оставило бы следа.
    /// Строка исчезает сама (таймер на часах модели), чтобы меню перестроилось, а не висело старым.
    func remember(_ message: (text: String, tone: StatusTone), id: Int) {
        let action = LastAction(id: id, text: message.text, tone: message.tone, at: time.now())
        lastAction = action
        lastActionTask?.cancel()
        lastActionTask = Task { [weak self] in
            guard let sleep = self?.time.sleep else { return }
            do { try await sleep(.seconds(LastAction.lifetime)) } catch { return }
            guard let self, !Task.isCancelled, self.lastAction?.id == action.id else { return }
            self.lastAction = nil
        }
    }

    public func dismissBanner() {
        bannerTask?.cancel()
        bannerTask = nil
        banner = nil
    }

    public func dismissPreview() {
        previewFromHover = false
        preview = nil
    }
}

/// Почему окна макета стоят там, куда их вернут.
public enum StageReturn: Sendable, Equatable {
    /// Мышь над «Вернуть».
    case hovering
    /// Возврат по нажатию идёт: места держатся, пока столы не перечитаны, — иначе окна макета дёрнулись бы назад и снова вперёд.
    case working
}

/// Снимок стола, который летит с макета в карточку профиля. Номер растёт с каждым снимком.
public struct SnapshotFlight: Sendable, Equatable, Identifiable {
    public var id: Int
    public var profileID: String
    /// Окна на картинке карточки до «Запомнить»: пока снимок в пути, на ней ещё прежний стол, новый привозит он.
    public var before: [ArrangementWindow]
    /// Снимок лёг на карточку и закрывает её картинку: под ним она уже новая.
    public var landed = false

    public init(id: Int, profileID: String, before: [ArrangementWindow] = []) {
        self.id = id
        self.profileID = profileID
        self.before = before
    }
}

/// Итог «Показать, что изменится»: разница раскладки экранов и сухой прогон окон.
public struct ChangePreview: Sendable, Equatable {
    /// `nil` — сравнивать не с чем (раскладка для набора не сохранена).
    public var layout: LayoutDiff?
    /// Сухой прогон окон; `nil` — не делали (нет права или окна не записаны).
    public var windows: WindowRestoreReport?
    public var createdAt: Date
    /// Какие экраны были подключены, когда считали. Набор сменился — карточка устарела и убирается. Пусто — не сверять.
    public var screens: Set<SlotID>

    public init(layout: LayoutDiff?, windows: WindowRestoreReport?, createdAt: Date, screens: Set<SlotID> = []) {
        self.layout = layout
        self.windows = windows
        self.createdAt = createdAt
        self.screens = screens
    }
}
