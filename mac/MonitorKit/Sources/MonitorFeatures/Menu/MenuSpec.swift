import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Системное меню в строке меню — чистое описание, без единой строчки интерфейса. Живое меню (`MenuBarMenu`) и
// его макет на листах состояний рисуются по этому описанию, а правила «что включено, что нет» проверяются тестами
// без экрана. Те же правила ведут кнопки окна (`ActionAvailability`): меню и окно не могут разойтись.
// ═══════════════════════════════════════════════════════════════════════════════

/// Подписи двух кнопок сохранения. На них ссылаются подсказки («нажмите «Сохранить текущую раскладку», а затем …»), поэтому они
/// заданы один раз: кнопку переименуют — подсказки переименуются вместе с ней, а не разойдутся.
enum SaveButtonTitles {
    static let layout = "Сохранить текущую раскладку"
    static let windows = "Сохранить окна для этого набора"
}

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
        lastAction: LastAction? = nil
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

    public init(
        saveLayout: Bool, previewChanges: Bool, applyLayout: Bool, saveWindows: Bool, applyWindows: Bool, undo: Bool, autoRestore: Bool,
        writeCheck: Bool = false, deleteProfile: Bool = false
    ) {
        self.saveLayout = saveLayout
        self.previewChanges = previewChanges
        self.applyLayout = applyLayout
        self.saveWindows = saveWindows
        self.applyWindows = applyWindows
        self.undo = undo
        self.autoRestore = autoRestore
        self.writeCheck = writeCheck
        self.deleteProfile = deleteProfile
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
            saveLayout: !displayBusy && !layerDown,
            previewChanges: displaysUsable && context.hasLayoutProfile,
            applyLayout: displaysUsable && context.hasLayoutProfile && context.setIsComplete,
            saveWindows: windowsUsable,
            applyWindows: windowsUsable && context.hasWindowProfile,
            undo: !displayBusy && !windowsBusy && context.canUndo,
            autoRestore: !layerDown && !corrupt,
            // Проверке нужна сохранённая раскладка (из неё берутся места экранов) и полный набор: сдвигать половину набора нельзя.
            writeCheck: displaysUsable && context.hasLayoutProfile && context.setIsComplete,
            // Раскладку набора не стирают, пока слой экранов в движении: набор и раскладка в эту секунду меняются.
            deleteProfile: !displayBusy && !layerDown
        )
    }

    public func isEnabled(_ command: AppCommand) -> Bool {
        switch command {
        case .saveLayout: saveLayout
        case .previewChanges: previewChanges
        case .applyLayout: applyLayout
        case .saveWindows: saveWindows
        case .applyWindows: applyWindows
        case .undo: undo
        case .setAutoRestore: autoRestore
        case .openWindow, .requestPermission, .openAccessibilitySettings, .recheckPermission, .relaunch, .quit: true
        }
    }
}

/// Пункт-команда меню.
public struct MenuCommand: Equatable, Sendable, Identifiable {
    public var command: AppCommand
    public var title: String
    /// Значок пункта (SF Symbols); у «Выйти» значка нет.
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

/// Описание системного меню.
public struct MenuSpec: Equatable, Sendable {
    public enum Item: Equatable, Sendable, Identifiable {
        /// Строка состояния (неактивная): значок, заголовок, смысл цвета.
        case status(title: String, symbol: String, tone: StatusTone)
        /// Что программа сделала последним (неактивная строка): «Последнее действие: Раскладка сохранена · 15:42».
        case lastAction(title: String, symbol: String, tone: StatusTone)
        case command(MenuCommand)
        /// Переключатель «Автовосстановление».
        case autoRestore(isOn: Bool, enabled: Bool)
        case divider(Int)

        public var id: String {
            switch self {
            case .status: "status"
            case .lastAction: "lastAction"
            case .command(let command): command.id
            case .autoRestore: "toggle.autoRestore"
            case .divider(let index): "divider.\(index)"
            }
        }
    }

    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    /// Все команды меню по порядку (без строки состояния и разделителей).
    public var commands: [MenuCommand] {
        items.compactMap { if case .command(let command) = $0 { command } else { nil } }
    }

    public func command(_ command: AppCommand) -> MenuCommand? {
        commands.first { $0.command == command }
    }

    /// Описание меню для состояния. Порядок сверху вниз: строка состояния · «Последнее действие» (10 минут после действия) ·
    /// раскладка экранов · окна · переключатель · «Перезапустить» (только если поверх открытой поставили новую сборку),
    /// «Открыть окно», «Выйти».
    ///
    /// - Parameter timeZone: пояс для времени в строке «Последнее действие» (в тестах и на листах задан явно).
    public static func make(
        status: RestoreStatus, presentation: StatusPresentation, context: ActionContext, timeZone: TimeZone = .current
    ) -> MenuSpec {
        let available = ActionAvailability.make(status: status, context: context)
        var items: [Item] = []
        var dividers = 0
        func divider() {
            items.append(.divider(dividers))
            dividers += 1
        }
        func command(_ command: AppCommand, _ title: String, symbol: String?, shortcut: Character? = nil) {
            items.append(.command(MenuCommand(command, title: title, symbol: symbol, enabled: available.isEnabled(command), shortcut: shortcut)))
        }

        items.append(.status(title: presentation.title, symbol: presentation.symbol, tone: presentation.tone))
        if let last = context.lastAction {
            items.append(.lastAction(title: last.menuTitle(timeZone: timeZone), symbol: last.symbol, tone: last.tone))
        }
        divider()
        command(.saveLayout, SaveButtonTitles.layout, symbol: "square.and.arrow.down")
        command(.previewChanges, "Показать, что изменится", symbol: "eye")
        command(.applyLayout, "Применить сейчас", symbol: "checkmark.circle")
        divider()
        if case .needsPermission = status {
            // Пункт только открывает панель «Права»: многоточие («Выдать доступ…») обещало бы системный запрос, а он есть лишь
            // у кнопки в самой панели.
            command(.openWindow(.permissions), "Открыть «Права»", symbol: "hand.raised")
        }
        command(.saveWindows, SaveButtonTitles.windows, symbol: "macwindow.badge.plus")
        command(.applyWindows, "Применить окна", symbol: "macwindow")
        command(.undo, "Отменить", symbol: "arrow.uturn.backward")
        divider()
        items.append(.autoRestore(isOn: context.autoRestore, enabled: available.autoRestore))
        divider()
        if context.updateAvailable {
            let title = context.updateVersion.map { "Перезапустить — стоит версия \($0)" } ?? "Перезапустить — стоит новая версия"
            command(.relaunch, title, symbol: "arrow.clockwise.circle")
        }
        command(.openWindow(nil), "Открыть окно", symbol: "arrow.up.forward.app", shortcut: "o")
        command(.quit, "Выйти", symbol: nil, shortcut: "q")
        return MenuSpec(items: items)
    }
}
