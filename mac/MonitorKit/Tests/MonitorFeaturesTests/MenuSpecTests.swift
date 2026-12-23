import Foundation
import MonitorDesign
import Testing
@testable import MonitorFeatures

@Suite("Панель из строки меню: что показано и что включено в каждом состоянии")
struct MenuSpecTests {
    let now = MonitorFixtures.referenceNow

    func spec(_ status: RestoreStatus, _ context: ActionContext = ActionContext()) -> MenuSpec {
        let headline = DeskHeadline.panel(status, profile: context.hasWindowProfile ? "Работа" : nil, autoRestore: context.autoRestore)
        return MenuSpec.make(status: status, headline: headline, context: context)
    }

    func enabled(_ spec: MenuSpec) -> Set<String> {
        Set(spec.commands.filter(\.enabled).map(\.title))
    }

    static let remember = "Запомнить"
    static let restore = "Вернуть"
    static let undo = "Отменить последний возврат"
    static let settings = "Настройки"
    static let open = "Открыть окно"
    static let quit = "Выйти"
    static let always: Set<String> = [settings, open, quit]

    @Test("Состав и порядок: состояние, «Запомнить», «Вернуть», переключатель, «Настройки», «Открыть окно», «Выйти»")
    func structure() {
        let menu = spec(.idle)
        #expect(menu.commands.map(\.title) == [Self.remember, Self.restore, Self.settings, Self.open, Self.quit])
        guard let status = menu.status else { Issue.record("первая строка — состояние"); return }
        #expect(status.title == "Всё на месте" && status.tone == .good && status.subtitle == nil, "пояснять нечего")
        let kinds = menu.items.map { item -> String in
            switch item {
            case .status: "status"
            case .callToAction: "callToAction"
            case .secondaryAction: "secondaryAction"
            case .lastAction: "lastAction"
            case .command: "command"
            case .autoRestore: "toggle"
            }
        }
        #expect(kinds == ["status", "command", "command", "toggle", "command", "command", "command"])
        #expect(Set(menu.items.map(\.id)).count == menu.items.count, "у пунктов разные идентификаторы")
        #expect(menu.command(.quit)?.shortcut == "q" && menu.command(.openWindow(nil))?.shortcut == "o")
        #expect(menu.command(.quit)?.symbol == "power" && menu.command(.openWindow(.settings))?.symbol == "gearshape")
        #expect(menu.command(.openWindow(.settings))?.shortcut == nil)
    }

    @Test("В панели нет отдельных шагов: сохранить раскладку, сохранить окна, применить раскладку, применить окна, «что изменится»")
    func noSeparateSteps() {
        for command in [AppCommand.saveLayout, .saveWindows, .applyLayout, .applyWindows, .previewChanges] {
            #expect(spec(.idle, ActionContext(canUndo: true)).command(command) == nil, "\(command)")
        }
    }

    @Test("Всё на месте: доступно всё, а «Отменить последний возврат» появляется, только когда есть что отменять")
    func idle() {
        let all = Self.always.union([Self.remember, Self.restore])
        #expect(enabled(spec(.idle)) == all)
        #expect(spec(.idle).command(.undo) == nil, "нечего отменять — пункта нет")
        let withUndo = spec(.idle, ActionContext(canUndo: true))
        #expect(enabled(withUndo) == all.union([Self.undo]))
        #expect(withUndo.commands.map(\.title) == [Self.remember, Self.restore, Self.undo, Self.settings, Self.open, Self.quit], "«Отменить» сразу под «Вернуть»")
    }

    @Test("Пока слой экранов в движении (экраны меняются, набор собирается, раскладка записывается), запоминать и возвращать нельзя, отменять нечего")
    func busy() {
        for status in [RestoreStatus.settling, .assembling(have: 3, want: 4, since: now), .restoring(done: 2, total: 9)] {
            let menu = spec(status, ActionContext(canUndo: true, displayBusy: true))
            #expect(enabled(menu) == Self.always, "\(status)")
            #expect(menu.command(.undo) == nil, "\(status): пока экраны меняются, «Отменить» не предлагается")
        }
    }

