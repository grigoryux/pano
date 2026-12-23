import Foundation
import MonitorDesign

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню — чистое описание, без единой строчки интерфейса. Живая панель (`MenuPopover`) и её макет на листах
// состояний рисуются по этому описанию, а правила «что включено, что нет, что показывать» проверяются тестами без экрана.
// Те же правила ведут кнопки окна (`ActionAvailability`), а слова о состоянии — та же крупная строка (`DeskHeadline`): панель и окно не
// могут разойтись.
// ═══════════════════════════════════════════════════════════════════════════════

/// Из чего выводятся доступные действия, кроме самого состояния.
public struct ActionContext: Sendable, Equatable {
    public var permission: PermissionState
    public var autoRestore: Bool
    /// Для текущего набора экранов сохранена раскладка.
    public var hasLayoutProfile: Bool
    /// Для текущего набора записаны окна.
    public var hasWindowProfile: Bool
    public var canUndo: Bool
    /// Все экраны текущего набора на месте.
    public var setIsComplete: Bool
    /// Установлена другая сборка поверх открытой (версия, если прочиталась).
    public var updateAvailable: Bool
    public var updateVersion: String?
    /// Слой экранов в движении (экраны меняются, набор собирается, раскладка записывается) — по состоянию самого слоя, а не по
    /// общему: отказы стоят в общем состоянии выше работы, и отказ слоя окон спрятал бы, что экраны собираются.
    public var displayBusy: Bool
    /// Слой окон возвращает окна — тоже по состоянию самого слоя.
    public var windowsBusy: Bool
    /// Сохранённая раскладка есть, но на большее число экранов, чем подключено: она ждёт недостающие экраны.
    public var savedLayoutWaitsForScreens: Bool
    /// Что программа сделала последним (меню показывает неактивной строкой); `nil` — давно или ещё ничего.
    public var lastAction: LastAction?
    /// Монитор набора подключён, но не узнан (`StatusPresenter.MissingScreen.unrecognized`): запомнить мониторы нельзя (у безымянного
    /// пустой ключ, слой откажет), вернуть — тоже (набор неполный); помогает только его кабель.
    public var monitorUnrecognized: Bool
    /// На холсте второй вход монитора, о котором владелец ещё не решил (`CanvasMonitor.isUndecidedDuplicate`): набор запоминается и
    /// профили прежних мониторов берутся только после решения — «Спрятать» или «Это другой монитор» (иначе второй вход попал бы в набор своим
    /// монитором).
    public var duplicateUndecided: Bool

    public init(
        permission: PermissionState = .granted,
        autoRestore: Bool = false,
        hasLayoutProfile: Bool = true,
        hasWindowProfile: Bool = true,
        canUndo: Bool = false,
        setIsComplete: Bool = true,
        updateAvailable: Bool = false,
        updateVersion: String? = nil,
        displayBusy: Bool = false,
        windowsBusy: Bool = false,
        savedLayoutWaitsForScreens: Bool = false,
        lastAction: LastAction? = nil,
        monitorUnrecognized: Bool = false,
        duplicateUndecided: Bool = false
    ) {
        self.permission = permission
        self.autoRestore = autoRestore
        self.hasLayoutProfile = hasLayoutProfile
        self.hasWindowProfile = hasWindowProfile
        self.canUndo = canUndo
        self.setIsComplete = setIsComplete
        self.updateAvailable = updateAvailable
        self.updateVersion = updateVersion
        self.displayBusy = displayBusy
        self.windowsBusy = windowsBusy
        self.savedLayoutWaitsForScreens = savedLayoutWaitsForScreens
        self.lastAction = lastAction
        self.monitorUnrecognized = monitorUnrecognized
        self.duplicateUndecided = duplicateUndecided
    }
}

/// Какие действия сейчас можно нажать. Одни правила для меню и для окна.
public struct ActionAvailability: Sendable, Equatable {
    public var saveLayout: Bool
    public var previewChanges: Bool
    public var applyLayout: Bool
    public var saveWindows: Bool
    public var applyWindows: Bool
    public var undo: Bool
    public var autoRestore: Bool
    /// Живая проверка записи раскладки (кнопки на панели «Настройки»). В меню её нет.
    public var writeCheck: Bool
    /// Удаление профиля (кнопка в строке списка «Профили»). В меню его нет.
    public var deleteProfile: Bool
    /// «Запомнить» (раскладка и окна): доступно, когда можно сохранить раскладку; окна пишутся следом, если есть право.
    public var remember: Bool
    /// «Вернуть» (раскладка, затем окна): доступно, когда есть что возвращать — раскладку или окна.
    public var restore: Bool
    /// Нажатие на карточку профиля (выбрать и поставить всё, как в нём): нужны доступ к окнам, полный набор и окна набора; мониторы
    /// стоят не так или не встали прошлый раз — карточка сначала ставит их, если положение мониторов запомнено.
    public var applyArrangement: Bool
    /// «Взять» профили прежних мониторов: доступа к окнам не нужно (окна не двигаются), но набор — полный, мониторы узнаны и про второй
    /// вход решено.
    public var carryOver: Bool
    /// «Спрятать», «Это другой монитор», «Показать» у второго входа монитора: мониторы не в движении и PANO их видит.
    public var decideDuplicate: Bool

