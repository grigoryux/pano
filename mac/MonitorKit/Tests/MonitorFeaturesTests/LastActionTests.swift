import Foundation
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// «Последнее действие» в меню. Итог живёт в окне 8 секунд и только пока окно открыто; отказ или ошибка из меню при закрытом окне
// иначе не видны нигде. Модель помнит последнее действие (текст, время, смысл цвета), меню показывает его неактивной строкой
// «Последнее действие: … · 15:42» 10 минут, потом строка исчезает. Без уведомлений и без фокуса.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Последнее действие: итог из меню виден в меню, пока окна нет", .timeLimit(.minutes(1)))
struct LastActionTests {
    let zone = MonitorFixtures.timeZone
    let now = MonitorFixtures.referenceNow  // 15:32

    func spec(_ context: ActionContext, status: RestoreStatus = .idle) -> MenuSpec {
        MenuSpec.make(
            status: status, presentation: StatusPresenter.present(status, now: now, timeZone: zone), context: context, timeZone: zone
        )
    }

    func lastRow(_ spec: MenuSpec) -> (title: String, symbol: String, tone: StatusTone)? {
        for item in spec.items { if case .lastAction(let title, let symbol, let tone) = item { return (title, symbol, tone) } }
        return nil
    }

    // MARK: Спека меню (чистые значения)

    @Test("Строка стоит сразу под состоянием, неактивная, со временем действия; остальные пункты и их порядок не меняются")
    func menuRow() throws {
        let action = LastAction(id: 1, text: "Мониторы запомнены · 4 монитора", tone: .good, at: now.addingTimeInterval(-10 * 60))
        let menu = spec(ActionContext(lastAction: action))
        let row = try #require(lastRow(menu))
        #expect(row.title == "Последнее действие: Мониторы запомнены · 4 монитора · 15:22")
        #expect(row.symbol == "checkmark.circle.fill" && row.tone == .good)
        guard case .status = menu.items[0], case .lastAction = menu.items[1], case .command(let first) = menu.items[2], first.command == .remember else {
            Issue.record("порядок: состояние, последнее действие, «Запомнить»"); return
        }
        #expect(menu.commands.map(\.title) == spec(ActionContext()).commands.map(\.title), "команды те же")
        #expect(Set(menu.items.map(\.id)).count == menu.items.count, "у пунктов разные идентификаторы")
    }

    @Test("Нет действия — нет строки")
    func noRowWithoutAction() {
        #expect(lastRow(spec(ActionContext())) == nil)
    }

    @Test("Смысл цвета ведёт значок: отказ — треугольник, ошибка — красный знак")
    func rowSymbolFollowsTone() throws {
        for (tone, symbol) in [(StatusTone.attention, "exclamationmark.triangle.fill"), (.bad, "xmark.octagon.fill"), (.good, "checkmark.circle.fill")] {
            let action = LastAction(id: 1, text: "Что-то", tone: tone, at: now)
            #expect(try #require(lastRow(spec(ActionContext(lastAction: action)))).symbol == symbol)
        }
    }

    @Test("Длинный текст обрезается многоточием по границе слова (не больше 72 знаков), а время остаётся в конце")
    func longTextIsClipped() throws {
        let text = String(repeating: "мониторы не вернулись на места ", count: 7)  // ~220 знаков
        let action = LastAction(id: 1, text: text, tone: .bad, at: now)
        let title = try #require(lastRow(spec(ActionContext(lastAction: action)))).title
        #expect(title.hasPrefix("Последнее действие: мониторы не вернулись") && title.hasSuffix("… · 15:32"), "\(title)")
        #expect(title.count <= "Последнее действие: ".count + LastAction.menuTextLimit + " · 15:32".count)

        let refusal = LastAction(
            id: 3, text: "Имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите", tone: .attention, at: now)
        #expect(refusal.menuTitle(timeZone: zone) == "Последнее действие: Имя одного из экранов ещё не пришло от системы — подождите несколько… · 15:32",
                "слово «секунд» посередине не рвётся")

