import AppKit
import Foundation
import Testing
@testable import MonitorFeatures

@Suite("Подписи состояний: заголовок, пояснение, значок, цвет, значок в строке меню")
struct StatusPresenterTests {
    let now = MonitorFixtures.referenceNow
    let zone = MonitorFixtures.timeZone

    func present(_ status: RestoreStatus, autoRestore: Bool = false) -> StatusPresentation {
        StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: autoRestore)
    }

    @Test("Ждём экраны: «Ждём экраны 3 из 4 · 7 с» и значок с «3/4»; обещание — по значению автовосстановления")
    func assembling() {
        let presentation = present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)))
        #expect(presentation.title == "Ждём экраны 3 из 4 · 7 с")
        #expect(presentation.subtitle == "Когда подключатся все экраны, программа покажет, что изменится",
                "автовосстановление выключено (по умолчанию): раскладку программа не применит, обещать «применю» нельзя")
        let enabled = present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)), autoRestore: true)
        #expect(enabled.subtitle == "Верну раскладку, когда подключатся все экраны")
        #expect(presentation.compact == "Ждём экраны 3 из 4")
        #expect(presentation.tone == .attention)
        #expect(presentation.glyph == MenuBarGlyph(symbol: "display.2", badge: .text("3/4")))
        #expect(presentation.callToAction == nil)
    }

    @Test("Секунды ожидания растут с «сейчас»: 0 с, 59 с, 1 мин 5 с; время «из будущего» не уходит в минус")
    func assemblingClock() {
        let since = now
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now).title == "Ждём экраны 1 из 4 · 0 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(59)).title == "Ждём экраны 1 из 4 · 59 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(65)).title == "Ждём экраны 1 из 4 · 1 мин 5 с")
        #expect(StatusPresenter.present(.assembling(have: 1, want: 4, since: since), now: now.addingTimeInterval(-5)).title == "Ждём экраны 1 из 4 · 0 с")
    }

    @Test("Нужен доступ: два варианта текста и призыв открыть «Права»")
    func needsPermission() {
        let plain = present(.needsPermission(.notGranted))
        #expect(plain.title == "Нужен доступ к окнам")
        #expect(plain.subtitle == "Выдайте «Универсальный доступ» — без него окна не вернуть")
        #expect(plain.callToAction == StatusCallToAction(title: "Открыть «Права»", command: .openWindow(.permissions)),
                "кнопка только открывает панель: многоточие («Выдать доступ…») обещало бы системный запрос")
        #expect(plain.glyph.symbol == "lock.display")
        let earlier = present(.needsPermission(.grantedToEarlierBuild))
        #expect(earlier.title == "Доступ выдан прежней сборке")
        #expect(earlier.subtitle?.contains("заново") == true)
        #expect(earlier.callToAction?.command == .openWindow(.permissions))
        #expect(plain.tone == .attention && earlier.tone == .attention)
    }

    @Test("Спокойные состояния: всё на месте, экраны меняются, выключено")
    func calmStates() {
        #expect(present(.idle).title == "Всё на месте")
        #expect(present(.idle).tone == .good)
        #expect(present(.idle).glyph == MenuBarGlyph(symbol: "display.2"))
        #expect(present(.settling).title == "Экраны меняются")
        #expect(present(.settling).tone == .progress)
        let differs = present(.layoutDiffers(changes: 2))
        #expect(differs.title == "Экраны стоят не так, как сохранено")
        #expect(differs.subtitle == "Автовосстановление выключено: сдвинула бы 2 экрана")
        #expect(differs.tone == .attention)
        #expect(differs.callToAction == StatusCallToAction(title: "Применить сейчас", command: .applyLayout))
        #expect(differs.glyph.badge == .symbol("exclamationmark"))
        #expect(present(.layoutDiffers(changes: 5)).subtitle?.hasSuffix("5 экранов") == true)
        let incomplete = present(.incompleteSet(have: 3, want: 4))
        #expect(incomplete.title == "Подключено 3 из 4 экранов")
        #expect(incomplete.callToAction == StatusCallToAction(title: "Сохранить для этого набора", command: .saveLayout))
        #expect(incomplete.glyph.badge == .text("3/4") && incomplete.tone == .attention)
        #expect(present(.paused).title == "Автовосстановление выключено")
        #expect(present(.paused).tone == .neutral)
        #expect(present(.paused).subtitle?.contains("записывает в журнал") == true, "объясняет режим тени")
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

    @Test("Нет раскладки: призыв «Сохранить» (команда — сохранить раскладку)")
    func noProfile() {
        let presentation = present(.noProfile)
        #expect(presentation.title == "Раскладка не сохранена")
        #expect(presentation.callToAction == StatusCallToAction(title: "Сохранить", command: .saveLayout))
        #expect(presentation.glyph.badge == .symbol("plus"))
    }

    @Test("Отказы: свой заголовок, красный цвет, значок с восклицательным знаком; причина слоя — с большой буквы")
    func failures() {
        let corrupt = present(.failed(.storeCorrupt))
        #expect(corrupt.title == "Файл раскладок повреждён")
        #expect(corrupt.callToAction?.command == .saveLayout)
        let unresponsive = present(.failed(.axUnresponsive))
        #expect(unresponsive.title == "Окна не отвечают")
        #expect(unresponsive.callToAction?.command == .openWindow(.journal))
        let display = present(.failed(.displayLayer(reason: "слой не подключён")))
        #expect(display.title == "Программа не следит за экранами")
        #expect(display.subtitle == "Слой не подключён")
        let applyFailed = present(.failed(.displayApplyFailed(reason: "macOS вернула свою раскладку")))
        #expect(applyFailed.title == "Раскладку не удалось применить")
        #expect(applyFailed.subtitle == "macOS вернула свою раскладку", "название системы не получает заглавную первую букву")
        let windows = present(.failed(.windowLayer(reason: "нет связи с Accessibility")))
        #expect(windows.title == "Программа не следит за окнами")
        #expect(windows.subtitle == "Нет связи с Accessibility")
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
        let spec = MenuSpec.make(status: .idle, presentation: present(.idle), context: ActionContext(updateAvailable: true))
        for command in spec.commands { if let symbol = command.symbol { symbols.insert(symbol) } }
        let missing = symbols.sorted().filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "нет в SF Symbols: \(missing)")
    }
}