    public init(
        saveLayout: Bool, previewChanges: Bool, applyLayout: Bool, saveWindows: Bool, applyWindows: Bool, undo: Bool, autoRestore: Bool,
        writeCheck: Bool = false, deleteProfile: Bool = false, remember: Bool? = nil, restore: Bool? = nil, applyArrangement: Bool = false,
        carryOver: Bool = false, decideDuplicate: Bool = false
    ) {
        self.remember = remember ?? saveLayout
        self.restore = restore ?? (applyLayout || applyWindows)
        self.saveLayout = saveLayout
        self.previewChanges = previewChanges
        self.applyLayout = applyLayout
        self.saveWindows = saveWindows
        self.applyWindows = applyWindows
        self.undo = undo
        self.autoRestore = autoRestore
        self.writeCheck = writeCheck
        self.deleteProfile = deleteProfile
        self.applyArrangement = applyArrangement
        self.carryOver = carryOver
        self.decideDuplicate = decideDuplicate
    }

    /// Правила:
    /// - пока слой экранов в движении (экраны меняются, набор собирается, раскладка записывается), кнопки экранов («Сохранить»,
    ///   «Применить сейчас», проверка записи, удаление раскладки) выключены, а окна тем более: раскладка в движении, и запись
    ///   половины набора вредна. Пока слой окон возвращает окна, выключены кнопки окон. Занятость каждого слоя — из его
    ///   собственного состояния (`ActionContext`): в общем состоянии отказы стоят выше работы и спрятали бы чужую занятость;
    /// - слой экранов не работает — выключено всё, кроме открыть окно и выйти;
    /// - раскладку применить не удалось — экраны доступны (сохранить, показать разницу, применить снова), окна ждут;
    /// - файл раскладок повреждён — сохранить можно (это и есть лечение), остальное нет;
    /// - окна требуют права «Универсальный доступ» и полного набора экранов;
    /// - применять раскладку и окна можно, только если для набора есть что применять;
    /// - «Отменить» — когда есть журнал отмены.
    public static func make(status: RestoreStatus, context: ActionContext) -> ActionAvailability {
        let displayBusy = context.displayBusy
        let windowsBusy = context.windowsBusy
        var layerDown = false
        var corrupt = false
        var windowsBroken = false
        var applyFailed = false
        if case .failed(let failure) = status {
            switch failure {
            case .storeCorrupt: corrupt = true
            case .displayLayer: layerDown = true
            case .displayApplyFailed: applyFailed = true
            case .axUnresponsive, .windowLayer: windowsBroken = true
            }
        }
        let displaysUsable = !displayBusy && !layerDown && !corrupt
        // Пока раскладка экранов не подтверждена, окна не записываем и не возвращаем: их положения привязаны к экранам.
        let windowsUsable = displaysUsable && !windowsBusy && !windowsBroken && !applyFailed
            && context.permission == .granted && context.setIsComplete
        return ActionAvailability(
            // Монитор не узнан — «Запомнить» выключено: слой всё равно откажет (у безымянного пустой ключ). Не решено про второй вход —
            // тоже: набор запоминается только после решения.
            saveLayout: !displayBusy && !layerDown && !context.monitorUnrecognized && !context.duplicateUndecided,
            previewChanges: displaysUsable && context.hasLayoutProfile,
            applyLayout: displaysUsable && context.hasLayoutProfile && context.setIsComplete,
            saveWindows: windowsUsable,
            applyWindows: windowsUsable && context.hasWindowProfile,
            undo: !displayBusy && !windowsBusy && context.canUndo,
            autoRestore: !layerDown && !corrupt,
            // Проверке нужна сохранённая раскладка (из неё берутся места экранов) и полный набор: сдвигать половину набора нельзя.
            writeCheck: displaysUsable && context.hasLayoutProfile && context.setIsComplete,
            // Раскладку набора не стирают, пока слой экранов в движении: набор и раскладка в эту секунду меняются.
            deleteProfile: !displayBusy && !layerDown,
            // Карточка профиля ставит и мониторы (если стоят не так): после неудачного применения — только когда их положение запомнено.
            applyArrangement: displaysUsable && !windowsBusy && !windowsBroken && context.permission == .granted && context.setIsComplete
                && context.hasWindowProfile && (!applyFailed || context.hasLayoutProfile),
            carryOver: displaysUsable && !applyFailed && !windowsBroken && !context.monitorUnrecognized && !context.duplicateUndecided
                && context.setIsComplete,
            decideDuplicate: displaysUsable
        )
    }