    @Test("Пока слой окон возвращает окна, «Отменить» не предлагается; «Запомнить» и «Вернуть» работают по экранам")
    func windowsBusy() {
        let menu = spec(.restoring(done: 2, total: 9), ActionContext(canUndo: true, windowsBusy: true))
        #expect(enabled(menu) == Self.always.union([Self.remember, Self.restore]))
        #expect(menu.command(.undo) == nil)
    }

    @Test("Нет раскладки: запомнить можно, вернуть нечего (если нет и окон)")
    func noProfile() {
        let context = ActionContext(hasLayoutProfile: false, hasWindowProfile: false)
        #expect(enabled(spec(.noProfile, context)) == Self.always.union([Self.remember]))
    }

    @Test("Раскладки нет, а окна для набора записаны: вернуть можно (окна), запомнить тоже")
    func noLayoutButWindows() {
        let context = ActionContext(hasLayoutProfile: false, hasWindowProfile: true)
        #expect(enabled(spec(.noProfile, context)) == Self.always.union([Self.remember, Self.restore]))
    }

    @Test("Нет права: состояние зовёт сразу «Выдать доступ…» (системный запрос); macOS забыла разрешение — «Открыть настройки»; «Запомнить» и «Вернуть» работают по мониторам")
    func needsPermission() {
        for permission in [PermissionState.notGranted, .grantedToEarlierBuild] {
            let status = RestoreStatus.needsPermission(permission == .notGranted ? .notGranted : .grantedToEarlierBuild)
            let menu = spec(status, ActionContext(permission: permission))
            #expect(enabled(menu) == Self.always.union([Self.remember, Self.restore]))
            let action = menu.callToAction
            if permission == .notGranted {
                #expect(action?.title == "Выдать доступ…" && action?.command == .requestPermission && action?.enabled == true,
                        "сразу системный запрос, без захода в «Права»")
            } else {
                #expect(action?.title == "Открыть настройки" && action?.command == .openAccessibilitySettings && action?.enabled == true,
                        "запрос тут не поможет: строка открывает «Системные настройки», без многоточия")
                #expect(action?.symbol == PanoIcon.access)
            }
        }
        #expect(spec(.idle).callToAction == nil, "без нужды строки нет")
    }

    @Test("Призыв, который уже закрывают «Запомнить» и «Вернуть», отдельной строкой не показывается; у сбоев — действие, которое помогает, а не журнал")
    func callToActionOnlyWhenNotCovered() {
        #expect(spec(.noProfile, ActionContext(hasLayoutProfile: false)).callToAction == nil, "«Сохранить» = «Запомнить»")
        #expect(spec(.layoutDiffers(changes: 2), ActionContext(autoRestore: false)).callToAction == nil, "«Применить сейчас» = «Вернуть»")
        #expect(spec(.failed(.displayApplyFailed(reason: "панель не ответила"))).callToAction == nil, "«Повторить» = «Вернуть»")
        let unresponsive = spec(.failed(.axUnresponsive)).callToAction
        #expect(unresponsive?.command == .recheckPermission && unresponsive?.title == "Проверить доступ" && unresponsive?.symbol == PanoIcon.access)
        for status in [RestoreStatus.failed(.windowLayer(reason: "файл записан более новой версией")), .failed(.displayLayer(reason: NotConnected.displaysReason))] {
            let action = spec(status).callToAction
            #expect(action?.command == .relaunch && action?.title == "Перезапустить PANO", "\(status)")
        }
    }

    @Test("Набор неполный: вернуть окна нельзя (не применять к половине набора), запомнить раскладку можно")
    func incompleteSet() {
        let context = ActionContext(setIsComplete: false)
        #expect(enabled(spec(.partial(placed: 1, total: 9, reasons: []), context)) == Self.always.union([Self.remember]))
    }

    @Test("Отказы: слой экранов не работает — выключено всё, кроме окна и выхода; файл повреждён — только «Запомнить»; Accessibility молчит — окна выключены")
    func failures() {
        let layer = spec(.failed(.displayLayer(reason: NotConnected.displaysReason)))
        #expect(enabled(layer) == Self.always)
        #expect(layer.autoRestore?.enabled == false, "переключатель при неработающем слое выключен")

        let corrupt = spec(.failed(.storeCorrupt), ActionContext(hasLayoutProfile: false))
        #expect(enabled(corrupt) == Self.always.union([Self.remember]), "запомнить заново — это и есть лечение")

        let ax = spec(.failed(.axUnresponsive))
        #expect(enabled(ax) == Self.always.union([Self.remember, Self.restore]), "экраны работают, окна — нет")

        let applyFailed = spec(.failed(.displayApplyFailed(reason: "macOS вернула своё положение мониторов")))
        #expect(enabled(applyFailed) == Self.always.union([Self.remember, Self.restore]), "раскладку не применили: запомнить и вернуть снова можно")
        #expect(applyFailed.autoRestore?.enabled == true, "переключатель автовосстановления после неудачного применения не выключается")
    }

    @Test("Экраны стоят не так (режим тени): «Вернуть» доступно и стоит главным; окна по-прежнему ждут права")
    func layoutDiffers() {
        let menu = spec(.layoutDiffers(changes: 2), ActionContext(permission: .notGranted, autoRestore: false))
        #expect(enabled(menu).contains(Self.restore), "раскладку можно вернуть без права на окна")
    }

    @Test("Набор неполный и слой больше не ждёт: «Запомнить» доступно (раскладка для этого набора), «Вернуть» — нет")
    func incompleteSetCanBeRemembered() {
        let menu = spec(.incompleteSet(have: 3, want: 4), ActionContext(hasLayoutProfile: false, setIsComplete: false))
        #expect(enabled(menu).contains(Self.remember))
        #expect(!enabled(menu).contains(Self.restore))
    }

    @Test("Переключатель автовосстановления показывает текущее значение и выключается только при отказе слоя")
    func autoRestoreToggle() {
        #expect(spec(.paused, ActionContext(autoRestore: false)).autoRestore?.isOn == false)
        #expect(spec(.paused, ActionContext(autoRestore: false)).autoRestore?.enabled == true)
        #expect(spec(.idle, ActionContext(autoRestore: true)).autoRestore?.isOn == true)
        #expect(spec(.settling, ActionContext(autoRestore: true)).autoRestore?.enabled == true, "в движении переключать можно")
        #expect(spec(.failed(.storeCorrupt)).autoRestore?.enabled == false, "при повреждённом файле автовосстановление не включить")
    }

    @Test("«Перезапустить» появляется только когда поверх открытой программы поставили новую сборку, и стоит перед «Настройки»")
    func relaunchItem() {
        #expect(spec(.idle).command(.relaunch) == nil)
        let menu = spec(.idle, ActionContext(updateAvailable: true, updateVersion: "0.1.0 (75)"))
        #expect(menu.command(.relaunch)?.title == "Перезапустить — новая версия 0.1.0 (75)")
        #expect(menu.command(.relaunch)?.enabled == true)
        #expect(menu.commands.map(\.title) == [Self.remember, Self.restore, "Перезапустить — новая версия 0.1.0 (75)", Self.settings, Self.open, Self.quit])
        #expect(spec(.idle, ActionContext(updateAvailable: true)).command(.relaunch)?.title == "Перезапустить — новая версия")
    }

    @Test("Второй вход монитора не решён: «Запомнить» выключено (набор запоминается после решения), «Вернуть» работает; решить можно")
    func duplicateUndecided() {
        let context = ActionContext(duplicateUndecided: true)
        #expect(enabled(spec(.idle, context)) == Self.always.union([Self.restore]))
        let availability = ActionAvailability.make(status: .idle, context: context)
        #expect(!availability.saveLayout && !availability.remember && !availability.carryOver)
        #expect(availability.decideDuplicate && availability.isEnabled(.hideDuplicate("средняя 2")) && availability.isEnabled(.notDuplicate("средняя 2")))
        #expect(availability.applyArrangement, "капсулы расстановок от второго входа не зависят")
        #expect(ActionHints.displays(status: .idle, context: context, duplicate: "TriFold-M") == "Сначала решите про второй вход TriFold-M")
        #expect(ActionHints.carryOver(status: .idle, context: context, duplicate: "TriFold-M") == "Сначала решите про второй вход TriFold-M")
    }

    @Test("Таблица: капсула расстановки — доступ к окнам, полный набор, окна набора, слои не заняты; мониторы не встали — только если их положение запомнено")
    func applyArrangementAvailability() {
        func can(_ status: RestoreStatus, _ context: ActionContext) -> Bool {
            ActionAvailability.make(status: status, context: context).isEnabled(.applyArrangement("a"))
        }
        #expect(can(.idle, ActionContext()))
        #expect(can(.layoutDiffers(changes: 2), ActionContext()), "мониторы стоят не так — капсула поставит их сама")
        #expect(!can(.idle, ActionContext(permission: .notGranted)))
        #expect(!can(.idle, ActionContext(permission: .unknown)))
        #expect(!can(.idle, ActionContext(setIsComplete: false)))
        #expect(!can(.idle, ActionContext(hasWindowProfile: false)))
        #expect(!can(.settling, ActionContext(displayBusy: true)))
        #expect(!can(.restoring(done: 1, total: 9), ActionContext(windowsBusy: true)))
        #expect(!can(.failed(.axUnresponsive), ActionContext()))
        #expect(!can(.failed(.windowLayer(reason: "x")), ActionContext()))
        #expect(!can(.failed(.displayLayer(reason: "x")), ActionContext()))
        #expect(!can(.failed(.storeCorrupt), ActionContext()))
        #expect(can(.failed(.displayApplyFailed(reason: "x")), ActionContext()), "поставит мониторы снова")
        #expect(!can(.failed(.displayApplyFailed(reason: "x")), ActionContext(hasLayoutProfile: false)))
    }

    @Test("Таблица: «Взять» профили прежних мониторов — без доступа к окнам можно; нельзя, пока мониторы меняются, не узнаны, второй вход не решён, набор неполный или мониторы не встали; «Не нужно» — всегда")
    func carryOverAvailability() {
        func can(_ status: RestoreStatus, _ context: ActionContext) -> Bool {
            ActionAvailability.make(status: status, context: context).isEnabled(.carryOverArrangements(from: "old"))
        }
        for (_, status) in MonitorFixtures.allStatuses(now: now) {
            for context in [ActionContext(), ActionContext(displayBusy: true), ActionContext(duplicateUndecided: true)] {
                #expect(ActionAvailability.make(status: status, context: context).isEnabled(.declineCarryOver("old")), "отказ — решение владельца")
            }
        }
        #expect(can(.noProfile, ActionContext(hasLayoutProfile: false, hasWindowProfile: false)))
        #expect(can(.needsPermission(.notGranted), ActionContext(permission: .notGranted, hasLayoutProfile: false)), "окна не двигаются — доступ не нужен")
        #expect(!can(.settling, ActionContext(displayBusy: true)))
        #expect(!can(.noProfile, ActionContext(monitorUnrecognized: true)))
        #expect(!can(.noProfile, ActionContext(duplicateUndecided: true)))
        #expect(!can(.incompleteSet(have: 3, want: 4), ActionContext(setIsComplete: false)))
        #expect(!can(.failed(.displayApplyFailed(reason: "x")), ActionContext()))
        #expect(!can(.failed(.axUnresponsive), ActionContext()))
        #expect(!can(.failed(.storeCorrupt), ActionContext()))
        #expect(!can(.failed(.displayLayer(reason: "x")), ActionContext()))
        #expect(can(.restoring(done: 1, total: 9), ActionContext(windowsBusy: true)), "окна перенос не ждёт: он их не двигает")
    }

    @Test("Второй вход: призыв «Спрятать» и тихая ссылка «Это другой монитор» сразу за ним; обе выключены, пока мониторы меняются; значки по смыслу")
    func duplicateSecondaryAction() throws {
        let duplicate = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)
        let headline = DeskHeadline.panel(.idle, duplicate: duplicate)
        let menu = MenuSpec.make(status: .idle, headline: headline, context: ActionContext(duplicateUndecided: true))
        let primary = try #require(menu.callToAction)
        let secondary = try #require(menu.secondaryAction)
        #expect(primary.title == "Спрятать" && primary.command == .hideDuplicate(MonitorFixtures.middleDuplicate) && primary.enabled)
        #expect(primary.symbol == PanoIcon.duplicate)
        #expect(secondary.title == "Это другой монитор" && secondary.command == .notDuplicate(MonitorFixtures.middleDuplicate) && secondary.enabled)
        #expect(secondary.symbol == PanoIcon.externalDisplay)
        #expect(Array(menu.items.map(\.id).prefix(3)) == ["status", "callToAction.\(primary.id)", "secondaryAction.\(secondary.id)"],
                "состояние · призыв · ссылка: \(menu.items.map(\.id))")
        #expect(Set(menu.items.map(\.id)).count == menu.items.count)
        let busy = MenuSpec.make(status: .idle, headline: headline, context: ActionContext(displayBusy: true, duplicateUndecided: true))
        #expect(busy.callToAction?.enabled == false && busy.secondaryAction?.enabled == false, "мониторы меняются — решать нельзя")
        #expect(spec(.idle).secondaryAction == nil, "у прочих состояний второй ссылки нет")

        let carry = DeskHeadline.panel(
            .noProfile, profile: nil,
            carryOver: CarryOverSource(setID: "old", arrangements: [ArrangementInfo(id: "arr-first", name: "Первый")], sharedScreens: 3))
        let carryMenu = MenuSpec.make(status: .noProfile, headline: carry, context: ActionContext(hasLayoutProfile: false, hasWindowProfile: false))
        #expect(carryMenu.status?.title == "Взять прежний профиль?", "те же слова, что наверху страницы")
        #expect(carryMenu.callToAction?.title == "Взять" && carryMenu.callToAction?.command == .carryOverArrangements(from: "old"))
        #expect(carryMenu.callToAction?.symbol == PanoIcon.profiles && carryMenu.callToAction?.enabled == true)
        #expect(carryMenu.secondaryAction?.title == "Не нужно" && carryMenu.secondaryAction?.command == .declineCarryOver("old"))
        #expect(carryMenu.secondaryAction?.enabled == true)
    }

    @Test("Доступность действий одна для панели и окна: пункты панели совпадают с `ActionAvailability`")
    func menuMatchesAvailability() {
        let contexts = [
            ActionContext(), ActionContext(permission: .notGranted), ActionContext(hasLayoutProfile: false, hasWindowProfile: false),
            ActionContext(canUndo: true, setIsComplete: false), ActionContext(permission: .grantedToEarlierBuild, canUndo: true),
        ]
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for context in contexts {
                let availability = ActionAvailability.make(status: status, context: context)
                let menu = spec(status, context)
                for command in menu.commands {
                    #expect(command.enabled == availability.isEnabled(command.command), "\(name): \(command.title)")
                }
                // «Отменить» показывается ровно тогда, когда его можно нажать.
                #expect((menu.command(.undo) != nil) == availability.undo, "\(name): «Отменить» виден только когда доступен")
            }
        }
    }
}
