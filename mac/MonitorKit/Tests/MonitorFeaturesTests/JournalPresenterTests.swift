import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Журнал для человека: строка события → что случилось")
struct JournalPresenterTests {
    let now = MonitorFixtures.referenceNow

    func entry(_ kind: String, _ fields: [String: LogValue] = [:]) -> JournalEntry {
        JournalPresenter.entry(LogEvent(kind, fields, at: now), id: 0)
    }

    @Test("Известные виды событий — готовые фразы; поля по-русски, «мс» после числа, строки через двоеточие")
    func knownKinds() {
        #expect(entry("power.wake").text == "Mac проснулся")
        #expect(entry("display.reconfig", ["count": 3, "flags": "add"]).text == "macOS изменила набор экранов")
        #expect(entry("display.reconfig", ["count": 3, "flags": "add"]).detail == "экранов 3 · флаги: подключён")
        #expect(entry("display.set", ["count": 4, "complete": true]).detail == "набор полный · экранов 4")
        #expect(entry("display.set", ["count": 2, "complete": false]).detail == "набор неполный · экранов 2")
        #expect(entry("coordinator.assembling", ["have": 3, "want": 4]).text == "Набор экранов собирается")
        #expect(entry("coordinator.assembling", ["have": 3, "want": 4]).detail == "есть 3 · нужно 4")
        #expect(entry("apply.done", ["ok": true, "ms": 840]).detail == "840 мс · успешно")
        #expect(entry("window.restore", ["placed": 7, "total": 9]).detail == "вернуто 7 · всего 9")
    }

    @Test("Настоящие события слоёв читаются по-русски: ни вида «coordinator.collecting», ни английских слов в значениях")
    func realKindsAreHuman() {
        let samples: [(String, [String: LogValue], String, String?)] = [
            ("app.start", ["version": "0.1.0", "build": "12"], "Программа запущена", "сборка: 12 · версия: 0.1.0"),
            ("display.reconfig", ["flags": "add,enabled", "display": 22, "n": 2], "macOS изменила набор экранов",
             "экран № 22 · флаги: подключён, включён · по счёту 2"),
            ("coordinator.collecting", ["disturbances": 0, "wake": true], "Собираю набор экранов", "помех 0 · после сна: да"),
            ("coordinator.verified", ["kind": "applied", "epoch": 3, "changed": 2], "Набор экранов подтверждён", "изменено 2 · эпоха 3 · что: применено"),
            ("coordinator.degraded", ["reason": "overridden_by_macos"], "Набор экранов не подтверждён", "причина: macOS вернула своё"),
            ("apply.start", ["attempt": 1, "option": "permanently", "moves": 2], "Записываю раскладку", "попытка 1 · сдвигов 2 · запись: постоянно"),
            ("apply.start", ["attempt": 1, "option": "forSession", "moves": 1, "plan": "левая (8,-1280)→(-2048,-1280)"], "Записываю раскладку",
             "попытка 1 · сдвигов 1 · запись: на сеанс · что сдвигаю: левая (8,-1280)→(-2048,-1280)"),
            ("apply.shadow", ["entries": 2], "Режим тени: экраны не тронуты", "расхождений 2"),
            ("layout.saved", ["displays": 4, "new_slots": 4], "Раскладка сохранена", "экранов 4 · новых мест 4"),
            ("layout.auto_apply", ["on": true], "Автовосстановление переключено", "включено: да"),
            ("write_check.done", ["outcome": "works", "ids_changed": false, "elapsed_ms": 25_031], "Проверка записи закончена",
             "мс 25031 · номера сменились: нет · итог: работает"),
            ("window.freeze", ["reason": "unstable"], "Окна замерли: экраны меняются", "причина: экраны меняются"),
            ("window.shadow", ["origin": "verified", "would_move": 3], "Окна: режим тени, ничего не двигаю", "когда: после подтверждения · сдвинула бы 3"),
            ("window.collapse", ["windows": 5, "from_displays": 2], "Окна сгреблись на один экран", "с экранов 2 · окон 5"),
            ("window.permission", ["trusted": false], "Право «Универсальный доступ» изменилось", "доверено: нет"),
        ]
        for (kind, fields, text, detail) in samples {
            let item = entry(kind, fields)
            #expect(item.text == text, "\(kind): \(item.text)")
            #expect(item.detail == detail, "\(kind): \(item.detail ?? "—")")
        }
        #expect(entry("coordinator.degraded").tone == .attention)
        #expect(entry("coordinator.verified").tone == .good)
        #expect(entry("window.store_error").tone == .bad)
        #expect(entry("settings.auto_apply_failed").tone == .bad)
    }