    public func isEnabled(_ command: AppCommand) -> Bool {
        switch command {
        case .remember: remember
        case .restore: restore
        case .saveLayout: saveLayout
        case .previewChanges: previewChanges
        case .applyLayout: applyLayout
        case .saveWindows: saveWindows
        case .applyWindows: applyWindows
        case .undo: undo
        case .setAutoRestore: autoRestore
        // Новый профиль и «Запомнить сюда» — как «Запомнить» (окна пишутся следом); разрешение — как сохранить раскладку. Право на окна
        // и набор проверяют модель и слой. «Не нужно» — решение владельца, его можно всегда.
        case .createProfile, .rememberInto: remember
        case .applyArrangement: applyArrangement
        case .carryOverArrangements: carryOver
        case .declineCarryOver: true
        case .hideDuplicate, .notDuplicate, .showDuplicate: decideDuplicate
        case .setMode: saveLayout
        case .startDisplayLink, .installDisplayLink, .openScreenRecordingSettings, .openMenuBarSettings: true
        case .openWindow, .requestPermission, .openAccessibilitySettings, .recheckPermission, .relaunch, .quit: true
        }
    }
}

/// Пункт-команда панели.
public struct MenuCommand: Equatable, Sendable, Identifiable {
    public var command: AppCommand
    public var title: String
    /// Значок пункта (SF Symbols).
    public var symbol: String?
    public var enabled: Bool
    /// Сочетание клавиш с ⌘.
    public var shortcut: Character?

    public init(_ command: AppCommand, title: String, symbol: String? = nil, enabled: Bool = true, shortcut: Character? = nil) {
        self.command = command
        self.title = title
        self.symbol = symbol
        self.enabled = enabled
        self.shortcut = shortcut
    }

    public var id: String { "command.\(command)" }
}

/// Описание панели из строки меню.
public struct MenuSpec: Equatable, Sendable {
    public enum Item: Equatable, Sendable, Identifiable {
        /// Состояние: значок, заголовок, пояснение, смысл цвета.
        case status(title: String, subtitle: String?, symbol: String, tone: StatusTone)
        /// Что сделать, когда это не «Запомнить» и не «Вернуть»: выдать доступ, перезапустить, повторить.
        case callToAction(MenuCommand)
        /// Второй выход из состояния — тихой ссылкой рядом с призывом: «Это другой монитор».
        case secondaryAction(MenuCommand)
        /// Что программа сделала последним: «Последнее действие: Раскладка запомнена · 15:42».
        case lastAction(title: String, symbol: String, tone: StatusTone)
        case command(MenuCommand)
        /// Переключатель «Возвращать после сна».
        case autoRestore(isOn: Bool, enabled: Bool)

        public var id: String {
            switch self {
            case .status: "status"
            case .callToAction(let command): "callToAction.\(command.id)"
            case .secondaryAction(let command): "secondaryAction.\(command.id)"
            case .lastAction: "lastAction"
            case .command(let command): command.id
            case .autoRestore: "toggle.autoRestore"
            }
        }
    }

    /// Крупная строка наверху панели (рисует её `HeadlineView`); пункты «состояние», «ответ», «ссылка» — из неё же.
    public var headline: DeskHeadline
    public var items: [Item]

    public init(headline: DeskHeadline, items: [Item]) {
        self.headline = headline
        self.items = items
    }

    /// Все команды панели по порядку (без состояния, ответа на вопрос и переключателя).
    public var commands: [MenuCommand] {
        items.compactMap { if case .command(let command) = $0 { command } else { nil } }
    }

    public func command(_ command: AppCommand) -> MenuCommand? {
        commands.first { $0.command == command }
    }

    /// Состояние: заголовок, пояснение, значок, цвет.
    public var status: (title: String, subtitle: String?, symbol: String, tone: StatusTone)? {
        for case .status(let title, let subtitle, let symbol, let tone) in items { return (title, subtitle, symbol, tone) }
        return nil
    }

    /// Призыв, не закрытый главными кнопками (выдать доступ, перезапустить, повторить).
    public var callToAction: MenuCommand? {
        for case .callToAction(let command) in items { return command }
        return nil
    }