        let exact = LastAction(id: 2, text: String(repeating: "а", count: LastAction.menuTextLimit), tone: .good, at: now)
        #expect(!exact.menuTitle(timeZone: zone).contains("…"), "ровно в предел — без многоточия")
        let solid = LastAction(id: 4, text: String(repeating: "а", count: 200), tone: .good, at: now)
        #expect(solid.clippedText.count == LastAction.menuTextLimit, "одно длинное слово без пробелов режется где придётся")
    }

    @Test("Время — в часовом поясе владельца")
    func timeZoneIsUsed() {
        let action = LastAction(id: 1, text: "Окна запомнены · 9 окон", tone: .good, at: now)
        #expect(action.menuTitle(timeZone: MonitorFixtures.timeZone) == "Последнее действие: Окна запомнены · 9 окон · 15:32")
        #expect(action.menuTitle(timeZone: .gmt) == "Последнее действие: Окна запомнены · 9 окон · 08:32")
    }

    // MARK: Модель

    @Test("Отказ из меню при закрытом окне остаётся в меню: окна не было, а «Последнее действие» говорит, что сказала программа")
    func refusalFromMenuStaysInMenu() async throws {
        let rig = ModelRig()
        await rig.start()
        let text = "имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите"
        rig.displays.saveResult = .refused(text)
        rig.model.perform(.saveLayout)  // из меню; окно ни разу не открывалось
        await rig.model.waitForActions()
        #expect(!rig.model.isWindowVisible)
        let last = try #require(rig.model.lastAction)
        #expect(last.text == "Имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите")
        #expect(last.tone == .attention && last.at == rig.time.now)
        let row = try #require(lastRow(rig.model.menuSpec), "строка в меню")
        // 87 знаков не влезают в строку меню: режется по границе слова до 72, время остаётся
        #expect(row.title == "Последнее действие: Имя одного из экранов ещё не пришло от системы — подождите несколько… · 15:32")
        #expect(row.title == last.menuTitle(timeZone: zone))
        #expect(row.tone == .attention)
        rig.model.stop()
    }

    @Test("Ошибка и успех тоже запоминаются: «Не получилось запомнить мониторы: диск полон», потом «Окна запомнены · 9 окон»")
    func errorsAndSuccessesAreRemembered() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.displays.saveResult = .failed("диск полон")
        await rig.model.run(.saveLayout)
        #expect(rig.model.lastAction?.text == "Не получилось запомнить мониторы: диск полон" && rig.model.lastAction?.tone == .bad)
        await rig.model.run(.saveWindows)
        #expect(rig.model.lastAction?.text == "Окна запомнены · 9 окон" && rig.model.lastAction?.tone == .good, "новое действие заменяет прежнее")
        rig.model.stop()
    }

    @Test("Строка живёт 10 минут после действия, потом исчезает сама (меню перестраивается), а сообщение в окне — через 8 секунд")
    func rowLivesTenMinutes() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.saveLayout)
        await rig.waitForSleepers(2)  // сообщение в окне (8 с) и строка в меню (10 мин)
        await rig.time.advance(599)
        #expect(rig.model.banner == nil, "сообщение в окне давно исчезло")
        #expect(rig.model.lastAction != nil && lastRow(rig.model.menuSpec) != nil, "через 599 с строка ещё в меню")
        await rig.time.advance(2)
        #expect(await eventually { rig.model.lastAction == nil })
        #expect(lastRow(rig.model.menuSpec) == nil, "через 601 с строки нет")
        rig.model.stop()
    }

    @Test("Новое действие заменяет прежнее, а таймер прежнего новое не гасит")
    func olderTimerDoesNotClearNewerAction() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.saveLayout)
        await rig.waitForSleepers(2)
        await rig.time.advance(300)
        rig.displays.saveResult = .failed("диск полон")
        await rig.model.run(.saveLayout)
        let second = rig.model.lastAction
        #expect(second?.text == "Не получилось запомнить мониторы: диск полон")
        await rig.waitForSleepers(2)
        await rig.time.advance(301)  // 601 с от первого, 301 от второго: таймер первого отменён
        #expect(rig.model.lastAction == second, "второе на месте")
        await rig.time.advance(300)  // 601 с от второго
        #expect(await eventually { rig.model.lastAction == nil })
        rig.model.stop()
    }

    @Test("Остановка модели снимает таймер строки: спящих задач не остаётся")
    func stopCancelsTheTimer() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.saveLayout)
        await rig.waitForSleepers(2)
        rig.model.stop()
        #expect(rig.time.clock.sleeperCount == 0)
    }

    @Test("Действие, ничего не сказавшее (недоступная кнопка), следа не оставляет")
    func unavailableActionLeavesNoTrace() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        await rig.model.run(.applyWindows)
        #expect(rig.model.lastAction == nil && lastRow(rig.model.menuSpec) == nil)
        rig.model.stop()
    }
}
