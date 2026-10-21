import AppKit
import Foundation
import MonitorDesign
import Testing
@testable import MonitorFeatures

@Suite("Подписи состояний: заголовок, пояснение, значок, цвет, значок в строке меню")
struct StatusPresenterTests {
    let now = MonitorFixtures.referenceNow
    let zone = MonitorFixtures.timeZone

    func present(_ status: RestoreStatus, autoRestore: Bool = false) -> StatusPresentation {
        StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: autoRestore)
    }

    @Test("Ждём мониторы: «Ждём ещё 1 монитор · 7 с» и значок с «3/4»; обещание — по значению автовосстановления")
    func assembling() {
        let presentation = present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)))
        #expect(presentation.title == "Ждём ещё 1 монитор · 7 с")
        #expect(presentation.subtitle == "Когда подключатся все мониторы, покажу, что изменится",
                "«Возвращать само» выключено (по умолчанию): мониторы программа на места не поставит, обещать «поставлю» нельзя")
        let enabled = present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)), autoRestore: true)
        #expect(enabled.subtitle == "Мониторы поставлю на места, когда подключатся все")
        #expect(presentation.compact == "Ждём ещё 1 монитор")
        #expect(presentation.tone == .attention)
        #expect(presentation.glyph == MenuBarGlyph(symbol: "display.2", badge: .text("3/4")))
        #expect(presentation.callToAction == nil)
        #expect(present(.assembling(have: 2, want: 4, since: now)).title == "Ждём ещё 2 монитора · 0 с")
    }

    @Test("Секунды ожидания растут с «сейчас»: 0 с, 59 с, 1 мин 5 с; время «из будущего» не уходит в минус")
    func assemblingClock() {
        let since = now
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now).title == "Ждём ещё 3 монитора · 0 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(59)).title == "Ждём ещё 3 монитора · 59 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(65)).title == "Ждём ещё 3 монитора · 1 мин 5 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(-5)).title == "Ждём ещё 3 монитора · 0 с")
    }

    @Test("Ожидание с пределом из настроек: «Ждём TriFold-R · 7 с из 45»; предел пройден — без «из»")
    func assemblingWithLimit() {
        let missing = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        func title(after seconds: TimeInterval, limit: Int?) -> String {
            StatusPresenter.present(
                .assembling(have: 3, want: 4, since: now), now: now.addingTimeInterval(seconds), missing: missing, waitLimit: limit
            ).title
        }
        #expect(title(after: 7, limit: 45) == "Ждём TriFold-R · 7 с из 45")
        #expect(title(after: 7, limit: 120) == "Ждём TriFold-R · 7 с из 2 мин")
        #expect(title(after: 50, limit: 45) == "Ждём TriFold-R · 50 с", "мониторы ещё мигают — программа ждёт дольше предела, «50 из 45» было бы ошибкой")
        #expect(title(after: 7, limit: nil) == "Ждём TriFold-R · 7 с")
    }

    @Test("Нужен доступ: сразу «Выдать доступ…» (системный запрос); macOS забыла разрешение — «Открыть «Права»»; значок — основной с «!»")
    func needsPermission() {
        let plain = present(.needsPermission(.notGranted))
        #expect(plain.title == "Нужен доступ к окнам")
        #expect(plain.subtitle == "Выдайте «Универсальный доступ» — без него окна не вернуть")
        #expect(plain.callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission),
                "призыв сразу показывает системный запрос — без лишнего захода в «Права»")
        #expect(plain.glyph == MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
                "монитор с замком читался как «экран заблокирован»")
        let earlier = present(.needsPermission(.grantedToEarlierBuild))
        #expect(earlier.title == "Нужно включить доступ заново")
        #expect(earlier.subtitle == "macOS забыла разрешение после обновления. Выключите и снова включите PANO в списке «Универсальный доступ»")
        #expect(earlier.callToAction == StatusCallToAction(title: "Открыть «Права»", command: .openWindow(.permissions)),
                "запрос тут не поможет: нужен переключатель в настройках")
        #expect(earlier.glyph == plain.glyph)
        #expect(plain.tone == .attention && earlier.tone == .attention)
        for text in [earlier.title, earlier.subtitle ?? ""] {
            #expect(!text.contains("сборк") && !text.contains("подпис"), "без слов разработчика: «\(text)»")
        }
    }

    @Test("Спокойно по экранам, но окна открытых столов не на своих местах: заголовок про окна, цвет «не на месте», обе кнопки названы")
    func calmWithMisplacedWindows() {
        for status in [RestoreStatus.idle, .applied(at: now.addingTimeInterval(-120))] {
            let two = StatusPresenter.present(status, now: now, timeZone: zone, misplacedWindows: 2)
            #expect(two.title == "2 окна не на своих местах", "\(status): зелёная галочка спорила бы с оранжевыми рамками")
            #expect(two.subtitle == "«Вернуть» поставит их обратно, «Запомнить» запомнит так")
            #expect(two.tone == .attention && two.symbol == "macwindow")
            #expect(two.glyph == MenuBarGlyph(symbol: "display.2"), "значок в строке меню не мигает от того, открыто ли окно")
        }
        let one = StatusPresenter.present(.idle, now: now, misplacedWindows: 1)
        #expect(one.title == "1 окно не на своём месте" && one.subtitle == "«Вернуть» поставит его обратно, «Запомнить» запомнит так")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 21).title == "21 окно не на своём месте")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 5).title == "5 окон не на своих местах")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 0).title == "Всё на месте")
        #expect(StatusPresenter.present(.paused, now: now, misplacedWindows: 2).title == "Само не возвращаю", "другие состояния важнее")
        #expect(StatusPresenter.present(.layoutDiffers(changes: 1), now: now, misplacedWindows: 2).title == "Мониторы стоят не так, как запомнено")
    }

    @Test("Неполный набор: «Подключено 3 из 4 мониторов»; кого не хватает — по имени, иначе «недостающий монитор»")
    func incompleteSetTexts() {
        #expect(present(.incompleteSet(have: 3, want: 4)).title == "Подключено 3 из 4 мониторов")
        #expect(present(.incompleteSet(have: 1, want: 21)).title == "Подключено 1 из 21 монитора")
        #expect(present(.incompleteSet(have: 3, want: 4)).subtitle
                == "Подключите недостающий монитор или нажмите «Запомнить» — этот набор мониторов запомнится отдельно")
        let named = StatusPresenter.present(
            .incompleteSet(have: 3, want: 4), now: now, missing: .init(name: "TriFold-L", viaDisplayLink: false, displayLinkOff: false))
        #expect(named.subtitle == "Подключите TriFold-L или нажмите «Запомнить» — этот набор мониторов запомнится отдельно")
    }

    @Test("Подсказка под столом про оранжевое: одно окно — в единственном числе; в «Что изменится» — про пунктир")
    func misplacedHint() {
        #expect(DeskFooter.misplacedHint(1, preview: false) == "Оранжевая рамка — окно не на своём месте. Куда оно встанет, покажет «Что изменится».")
        #expect(DeskFooter.misplacedHint(3, preview: false) == "Оранжевая рамка — окно не на своём месте. Куда встанут окна, покажет «Что изменится».")
        #expect(DeskFooter.misplacedHint(21, preview: false).contains("Куда оно встанет"), "21 — как одно")
        #expect(DeskFooter.misplacedHint(1, preview: true) == "Оранжевый пунктир — куда встанет окно. Место можно поправить: перетащите пунктир.")
        #expect(DeskFooter.misplacedHint(2, preview: true).hasPrefix("Оранжевый пунктир — куда встанут окна"))
    }

    @Test("Не на своих местах считаются только окна открытых столов: до окон неоткрытого «Вернуть» не дотянется")
    func misplacedCountsOpenDesktopsOnly() {
        var desks = MonitorFixtures.desks()
        #expect(desks.misplacedOnOpenDesktops == 2, "в заготовке два окна в оранжевой рамке на открытых столах")
        let left = MonitorFixtures.left
        desks.windows.append(DeskWindow(id: "other", slot: left, frame: .zero, desktopID: MonitorFixtures.Desks.left2, misplacedGhostID: "w1"))
        #expect(desks.misplacedOnOpenDesktops == 2, "окно неоткрытого стола 2 не считается")
        desks.windows.append(DeskWindow(id: "everywhere", slot: left, frame: .zero, desktopID: nil, misplacedGhostID: "w2"))
        #expect(desks.misplacedOnOpenDesktops == 3, "окно без стола (на всех столах, стол неизвестен) видно на экране — считается")
        #expect(DesksSnapshot.empty.misplacedOnOpenDesktops == 0)
    }

    @Test("Спокойные состояния: всё на месте, мониторы меняются, выключено")
    func calmStates() {
        #expect(present(.idle).title == "Всё на месте")
        #expect(present(.idle).subtitle == "Слежу за мониторами и окнами")
        #expect(present(.idle).tone == .good)
        #expect(present(.idle).glyph == MenuBarGlyph(symbol: "display.2"))
        #expect(present(.settling).title == "Мониторы меняются")
        #expect(present(.settling).tone == .progress)
        let differs = present(.layoutDiffers(changes: 2))
        #expect(differs.title == "Мониторы стоят не так, как запомнено")
        #expect(differs.subtitle == "Само не возвращаю: сдвинула бы 2 монитора. Нажмите «Вернуть»")
        #expect(differs.compact == "Мониторы не на местах")
        #expect(differs.tone == .attention)
        #expect(differs.callToAction == StatusCallToAction(title: "Вернуть", command: .restore))
        #expect(differs.glyph.badge == .symbol("exclamationmark"))
        #expect(present(.layoutDiffers(changes: 5)).subtitle?.contains("5 мониторов") == true)
        let incomplete = present(.incompleteSet(have: 3, want: 4))
        #expect(incomplete.title == "Подключено 3 из 4 мониторов")
        #expect(incomplete.callToAction == StatusCallToAction(title: "Запомнить", command: .remember))
        #expect(incomplete.glyph.badge == .text("3/4") && incomplete.tone == .attention)
        #expect(present(.paused).title == "Само не возвращаю")
        #expect(present(.paused).tone == .neutral)
        #expect(present(.paused).subtitle?.hasPrefix("Без «Вернуть» ничего не двигаю") == true, "объясняет режим тени")
        #expect(present(.paused).subtitle?.contains("журнал") == false, "журнала владелец не видит — в подписи его нет")
        #expect(present(.paused).glyph.badge == .symbol("pause.fill"))
    }

    @Test("Возвращаю: «3 из 9» в подписи и «3/9» на значке")
    func restoring() {
        let presentation = present(.restoring(done: 3, total: 9))
        #expect(presentation.title == "Возвращаю расстановку")
        #expect(presentation.subtitle == "3 из 9")
        #expect(presentation.compact == "Возвращаю · 3 из 9")
        #expect(presentation.glyph.badge == .text("3/9"))
        #expect(presentation.tone == .progress)
    }

    @Test("Вернула: время применения — «Сегодня в 15:30», без времени — «Только что»")
    func applied() {
        let presentation = present(.applied(at: now.addingTimeInterval(-120)))
        #expect(presentation.title == "Расстановка возвращена")
        #expect(presentation.subtitle == "Сегодня в 15:30")
        #expect(presentation.glyph.badge == .symbol("checkmark"))
        #expect(presentation.tone == .good)
        #expect(present(.applied(at: nil)).subtitle == "Только что")
        #expect(present(.applied(at: now.addingTimeInterval(-86_400))).subtitle == "Вчера в 15:32")
    }

    @Test("Частично: «Вернула 7 окон из 9», причины через точку с запятой, значок «7/9»")
    func partial() {
        let presentation = present(.partial(placed: 7, total: 9, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 1)]))
        #expect(presentation.title == "Вернула 7 окон из 9")
        #expect(presentation.subtitle == "1 окно: приложение не запущено; 1 окно: другой стол")
        #expect(presentation.glyph.badge == .text("7/9"))
        #expect(present(.partial(placed: 1, total: 9, reasons: [])).title == "Вернула 1 окно из 9")
        #expect(present(.partial(placed: 2, total: 9, reasons: [])).subtitle == "Остальные окна не нашлись")
        let many = present(.partial(placed: 3, total: 9, reasons: [
            PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 3), PartialReason(.ambiguousTwins, 2), PartialReason(.couldNotMove, 1),
        ]))
        #expect(many.subtitle == "2 окна: приложение не запущено; 3 окна: другой стол; и ещё 2")
    }

    @Test("Набор не запомнен: призыв «Запомнить» (команда — запомнить мониторы и окна)")
    func noProfile() {
        let presentation = present(.noProfile)
        #expect(presentation.title == "Этот набор мониторов ещё не запомнен")
        #expect(presentation.callToAction == StatusCallToAction(title: "Запомнить", command: .remember))
        #expect(presentation.glyph.badge == .symbol("plus"))
    }

    @Test("Отказы: свой заголовок, красный цвет, значок с восклицательным знаком; причина слоя — с большой буквы")
    func failures() {
        let corrupt = present(.failed(.storeCorrupt))
        #expect(corrupt.title == "Файл с положением мониторов повреждён")
        #expect(corrupt.callToAction?.command == .remember)
        let unresponsive = present(.failed(.axUnresponsive))
        #expect(unresponsive.title == "Окна не отвечают")
        #expect(unresponsive.callToAction?.command == .openWindow(.permissions), "окна не отвечают — проверить право, а не читать журнал")
        let display = present(.failed(.displayLayer(reason: NotConnected.displaysReason)))
        #expect(display.title == "PANO не следит за мониторами")
        #expect(display.subtitle == "Не получилось начать следить за мониторами — перезапустите PANO", "вместо «слой не подключён»")
        #expect(display.callToAction == StatusCallToAction(title: "Перезапустить PANO", command: .relaunch))
        let applyFailed = present(.failed(.displayApplyFailed(reason: "macOS вернула своё положение мониторов")))
        #expect(applyFailed.title == "Не получилось поставить мониторы на места")
        #expect(applyFailed.subtitle == "macOS вернула своё положение мониторов", "название системы не получает заглавную первую букву")
        let windows = present(.failed(.windowLayer(reason: NotConnected.windowsReason)))
        #expect(windows.title == "PANO не следит за окнами")
        #expect(windows.subtitle == "Не получилось начать следить за окнами — перезапустите PANO")
        for item in [corrupt, unresponsive, display, applyFailed, windows] {
            #expect(item.tone == .bad)
            #expect(item.glyph.symbol == "display.trianglebadge.exclamationmark")
            #expect(item.compact == "Ошибка")
        }
    }

    @Test("Каждое состояние имеет заголовок, короткую подпись, значок и подсказку; подсказка склеивает заголовок и пояснение")
    func everyStatusIsPresentable() {
        let all = MonitorFixtures.allStatuses(now: now)
        #expect(all.count == 17)
        for (name, status) in all {
            let presentation = present(status)
            #expect(!presentation.title.isEmpty, "\(name): заголовок")
            #expect(!presentation.compact.isEmpty, "\(name): короткая подпись")
            #expect(!presentation.symbol.isEmpty, "\(name): значок")
            #expect(presentation.help.hasPrefix(presentation.title), "\(name): подсказка начинается с заголовка")
            if let subtitle = presentation.subtitle { #expect(presentation.help.hasSuffix(subtitle), "\(name)") }
        }
        #expect(Set(all.map(\.name)).count == all.count, "имена листов не повторяются")
    }

    @Test("Все значки состояний, меню и панелей есть в SF Symbols этой системы")
    func symbolsExist() {
        var symbols: Set<String> = []
        for (_, status) in MonitorFixtures.allStatuses(now: now) {
            let presentation = present(status)
            symbols.insert(presentation.symbol)
            symbols.insert(presentation.glyph.symbol)
            if case .symbol(let badge) = presentation.glyph.badge { symbols.insert(badge) }
        }
        for pane in Pane.allCases { symbols.insert(pane.symbol) }
        for symbol in PanoIcon.all { symbols.insert(symbol) }
        let spec = MenuSpec.make(status: .idle, presentation: present(.idle), context: ActionContext(updateAvailable: true))
        for command in spec.commands { if let symbol = command.symbol { symbols.insert(symbol) } }
        let missing = symbols.sorted().filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "нет в SF Symbols: \(missing)")
    }
}
