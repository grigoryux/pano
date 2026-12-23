import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Модель с заданным состоянием — для листов снимков и тестов видов: службы подставные, ничего не запускается
// (`start()` не вызывается), все значения выставлены сразу и остаются как есть. Доступ `package`: пользуется
// `monitor-snap` из того же пакета.
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    /// Что показать на листе. Умолчания — спокойный день: всё на месте, право выдано, четыре экрана.
    package struct Showcase {
        package var display = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true)
        package var windows = WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false
        )
        package var permission: PermissionState = .granted
        package var isProbingPermission = false
        package var canvas = MonitorFixtures.withWindows
        package var profiles: [ProfileRow] = ProfileRow.merge(display: MonitorFixtures.profiles(), windows: MonitorFixtures.windowProfiles())
        /// Окна по наборам, как их отдал бы слой окон; `nil` — те, что у строк `profiles` (лист без строк — без профилей).
        package var windowProfiles: [WindowProfileInfo]?
        package var login = LoginItemState(enabled: true)
        package var settings = AppSettingsValues(autoRestore: true)
        /// Что слой скорости курсора ответил (листу нужен итог, самого слоя в витрине нет).
        package var pointerSpeed: PointerSpeedState = .off
        package var installedUpdate: InstalledUpdate?
        package var versionText: String? = "0.1.0 (12)"
        package var now = MonitorFixtures.referenceNow
        package var timeZone = MonitorFixtures.timeZone
        package var activity: Activity?
        package var banner: Banner?
        package var lastAction: LastAction?
        package var preview: ChangePreview?
        package var pendingDeletion: String?
        package var pendingWriteCheck: WriteCheck?
        package var lastWriteCheck: WriteCheckRecord?
        package var pane: Pane = .now
        /// Какой неоткрытый стол показывает плитка экрана (как будто владелец нажал точку).
        package var viewedDesktops: [SlotID: String] = [:]
        package var settingsAdvancedOpen = false
        package var windowVisible = true
        /// Открыта панель из строки меню (окно при этом может быть закрыто).
        package var panelVisible = false
        package var modeOptions = MonitorFixtures.modeOptions()
        package var pendingArrangementDeletion: String?
        package var renamingArrangement: String?
        package var arrangementDraft = ""
        /// С каким профилем сейчас что-то делают по нажатию (на его карточке «Включаю…»; вместе с `activity`). Чьи профили предложить
        /// взять (`carryOverSource`), поля нет: модель выводит это сама из мониторов, слоёв, окон по наборам и решённого в настройках.
        package var applyingArrangement: ArrangementApply?
        /// Окна, которые не вернул последний «Вернуть» (список «Не вернула N окон»).
        package var lastMissing: [MissingWindow] = []
        /// Открыто меню «···» этого профиля.
        package var profileMenu: String?
        /// Открыто поле «Новый профиль» с этим именем.
        package var newProfileDraft: String?

        package init() {}

        /// Выставляет входы так, чтобы общее состояние получилось заданным (обратная сторона `RestoreStatus.derive`).
        /// Нужно листам и тестам: «покажи окно в состоянии X» без ручной сборки слоёв.
        package mutating func setStatus(_ status: RestoreStatus) {
            display = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true)
            windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false)
            permission = .granted
            settings.autoRestore = true
            switch status {
            case .needsPermission(.notGranted): permission = .notGranted
            case .needsPermission(.grantedToEarlierBuild): permission = .grantedToEarlierBuild
            case .idle: break
            case .settling: display.status = .settling(since: now.addingTimeInterval(-2))
            case .restoring(let done, let total): display.status = .applying(done: done, total: total)
            case .applied(let at): display.status = .applied(at: at)
            case .paused: settings.autoRestore = false
            case .layoutDiffers(let changes):
                display.status = .differs(changes: changes)
                settings.autoRestore = false
            case .incompleteSet(let have, let want):
                display = DisplayLayerState(status: .incomplete(have: have, want: want), hasProfile: false, setIsComplete: false)
            case .assembling(let have, let want, let since):
                display = DisplayLayerState(status: .assembling(have: have, want: want, since: since), hasProfile: true, setIsComplete: false)
            case .partial(let placed, let total, let reasons):
                windows.status = .restored(placed: placed, total: total, reasons: reasons, at: now)
            case .noProfile:
                display = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)
            case .failed(.storeCorrupt): display.status = .storeCorrupt
            case .failed(.axUnresponsive): windows.status = .axUnresponsive
            case .failed(.displayLayer(let reason)): display.status = .unavailable(reason: reason)
            case .failed(.displayApplyFailed(let reason)): display.status = .degraded(reason: reason)
            case .failed(.windowLayer(let reason)): windows.status = .unavailable(reason: reason)
            }
        }

        /// Новый тройной монитор вместо прежнего — что владелец видит по шагам (07.11.2026).
        package enum NewMonitorsStep: String, CaseIterable, Sendable {
            /// «TriFold-M подключён дважды»: второй вход средней через DisplayLink не решён — «Новый профиль» и перенос ждут решения.
            case duplicate
            /// Второй вход спрятан, мониторы не запомнены: «Новые мониторы · Взять профили «Первая» и «Вторая»?».
            case carry
            /// Перенесено: мониторы запомнены, у нового набора свои «Первая» (выбрана) и «Вторая»; прежний набор остался.
            case carried
        }

        /// Входы шага `step`: мониторы, оба слоя, окна по наборам и наборы — те же заготовки, что у тестов слоёв; разрешения — новых панелей.
        package mutating func newMonitors(_ step: NewMonitorsStep) {
            canvas = step == .duplicate ? MonitorFixtures.duplicateSet : MonitorFixtures.replacedSet
            canvas.desks = MonitorFixtures.newTripleDesks()
            modeOptions = MonitorFixtures.newTripleModeOptions()
            switch step {
            case .duplicate, .carry:
                display = MonitorFixtures.replacedSetDisplay
                windows = MonitorFixtures.replacedSetWindowState
                windowProfiles = MonitorFixtures.replacedSetWindowProfiles()
                profiles = ProfileRow.merge(display: MonitorFixtures.replacedSetProfiles(), windows: MonitorFixtures.replacedSetWindowProfiles())
            case .carried:
                display = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true)
                windows = MonitorFixtures.carriedSetWindowState
                windowProfiles = MonitorFixtures.carriedSetWindowProfiles()
                profiles = ProfileRow.merge(display: MonitorFixtures.carriedSetProfiles(), windows: MonitorFixtures.carriedSetWindowProfiles())
            }
        }

        /// Три профиля у подключённого набора, как в макете владельца: «Работа» (выбран), «Вечер», «Монтаж».
        package mutating func threeProfiles() {
            let infos = MonitorFixtures.threeProfileWindowProfiles()
            windowProfiles = infos
            profiles = ProfileRow.merge(display: MonitorFixtures.profiles(), windows: infos)
        }

        /// Профилей у этих мониторов нет (и прежних, чьи можно взять, тоже): в блоке — только «Новый профиль».
        package mutating func noArrangements() {
            var infos = MonitorFixtures.windowProfiles()
            infos[0].arrangements = []
            windowProfiles = infos
            profiles = ProfileRow.merge(display: MonitorFixtures.profiles(), windows: infos)
        }
    }

    /// Модель на подставных службах с выставленным состоянием. Значков приложений в ней нет (запасной знак окна): настоящие значки из системы
    /// листы ставят себе сами (`model.icons = SystemAppIcons()`), а тесты видов — нет: у настоящих значков встречается чистый жёлтый
    /// (Заметки), и детектор «запрещающего знака» ImageRenderer принял бы его за брак.
    package static func showcase(_ configure: (inout Showcase) -> Void = { _ in }) -> AppModel {
        var values = Showcase()
        configure(&values)
        let fixedNow = values.now
        let model = AppModel(
            displays: FakeDisplayControl(),
            windows: FakeWindowControl(),
            permissions: FakePermissionChecker(values.permission),
            loginItem: FakeLoginItem(enabled: values.login.enabled),
            settings: MemorySettingsStore(values.settings),
            time: TimeSource(now: { fixedNow }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        )
        model.load(values)
        return model
    }

    package func load(_ values: Showcase) {
        // Панель — первой: смена панели снимает вопросы «Начать?» и «Удалить?», а лист показывает их заданными.
        selectedPane = values.pane
        settingsAdvancedOpen = values.settingsAdvancedOpen
        timeZone = values.timeZone
        displayState = values.display
        windowState = values.windows
        permission = values.permission
        isProbingPermission = values.isProbingPermission
        canvas = values.canvas
        // Безымянный монитор на листе стоит давно: лист показывает «не узнан», а не первые секунды после подключения.
        namelessMonitorSince = values.canvas.monitors.contains { $0.presence == .active && $0.nameless }
            ? values.now.addingTimeInterval(-Self.namelessMonitorGrace) : nil
        profiles = values.profiles
        windowProfiles = values.windowProfiles ?? values.profiles.compactMap(\.windows)
        login = values.login
        settings = values.settings
        pointerSpeedState = values.pointerSpeed
        installedUpdate = values.installedUpdate
        versionText = values.versionText
        now = values.now
        activity = values.activity
        banner = values.banner
        lastAction = values.lastAction
        preview = values.preview
        pendingDeletion = values.pendingDeletion
        pendingWriteCheck = values.pendingWriteCheck
        lastWriteCheck = values.lastWriteCheck
        isWindowVisible = values.windowVisible
        isPanelVisible = values.panelVisible
        modeOptions = values.modeOptions
        pendingArrangementDeletion = values.pendingArrangementDeletion
        renamingArrangement = values.renamingArrangement
        arrangementDraft = values.arrangementDraft
        applyingArrangement = values.applyingArrangement
        lastMissing = values.lastMissing
        viewedDesktops = values.viewedDesktops
        profileMenu = values.profileMenu
        newProfileOpen = values.newProfileDraft != nil
        newProfileDraft = values.newProfileDraft ?? ""
        arrangementQuestionsSet = currentSetID
    }
}

extension Banner {
    /// Сообщение, которое покажет «Применить окна» с таким отчётом (для листов: текст берётся из настоящего кода, а не пишется заново).
    package static func afterApplyingWindows(_ report: WindowRestoreReport, id: Int = 1) -> Banner {
        let message = ActionMessages.applyWindows(report)
        return Banner(id: id, text: message.text, tone: message.tone)
    }

    /// Сообщение после «Взять» (для листов): «Перенесла профили «Первая» и «Вторая»».
    package static func afterCarryingOver(names: [String], id: Int = 1) -> Banner {
        let message = ActionMessages.carriedOver(names: names)
        return Banner(id: id, text: message.text, tone: message.tone)
    }

    /// Сообщение после проверки записи раскладки (для листов): провал не исчезает сам.
    package static func afterWriteCheck(_ result: ActionResult, id: Int = 1) -> Banner {
        let message = ActionMessages.writeCheck(result)
        return Banner(id: id, text: message.text, tone: message.tone, sticky: result.kind == .failed)
    }
}
