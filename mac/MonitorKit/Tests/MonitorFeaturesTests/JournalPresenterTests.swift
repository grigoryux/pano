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
        #expect(entry("display.reconfig", ["count": 3, "flags": "add"]).detail == "экранов 3 · флаги: add")
        #expect(entry("display.set", ["count": 4, "complete": true]).detail == "набор полный · экранов 4")
        #expect(entry("display.set", ["count": 2, "complete": false]).detail == "набор неполный · экранов 2")
        #expect(entry("coordinator.assembling", ["have": 3, "want": 4]).text == "Набор экранов собирается")
        #expect(entry("coordinator.assembling", ["have": 3, "want": 4]).detail == "есть 3 · нужно 4")
        #expect(entry("apply.done", ["ok": true, "ms": 840]).detail == "840 мс · успешно")
        #expect(entry("window.restore", ["placed": 7, "total": 9]).detail == "вернуто 7 · всего 9")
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