    /// Тихая ссылка рядом с призывом («Это другой монитор»).
    public var secondaryAction: MenuCommand? {
        for case .secondaryAction(let command) in items { return command }
        return nil
    }

    /// «Последнее действие» (10 минут после действия).
    public var lastAction: (title: String, symbol: String, tone: StatusTone)? {
        for case .lastAction(let title, let symbol, let tone) in items { return (title, symbol, tone) }
        return nil
    }

    public var autoRestore: (isOn: Bool, enabled: Bool)? {
        for case .autoRestore(let isOn, let enabled) in items { return (isOn, enabled) }
        return nil
    }

    /// Описание панели для состояния. Порядок: состояние · ответ на вопрос (если это не «Запомнить»/«Вернуть») · тихая ссылка второго выхода
    /// («Это другой монитор») · «Последнее действие»
    /// (10 минут после действия) · «Запомнить» · «Вернуть» · «Отменить» (только когда есть что отменять) · «Возвращать после сна» ·
    /// «Перезапустить» (только если поверх открытой поставили новую сборку) · «Настройки» · «Открыть окно» · «Выйти».
    ///
    /// Отдельные «Сохранить раскладку», «Сохранить окна», «Применить раскладку», «Применить окна» и «Показать, что изменится» в панель
    /// не входят: «Запомнить» и «Вернуть» делают оба шага, а отдельные шаги лежат в окне («Настройки → Для тонкой настройки»).
    ///
    /// - Parameters:
    ///   - headline: крупная строка для панели (`DeskHeadline.make(…, place: .panel)`): слова, значок и ответы.
    ///   - timeZone: пояс для времени в строке «Последнее действие» (в тестах и на листах задан явно).
    public static func make(
        status: RestoreStatus, headline: DeskHeadline, context: ActionContext, timeZone: TimeZone = .current
    ) -> MenuSpec {
        let available = ActionAvailability.make(status: status, context: context)
        func command(_ command: AppCommand, _ title: String, symbol: String?, shortcut: Character? = nil) -> MenuCommand {
            MenuCommand(command, title: title, symbol: symbol, enabled: available.isEnabled(command), shortcut: shortcut)
        }
        var items: [Item] = []

        items.append(.status(title: headline.title, subtitle: headline.detail, symbol: headline.symbol, tone: headline.tone))
        if let action = headline.primary {
            items.append(.callToAction(command(action.command, action.title, symbol: callToActionSymbol(action.command))))
        }
        if let secondary = headline.secondary {
            items.append(.secondaryAction(command(secondary.command, secondary.title, symbol: callToActionSymbol(secondary.command))))
        }
        if let last = context.lastAction {
            items.append(.lastAction(title: last.menuTitle(timeZone: timeZone), symbol: last.symbol, tone: last.tone))
        }
        items.append(.command(command(.remember, "Запомнить", symbol: PanoIcon.remember)))
        items.append(.command(command(.restore, "Вернуть", symbol: PanoIcon.restore)))
        if available.undo {
            items.append(.command(command(.undo, "Отменить последний возврат", symbol: PanoIcon.undo)))
        }
        items.append(.autoRestore(isOn: context.autoRestore, enabled: available.autoRestore))
        if context.updateAvailable {
            let title = context.updateVersion.map { "Перезапустить — новая версия \($0)" } ?? "Перезапустить — новая версия"
            items.append(.command(command(.relaunch, title, symbol: PanoIcon.relaunch)))
        }
        items.append(.command(command(.openWindow(.settings), "Настройки", symbol: PanoIcon.settings)))
        items.append(.command(command(.openWindow(nil), "Открыть окно", symbol: PanoIcon.openWindow, shortcut: "o")))
        items.append(.command(command(.quit, "Выйти", symbol: PanoIcon.quit, shortcut: "q")))
        return MenuSpec(headline: headline, items: items)
    }

    private static func callToActionSymbol(_ command: AppCommand) -> String {
        switch command {
        case .openAccessibilitySettings, .recheckPermission: PanoIcon.access
        case .relaunch: PanoIcon.relaunch
        case .restore: PanoIcon.restore
        case .startDisplayLink, .installDisplayLink: PanoIcon.displayLink
        case .openScreenRecordingSettings, .openMenuBarSettings: PanoIcon.settings
        case .hideDuplicate, .showDuplicate: PanoIcon.duplicate
        case .notDuplicate: PanoIcon.externalDisplay
        case .carryOverArrangements, .declineCarryOver: PanoIcon.profiles
        default: "arrow.right"
        }
    }
}