    @Test("Цвет по смыслу: готово — зелёный, повтор — оранжевый, ошибка и «ok: false» — красный, остальное спокойно")
    func tones() {
        #expect(entry("apply.done").tone == .good && entry("window.restore").tone == .good)
        #expect(entry("apply.retry").tone == .attention && entry("apply.rollback").tone == .attention)
        #expect(entry("apply.failed").tone == .bad)
        #expect(entry("apply.plan", ["ok": false]).tone == .bad, "ok: false краснит любое событие")
        #expect(entry("power.sleep").tone == .neutral)
        #expect(entry("display.reconfig").tone == .progress)
    }

    @Test("Незнакомое не прячется: вид события виден как есть, поля — по порядку ключей")
    func unknownKinds() {
        let unknown = entry("mystery", ["b": 2, "a": "x"])
        #expect(unknown.text == "mystery")
        #expect(unknown.detail == "a: x · b 2")
        let nested = entry("coordinator.новое_событие")
        #expect(nested.text == "Ожидание экранов: новое событие", "подчёркивания в хвосте заменяются пробелами")
        #expect(entry("apply.unknown_step").text == "Раскладка: unknown step")
        #expect(entry("window.snapshot").text == "Окна: снимок", "известные слова хвоста переводятся")
    }

    @Test("Список: новые сверху, номера строк сохраняются, времена как у событий")
    func orderAndIDs() {
        let events = [
            LogEvent("a", at: now.addingTimeInterval(-30)),
            LogEvent("b", at: now.addingTimeInterval(-20)),
            LogEvent("c", at: now.addingTimeInterval(-10)),
        ]
        let entries = JournalPresenter.entries(from: events)
        #expect(entries.map(\.text) == ["c", "b", "a"])
        #expect(entries.map(\.id) == [2, 1, 0])
        #expect(entries[0].time == now.addingTimeInterval(-10))
        #expect(JournalPresenter.entries(from: []).isEmpty)
    }

    @Test("Заготовка журнала целиком разбирается в понятные строки: ни одной «сырой»")
    func fixtureReadsWell() {
        let entries = JournalPresenter.entries(from: MonitorFixtures.journalEvents())
        #expect(entries.count == 15)
        for entry in entries {
            #expect(!entry.text.contains("."), "строка читается по-русски, а не как вид события: \(entry.text)")
            #expect(!entry.symbol.isEmpty)
        }
        #expect(entries.contains { $0.tone == .bad } && entries.contains { $0.tone == .good } && entries.contains { $0.tone == .attention })
    }

    @Test("Дни и время в журнале: «Сегодня», «Вчера», дата; секунды в часовом поясе")
    func dayNames() {
        let zone = MonitorFixtures.timeZone
        #expect(RussianText.dayName(now, now: now, timeZone: zone) == "Сегодня")
        #expect(RussianText.dayName(now.addingTimeInterval(-86_400), now: now, timeZone: zone) == "Вчера")
        #expect(RussianText.dayName(now.addingTimeInterval(-86_400 * 5), now: now, timeZone: zone) == "14.10")
        #expect(RussianText.clockWithSeconds(now.addingTimeInterval(7), timeZone: zone) == "15:32:07")
    }
}
