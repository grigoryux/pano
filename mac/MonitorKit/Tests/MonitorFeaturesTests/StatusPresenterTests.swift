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
        #expect(presentation.subtitle == nil, "кого ждём, не понять — пояснять нечего (владелец: меньше текста)")
        let enabled = present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)), autoRestore: true)
        #expect(enabled.subtitle == nil)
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

    @Test("Ожидание — коротко: «Ждём TriFold-R · 7 с», без предела из настроек (владелец 22.10.2026: меньше текста)")
    func assemblingShort() {
        let missing = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        func title(after seconds: TimeInterval) -> String {
            StatusPresenter.present(.assembling(have: 3, want: 4, since: now), now: now.addingTimeInterval(seconds), missing: missing).title
        }
        #expect(title(after: 7) == "Ждём TriFold-R · 7 с")
        #expect(title(after: 50) == "Ждём TriFold-R · 50 с")
        #expect(title(after: 125) == "Ждём TriFold-R · 2 мин 5 с")
    }

    @Test("Нужен доступ: сразу «Выдать доступ…» (системный запрос); macOS забыла разрешение — «Открыть настройки» (переключатель там); значок — основной с «!»")
    func needsPermission() {
        let plain = present(.needsPermission(.notGranted))
        #expect(plain.title == "Нужен доступ к окнам")
        #expect(plain.subtitle == "Без него окна не вернуть")
        #expect(plain.callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission),
                "призыв сразу показывает системный запрос — без лишнего захода в «Права»")
        #expect(plain.glyph == MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
                "монитор с замком читался как «экран заблокирован»")
        let earlier = present(.needsPermission(.grantedToEarlierBuild))
        #expect(earlier.title == "Включите доступ заново")
        #expect(earlier.subtitle == "macOS сбросила его после обновления")
        #expect(earlier.callToAction == StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings),
                "запрос тут не поможет: нужен переключатель в «Системных настройках» — их и открываем, без панели «Права»")
        #expect(earlier.glyph == plain.glyph)
        #expect(plain.tone == .attention && earlier.tone == .attention)
        for text in [earlier.title, earlier.subtitle ?? ""] {
            #expect(!text.contains("сборк") && !text.contains("подпис"), "без слов разработчика: «\(text)»")
        }
    }

    @Test("Спокойно по экранам, но окна открытых столов не на своих местах: теми же словами, что крупно на странице; пояснения нет — ответ говорят кнопки рядом")
    func calmWithMisplacedWindows() {
        for status in [RestoreStatus.idle, .paused, .applied(at: now.addingTimeInterval(-120))] {
            let two = StatusPresenter.present(status, now: now, timeZone: zone, misplacedWindows: 2)
            #expect(two.title == "2 окна не на месте", "\(status): зелёная галочка спорила бы с оранжевыми рамками")
            #expect(two.title == ProfileStatusLine.make(status: status, profile: "Работа", misplacedWindows: 2, now: now, timeZone: zone).title)
            #expect(two.subtitle == nil && two.tone == .attention && two.symbol == "exclamationmark.circle.fill")
            #expect(two.glyph == MenuBarGlyph(symbol: "display.2"), "значок в строке меню не мигает от того, открыто ли окно")
        }
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 1).title == "1 окно не на месте")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 21).title == "21 окно не на месте")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 5).title == "5 окон не на месте")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 0).title == "Всё на месте")
        #expect(StatusPresenter.present(.layoutDiffers(changes: 1), now: now, misplacedWindows: 2).title == "Мониторы стоят не так", "другие состояния важнее")
    }

    @Test("Неполный набор: «Подключено 3 из 4 мониторов»; кого не хватает — по имени, иначе «недостающий монитор»")
    func incompleteSetTexts() {
        #expect(present(.incompleteSet(have: 3, want: 4)).title == "Подключено 3 из 4 мониторов")
        #expect(present(.incompleteSet(have: 1, want: 21)).title == "Подключено 1 из 21 монитора")
        #expect(present(.incompleteSet(have: 3, want: 4)).subtitle == "Подключите недостающий монитор или нажмите «Запомнить»")
        #expect(present(.incompleteSet(have: 1, want: 4)).subtitle == "Подключите недостающие мониторы или нажмите «Запомнить»")
        let named = StatusPresenter.present(
            .incompleteSet(have: 3, want: 4), now: now, missing: .init(name: "TriFold-L", viaDisplayLink: false, displayLinkOff: false))
        #expect(named.subtitle == "Подключите TriFold-L или нажмите «Запомнить»")
    }

    @Test("Строка под макетом про оранжевое — коротко; пока мышь над «Вернуть», окна уже стоят на новых местах — «Так встанут окна», одно — в единственном числе")
    @MainActor
    func misplacedHint() {
        #expect(DeskFooter.misplacedHint(1, preview: false) == "Оранжевая рамка — окно не на месте")
        #expect(DeskFooter.misplacedHint(3, preview: false) == "Оранжевая рамка — окно не на месте")
        #expect(DeskFooter.misplacedHint(1, preview: true) == "Так встанет окно")
        #expect(DeskFooter.misplacedHint(21, preview: true) == "Так встанет окно", "21 — как одно")
        #expect(DeskFooter.misplacedHint(2, preview: true) == "Так встанут окна")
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
        #expect(DesksSnapshot(source: .exact, unseenMisplaced: 2).misplacedOnOpenDesktops == 2, "окна ещё не перечислены — число от слоя окон")
    }

    @Test("Спокойные состояния: всё на месте (и при выключенном «Возвращать после сна» — это видно по переключателю и паузе на значке), мониторы подключаются")
    func calmStates() {
        #expect(present(.idle).title == "Всё на месте")
        #expect(present(.idle).subtitle == nil, "пояснять нечего")
        #expect(present(.idle).tone == .good)
        #expect(present(.idle).glyph == MenuBarGlyph(symbol: "display.2"))
        #expect(present(.settling).title == "Мониторы подключаются…")
        #expect(present(.settling).tone == .progress)
        let differs = present(.layoutDiffers(changes: 2))
        #expect(differs.title == "Мониторы стоят не так")
        #expect(differs.subtitle == "Нажмите «Вернуть»", "само выключено — нужна кнопка")
        #expect(present(.layoutDiffers(changes: 2), autoRestore: true).subtitle == nil, "само включено — встанут сами")
        #expect(differs.compact == "Мониторы не на местах")
        #expect(differs.tone == .attention)
        #expect(differs.callToAction == StatusCallToAction(title: "Вернуть", command: .restore))
        #expect(differs.glyph.badge == .symbol("exclamationmark"))
        let incomplete = present(.incompleteSet(have: 3, want: 4))
        #expect(incomplete.title == "Подключено 3 из 4 мониторов")
        #expect(incomplete.callToAction == StatusCallToAction(title: "Запомнить", command: .remember))
        #expect(incomplete.glyph.badge == .text("3/4") && incomplete.tone == .attention)
        #expect(present(.paused).title == "Всё на месте", "«Само не возвращаю» владелец не понял")
        #expect(present(.paused).tone == .good && present(.paused).subtitle == nil)
        #expect(present(.paused).glyph.badge == .symbol("pause.fill"), "что само выключено — видно по паузе на значке")
    }

    @Test("Возвращаю: «3 из 9» в подписи и «3/9» на значке")
    func restoring() {
        let presentation = present(.restoring(done: 3, total: 9))
        #expect(presentation.title == "Возвращаю окна")
        #expect(presentation.subtitle == "3 из 9")
        #expect(presentation.compact == "Возвращаю · 3 из 9")
        #expect(presentation.glyph.badge == .text("3/9"))
        #expect(presentation.tone == .progress)
    }

    @Test("«Отменить» предлагают только состояния о возврате («Вернула …», «Вернула 4 окна из 6»): в остальных отменять нечего")
    func undoOnlyAfterRestore() {
        #expect(present(.applied(at: nil)).offersUndo && present(.partial(placed: 1, total: 2, reasons: [])).offersUndo)
        for status in [RestoreStatus.idle, .paused, .noProfile, .settling, .layoutDiffers(changes: 1), .restoring(done: 1, total: 2)] {
            #expect(!present(status).offersUndo, "\(status)")
        }
        #expect(StatusPresenter.present(.applied(at: nil), now: now, misplacedWindows: 2).offersUndo,
                "окно сдвинули уже после возврата — отменить можно и такой возврат")
        #expect(!StatusPresenter.present(.idle, now: now, misplacedWindows: 2).offersUndo, "возврата не было")
    }

    @Test("Вернула: «Всё на месте» и когда — «Вернула сегодня в 15:30», без времени — «Вернула только что»")
    func applied() {
        let presentation = present(.applied(at: now.addingTimeInterval(-120)))
        #expect(presentation.title == "Всё на месте")
        #expect(presentation.subtitle == "Вернула сегодня в 15:30")
        #expect(presentation.glyph.badge == .symbol("checkmark"))
        #expect(presentation.tone == .good)
        #expect(present(.applied(at: nil)).subtitle == "Вернула только что")
        #expect(present(.applied(at: now.addingTimeInterval(-86_400))).subtitle == "Вернула вчера в 15:32")
    }

    @Test("Частично: «Вернула 7 окон из 9», причины через точку с запятой, значок «7/9»")
    func partial() {
        let presentation = present(.partial(placed: 7, total: 9, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 1)]))
        #expect(presentation.title == "Вернула 7 окон из 9")
        #expect(presentation.subtitle == "1 окно: программа закрыта; 1 окно: на другом столе")
        #expect(presentation.glyph.badge == .text("7/9"))
        #expect(present(.partial(placed: 1, total: 9, reasons: [])).title == "Вернула 1 окно из 9")
        #expect(present(.partial(placed: 2, total: 9, reasons: [])).subtitle == "Остальные не нашла")
        let many = present(.partial(placed: 3, total: 9, reasons: [
            PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 3), PartialReason(.ambiguousTwins, 2), PartialReason(.couldNotMove, 1),
        ]))
        #expect(many.subtitle == "2 окна: программа закрыта; 3 окна: на другом столе; и ещё 2")
    }

    @Test("Набор не запомнен: призыв «Запомнить» (команда — запомнить мониторы и окна)")
    func noProfile() {
        let presentation = present(.noProfile)
        #expect(presentation.title == "Мониторы ещё не запомнены")
        #expect(presentation.callToAction == StatusCallToAction(title: "Запомнить", command: .remember))
        #expect(presentation.glyph.badge == .symbol("plus"))
    }

    @Test("Отказы: свой заголовок, красный цвет, значок с восклицательным знаком; причина слоя — с большой буквы")
    func failures() {
        let corrupt = present(.failed(.storeCorrupt))
        #expect(corrupt.title == "Файл с мониторами повреждён")
        #expect(corrupt.callToAction?.command == .remember)
        let unresponsive = present(.failed(.axUnresponsive))
        #expect(unresponsive.title == "Окна не отвечают")
        #expect(unresponsive.callToAction == StatusCallToAction(title: "Проверить доступ", command: .recheckPermission),
                "окна не отвечают — проверить право настоящим чтением окон, а не читать журнал")
        let display = present(.failed(.displayLayer(reason: NotConnected.displaysReason)))
        #expect(display.title == "PANO не видит мониторы")
        #expect(display.subtitle == "Не получилось начать следить за мониторами — перезапустите PANO", "вместо «слой не подключён»")
        #expect(display.callToAction == StatusCallToAction(title: "Перезапустить PANO", command: .relaunch))
        let applyFailed = present(.failed(.displayApplyFailed(reason: "macOS вернула своё положение мониторов")))
        #expect(applyFailed.title == "Мониторы не встали на места")
        #expect(applyFailed.subtitle == "macOS вернула своё положение мониторов", "название системы не получает заглавную первую букву")
        let windows = present(.failed(.windowLayer(reason: NotConnected.windowsReason)))
        #expect(windows.title == "PANO не видит окна")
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

    // MARK: Второй вход и перенос

    let duplicate = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)
    let offer = StatusPresenter.CarryOverOffer(setID: MonitorFixtures.oldSetID, names: ["Первая", "Вторая"])

    @Test("Второй вход: «TriFold-M подключён дважды · Второй вход через DisplayLink — его не видно», «Спрятать» и тихое «Это другой монитор»; значок с «!»")
    func duplicateTexts() {
        let shown = StatusPresenter.present(.idle, now: now, timeZone: zone, duplicate: duplicate)
        #expect(shown.title == "TriFold-M подключён дважды")
        #expect(shown.subtitle == "Второй вход через DisplayLink — его не видно")
        #expect(shown.compact == "TriFold-M дважды")
        #expect(shown.symbol == PanoIcon.duplicate && shown.tone == .attention)
        #expect(shown.glyph == MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")))
        #expect(shown.callToAction == StatusCallToAction(title: "Спрятать", command: .hideDuplicate(MonitorFixtures.middleDuplicate)))
        #expect(shown.secondaryAction == StatusCallToAction(title: "Это другой монитор", command: .notDuplicate(MonitorFixtures.middleDuplicate)))
        #expect(shown.callToAction?.isCoveredByMainButtons == false && shown.secondaryAction?.isCoveredByMainButtons == false,
                "это не «Запомнить» и не «Вернуть» — кнопки под состоянием нужны")
        #expect(!shown.offersUndo)
        #expect(present(.idle).secondaryAction == nil, "у прочих состояний второй ссылки нет")
    }

    @Test("Второй вход важнее спокойных, «не запомнено», «нужен доступ», частичного возврата, «стоят не так» и неполного набора; пока мониторы подключаются, ждём или возвращаю и при сбоях — нет")
    func duplicateYieldsOnlyWhereItMatters() {
        let yields: [RestoreStatus] = [
            .idle, .paused, .applied(at: nil), .noProfile, .needsPermission(.notGranted), .needsPermission(.grantedToEarlierBuild),
            .partial(placed: 1, total: 2, reasons: []), .layoutDiffers(changes: 2), .incompleteSet(have: 3, want: 4),
        ]
        for status in yields {
            #expect(StatusPresenter.present(status, now: now, duplicate: duplicate).title == "TriFold-M подключён дважды", "\(status)")
        }
        let keeps: [RestoreStatus] = [
            .settling, .restoring(done: 1, total: 3), .restoring(done: 0, total: 2), .assembling(have: 3, want: 4, since: now),
            .failed(.storeCorrupt), .failed(.axUnresponsive), .failed(.displayLayer(reason: "x")), .failed(.displayApplyFailed(reason: "x")),
            .failed(.windowLayer(reason: "x")),
        ]
        for status in keeps {
            let shown = StatusPresenter.present(status, now: now, duplicate: duplicate)
            #expect(shown == StatusPresenter.present(status, now: now), "\(status): \(shown.title)")
        }
    }

    @Test("Порядок: настройка DisplayLink > «не узнан» > второй вход > перенос > сдвинутые окна")
    func priorityOrder() {
        let unrecognized = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false, unrecognized: true)
        #expect(StatusPresenter.present(.idle, now: now, setup: .notInstalled, duplicate: duplicate, carryOver: offer).title == "Нужен DisplayLink Manager")
        #expect(StatusPresenter.present(.noProfile, now: now, setup: .off, duplicate: duplicate, carryOver: offer).title == "DisplayLink Manager выключен")
        #expect(StatusPresenter.present(.incompleteSet(have: 3, want: 4), now: now, missing: unrecognized, duplicate: duplicate).title
                == "TriFold-M не узнан", "«не узнан» важнее второго входа")
        #expect(StatusPresenter.present(.noProfile, now: now, duplicate: duplicate, carryOver: offer).title == "TriFold-M подключён дважды",
                "второй вход важнее переноса: пока не решено, мониторы не запомнить")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 2, duplicate: duplicate).title == "TriFold-M подключён дважды")
        #expect(StatusPresenter.present(.noProfile, now: now, misplacedWindows: 2, carryOver: offer).title == "Новые мониторы")
        #expect(StatusPresenter.present(.idle, now: now, misplacedWindows: 2, carryOver: offer).title == "2 окна не на месте",
                "перенос — только у «Мониторы ещё не запомнены»")
    }

    @Test("Профили прежних мониторов: «Новые мониторы» и вопрос — один по имени, два по именам, три и больше числом; «Взять» и тихое «Не нужно»; значок «+»")
    func carryOverWording() {
        func subtitle(_ names: [String]) -> String? {
            StatusPresenter.present(.noProfile, now: now, carryOver: .init(setID: "old", names: names)).subtitle
        }
        #expect(subtitle([]) == "Взять профили прежних мониторов?")
        #expect(subtitle(["Первая"]) == "Взять профиль «Первая»?")
        #expect(subtitle(["Первая", "Вторая"]) == "Взять профили «Первая» и «Вторая»?")
        #expect(subtitle(["Первая", "Вторая", "Третья"]) == "Взять 3 профиля?")
        #expect(subtitle(["1", "2", "3", "4", "5"]) == "Взять 5 профилей?")
        let shown = StatusPresenter.present(.noProfile, now: now, carryOver: offer)
        #expect(shown.title == "Новые мониторы" && shown.compact == "Новые мониторы")
        #expect(shown.symbol == "display.2" && shown.tone == .progress)
        #expect(shown.glyph == MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("plus")))
        #expect(shown.callToAction == StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: MonitorFixtures.oldSetID)))
        #expect(shown.secondaryAction == StatusCallToAction(title: "Не нужно", command: .declineCarryOver(MonitorFixtures.oldSetID)),
                "решение навсегда — отказ рядом тихой ссылкой")
    }

    @Test("«Мониторы ещё не запомнены» без переноса и без второго входа — как прежде")
    func noProfileUnchanged() {
        let plain = present(.noProfile)
        #expect(StatusPresenter.present(.noProfile, now: now, timeZone: zone, duplicate: nil, carryOver: nil) == plain)
        #expect(plain.title == "Мониторы ещё не запомнены" && plain.callToAction == StatusCallToAction(title: "Запомнить", command: .remember))
        #expect(plain.secondaryAction == nil)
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
        for extra in [
            StatusPresenter.present(.idle, now: now, duplicate: duplicate), StatusPresenter.present(.noProfile, now: now, carryOver: offer),
        ] {
            symbols.insert(extra.symbol)
            if case .symbol(let badge) = extra.glyph.badge { symbols.insert(badge) }
        }
        for pane in Pane.allCases { symbols.insert(pane.symbol) }
        for symbol in PanoIcon.all { symbols.insert(symbol) }
        let spec = MenuSpec.make(status: .idle, headline: .panel(.idle), context: ActionContext(updateAvailable: true))
        for command in spec.commands { if let symbol = command.symbol { symbols.insert(symbol) } }
        let missing = symbols.sorted().filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "нет в SF Symbols: \(missing)")
    }
}
