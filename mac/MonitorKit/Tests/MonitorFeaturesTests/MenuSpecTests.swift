import Foundation
import Testing
@testable import MonitorFeatures

@Suite("Системное меню: что включено в каждом состоянии")
struct MenuSpecTests {
    let now = MonitorFixtures.referenceNow

    func spec(_ status: RestoreStatus, _ context: ActionContext = ActionContext()) -> MenuSpec {
        MenuSpec.make(status: status, presentation: StatusPresenter.present(status, now: now, timeZone: MonitorFixtures.timeZone), context: context)
    }

    func enabled(_ spec: MenuSpec) -> Set<String> {
        Set(spec.commands.filter(\.enabled).map(\.title))
    }

    static let save = "Сохранить текущую раскладку"
    static let preview = "Показать, что изменится"
    static let apply = "Применить сейчас"
    static let saveWindows = "Сохранить окна для этого набора"
    static let applyWindows = "Применить окна"
    static let undo = "Отменить"
    static let open = "Открыть окно"
    static let quit = "Выйти"

    @Test("Состав и порядок: строка состояния, раскладка, окна, переключатель, «Открыть окно», «Выйти»")
    func structure() {
        let menu = spec(.idle)
        #expect(menu.commands.map(\.title) == [
            Self.save, Self.preview, Self.apply, Self.saveWindows, Self.applyWindows, Self.undo, Self.open, Self.quit,
        ])
        guard case .status(let title, _, let tone) = menu.items.first else { Issue.record("первая строка — состояние"); return }
        #expect(title == "Всё на месте" && tone == .good)
        let kinds = menu.items.map { item -> String in
            switch item {
            case .status: "status"
            case .lastAction: "lastAction"
            case .command: "command"
            case .autoRestore: "toggle"
            case .divider: "divider"
            }
        }
        #expect(kinds == [
            "status", "divider", "command", "command", "command", "divider", "command", "command", "command", "divider", "toggle",
            "divider", "command", "command",
        ])
        #expect(Set(menu.items.map(\.id)).count == menu.items.count, "у пунктов разные идентификаторы")
        #expect(menu.command(.quit)?.shortcut == "q" && menu.command(.openWindow(nil))?.shortcut == "o")
        #expect(menu.command(.quit)?.symbol == nil, "у «Выйти» значка нет")
    }

    @Test("Всё на месте: доступно всё, а «Отменить» — только когда есть что отменять")
    func idle() {
        let all = Set([Self.save, Self.preview, Self.apply, Self.saveWindows, Self.applyWindows, Self.open, Self.quit])
        #expect(enabled(spec(.idle)) == all)
        #expect(enabled(spec(.idle, ActionContext(canUndo: true))) == all.union([Self.undo]))
    }

    @Test("Пока слой экранов в движении (экраны меняются, набор собирается, раскладка записывается), сохранять и применять нельзя")
    func busy() {
        let still = Set([Self.open, Self.quit])
        for status in [RestoreStatus.settling, .assembling(have: 3, want: 4, since: now), .restoring(done: 2, total: 9)] {
            #expect(enabled(spec(status, ActionContext(canUndo: true, displayBusy: true))) == still, "\(status)")
        }
    }

    @Test("Пока слой окон возвращает окна, выключены кнопки окон и «Отменить»; кнопки экранов работают")
    func windowsBusy() {
        let menu = spec(.restoring(done: 2, total: 9), ActionContext(canUndo: true, windowsBusy: true))
        #expect(enabled(menu) == [Self.save, Self.preview, Self.apply, Self.open, Self.quit])
    }

    @Test("Нет раскладки: сохранить можно, сравнить и применить нечего; окна — только если окна записаны")
    func noProfile() {
        let context = ActionContext(hasLayoutProfile: false, hasWindowProfile: false)
        #expect(enabled(spec(.noProfile, context)) == [Self.save, Self.saveWindows, Self.open, Self.quit])
    }

    @Test("Нет права: выдать доступ предлагается, окна выключены, раскладка экранов работает")
    func needsPermission() {
        for permission in [PermissionState.notGranted, .grantedToEarlierBuild] {
            let status = RestoreStatus.needsPermission(permission == .notGranted ? .notGranted : .grantedToEarlierBuild)
            let menu = spec(status, ActionContext(permission: permission))
            #expect(enabled(menu) == [Self.save, Self.preview, Self.apply, Self.open, Self.quit, "Открыть «Права»"])
            #expect(menu.command(.openWindow(.permissions))?.title == "Открыть «Права»",
                    "пункт только открывает панель: многоточие обещало бы системный запрос")
        }
        #expect(spec(.idle).command(.openWindow(.permissions)) == nil, "без нужды пункта нет")
    }

    @Test("Набор неполный: применять и записывать окна нельзя (не применять к половине набора), сохранить можно")
    func incompleteSet() {
        let context = ActionContext(setIsComplete: false)
        #expect(enabled(spec(.partial(placed: 1, total: 9, reasons: []), context)) == [Self.save, Self.preview, Self.open, Self.quit])
    }

    @Test("Отказы: слой экранов не работает — выключено всё; файл повреждён — только «Сохранить»; Accessibility молчит — окна выключены")
    func failures() {
        let layer = spec(.failed(.displayLayer(reason: "слой не подключён")))
        #expect(enabled(layer) == [Self.open, Self.quit])
        guard case .autoRestore(_, let layerToggle) = layer.items.first(where: { if case .autoRestore = $0 { true } else { false } }) else {
            Issue.record("нет переключателя"); return
        }
        #expect(!layerToggle, "переключатель при неработающем слое выключен")

        let corrupt = spec(.failed(.storeCorrupt), ActionContext(hasLayoutProfile: false))
        #expect(enabled(corrupt) == [Self.save, Self.open, Self.quit], "сохранить заново — это и есть лечение")

        let ax = spec(.failed(.axUnresponsive))
        #expect(enabled(ax) == [Self.save, Self.preview, Self.apply, Self.open, Self.quit], "экраны работают, окна — нет")

        let applyFailed = spec(.failed(.displayApplyFailed(reason: "macOS вернула свою раскладку")))
        #expect(enabled(applyFailed) == [Self.save, Self.preview, Self.apply, Self.open, Self.quit],
                "раскладку не применили: сохранить, показать разницу и применить снова можно, окна ждут")
        guard case .autoRestore(_, let applyToggle) = applyFailed.items.first(where: { if case .autoRestore = $0 { true } else { false } }) else {
            Issue.record("нет переключателя"); return
        }
        #expect(applyToggle, "переключатель автовосстановления после неудачного применения не выключается")
    }

    @Test("Экраны стоят не так (режим тени): «Применить сейчас» доступно и предлагается; окна по-прежнему ждут права")
    func layoutDiffers() {
        let menu = spec(.layoutDiffers(changes: 2), ActionContext(permission: .notGranted, autoRestore: false))
        #expect(enabled(menu).contains(Self.apply), "раскладку можно применить без права на окна")
        #expect(!enabled(menu).contains(Self.saveWindows))
    }

    @Test("Набор неполный и слой больше не ждёт: «Сохранить» доступно (раскладка для этого набора), «Применить» — нет")
    func incompleteSetCanBeSaved() {
        let menu = spec(.incompleteSet(have: 3, want: 4), ActionContext(hasLayoutProfile: false, setIsComplete: false))
        #expect(enabled(menu).contains(Self.save))
        #expect(!enabled(menu).contains(Self.apply))
    }

    @Test("Переключатель автовосстановления показывает текущее значение и выключается только при отказе слоя")
    func autoRestoreToggle() {
        func toggle(_ menu: MenuSpec) -> (Bool, Bool)? {
            for item in menu.items { if case .autoRestore(let isOn, let enabled) = item { return (isOn, enabled) } }
            return nil
        }
        #expect(toggle(spec(.paused, ActionContext(autoRestore: false)))?.0 == false)
        #expect(toggle(spec(.paused, ActionContext(autoRestore: false)))?.1 == true)
        #expect(toggle(spec(.idle, ActionContext(autoRestore: true)))?.0 == true)
        #expect(toggle(spec(.settling, ActionContext(autoRestore: true)))?.1 == true, "в движении переключать можно")
        #expect(toggle(spec(.failed(.storeCorrupt)))?.1 == false, "при повреждённом файле автовосстановление не включить")
    }

    @Test("«Перезапустить» появляется только когда поверх открытой программы поставили новую сборку")
    func relaunchItem() {
        #expect(spec(.idle).command(.relaunch) == nil)
        let menu = spec(.idle, ActionContext(updateAvailable: true, updateVersion: "0.1.0 (75)"))
        #expect(menu.command(.relaunch)?.title == "Перезапустить — стоит версия 0.1.0 (75)")
        #expect(menu.command(.relaunch)?.enabled == true)
        #expect(spec(.idle, ActionContext(updateAvailable: true)).command(.relaunch)?.title == "Перезапустить — стоит новая версия")
    }

    @Test("Доступность действий одна для меню и окна: пункты меню совпадают с `ActionAvailability`")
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
            }
        }
    }
}
