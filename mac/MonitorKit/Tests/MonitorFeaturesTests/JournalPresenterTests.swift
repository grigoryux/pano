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
        #expect(entry("apply.done", ["ok": true, "ms": 840]).detail == "успешно · заняло: 840 мс", "число и единица стоят вместе")
        #expect(entry("window.restore", ["placed": 7, "total": 9]).detail == "вернуто 7 · всего 9")
    }

    @Test("Настоящие события слоёв читаются по-русски: ни вида «coordinator.collecting», ни английских слов в значениях")
    func realKindsAreHuman() {
        let samples: [(String, [String: LogValue], String, String?)] = [
            ("app.start", ["version": "0.1.0", "build": "12"], "Программа запущена", "сборка: 12 · версия: 0.1.0"),
            ("display.reconfig", ["flags": "add,enabled", "display": 22, "n": 2], "macOS изменила набор экранов",
             "флаги: подключён, включён · экран № 22 · по счёту 2"),
            ("coordinator.collecting", ["disturbances": 0, "wake": true], "Собираю набор экранов", "помех 0 · после сна: да"),
            ("coordinator.verified", ["kind": "applied", "epoch": 3, "changed": 2], "Набор экранов подтверждён", "что: применено · изменено 2 · подтверждение № 3"),
            ("coordinator.degraded", ["reason": "overridden_by_macos"], "Набор экранов не подтверждён", "причина: macOS вернула своё"),
            ("apply.start", ["attempt": 1, "option": "permanently", "moves": 2], "Записываю раскладку", "попытка 1 · сдвигов 2 · запись: постоянно"),
            ("apply.start", ["attempt": 1, "option": "forSession", "moves": 1, "plan": "левая (8,-1280)→(-2048,-1280)"], "Записываю раскладку",
             "попытка 1 · сдвигов 1 · запись: на сеанс · что сдвигаю: левая (8,-1280)→(-2048,-1280)"),
            ("apply.shadow", ["entries": 2], "Само не возвращаю: экраны не тронуты", "расхождений 2"),
            ("layout.saved", ["displays": 4, "new_slots": 4], "Раскладка запомнена", "экранов 4 · новых мест 4"),
            ("layout.auto_apply", ["on": true], "«Возвращать само» переключено", "включено: да"),
            ("write_check.done", ["outcome": "works", "ids_changed": false, "elapsed_ms": 25_031], "Проверка записи закончена",
             "итог: запись держится · номера сменились: нет · заняло: 25031 мс"),
            ("window.freeze", ["reason": "unstable"], "Окна замерли: экраны меняются", "причина: экраны меняются"),
            ("window.shadow", ["origin": "verified", "would_move": 3], "Само не возвращаю: окна не двигаю", "когда: после подтверждения · сдвинула бы 3"),
            ("window.collapse", ["windows": 5, "from_displays": 2], "Окна сгреблись на один экран", "с экранов 2 · окон 5"),
            ("window.permission", ["trusted": false], "Право «Универсальный доступ»", "доверено: нет"),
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
        #expect(entry("window.restore_skipped", ["reason": "no_profile"]).tone == .neutral,
                "окна для набора ещё не запомнены — обычный путь первого запуска, не тревога")
        #expect(entry("window.restore_skipped", ["reason": "no_permission"]).tone == .attention, "без права — внимание")
        #expect(entry("window.permission", ["trusted": true]).tone == .good, "запуск с выданным правом — не тревога")
        #expect(entry("coordinator.degraded", ["reason": "unknown_set"]).tone == .neutral, "незнакомый набор при первом запуске — не тревога")
        #expect(entry("coordinator.degraded", ["reason": "partial"]).tone == .attention)
        #expect(entry("window.permission", ["trusted": false]).tone == .attention)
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

    @Test("Список: новые сверху; номер строки зависит от самого события, а не от места в выборке (окно журнала скользит — номера те же)")
    func orderAndStableIDs() {
        let a = LogEvent("a", at: now.addingTimeInterval(-30))
        let b = LogEvent("b", at: now.addingTimeInterval(-20))
        let c = LogEvent("c", at: now.addingTimeInterval(-10))
        let d = LogEvent("d", at: now)
        let entries = JournalPresenter.entries(from: [a, b, c])
        #expect(entries.map(\.text) == ["c", "b", "a"])
        #expect(Set(entries.map(\.id)).count == 3, "номера разные")
        #expect(entries[0].time == now.addingTimeInterval(-10))
        #expect(JournalPresenter.entries(from: []).isEmpty)

        // Окно журнала скользнуло: старое событие ушло, пришло новое. Оставшиеся строки сохраняют номера.
        let slid = JournalPresenter.entries(from: [b, c, d])
        #expect(slid.map(\.text) == ["d", "c", "b"])
        #expect(slid[1].id == entries[0].id && slid[2].id == entries[1].id, "c и b — те же строки")

        // Одинаковые события в ту же миллисекунду — разные строки.
        let twins = JournalPresenter.entries(from: [a, a])
        #expect(twins[0].id != twins[1].id)
    }

    @Test("Заготовка журнала целиком разбирается в понятные строки: ни одной «сырой»")
    func fixtureReadsWell() {
        let entries = JournalPresenter.entries(from: MonitorFixtures.journalEvents())
        #expect(entries.count == 17)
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

    // MARK: Метки слоёв вместо описаний значений Swift

    @Test("Отказ записи: метка и шаг переводятся, а не печатаются как «cg(step: …)»; цвет красный")
    func applyFailureLabels() {
        let failed = entry("apply.failed", ["failure": "cg", "step": "origin:правая", "code": 1001, "attempt": 2])
        #expect(failed.detail == "отказ: система отказала на записи · попытка 2 · шаг: положение экрана «правая» · код 1001")
        #expect(failed.tone == .bad)
        #expect(entry("apply.failed", ["failure": "cg", "step": "origin:#22", "code": 1001]).detail?.contains("положение экрана №22") == true)
        #expect(entry("apply.failed", ["failure": "cg", "step": "begin"]).detail?.contains("шаг: начало записи") == true)
        #expect(entry("apply.failed", ["failure": "cg", "step": "mode:левая"]).detail?.contains("режим экрана «левая»") == true)
        #expect(entry("coordinator.degraded", ["reason": "plan_failed", "failure": "mismatch"]).detail?.contains("получилось не то, что ждали") == true)
    }

    @Test("Проверка записи: что сдвигали, на сколько; итог красит строку по смыслу, а не «закончено — зелёное»")
    func writeCheckEntries() {
        let start = entry("write_check.start", ["kind": "swap", "screens": "левая,средняя", "hold_s": 20])
        #expect(start.detail == "что: обмен двух экранов местами · держать: 20 с · экраны: левая, средняя")
        #expect(entry("write_check.start", ["kind": "nudge", "screens": "правая", "dy": 24, "hold_s": 20]).detail?.contains("сдвиг: 24 пт") == true)
        func done(_ outcome: String) -> JournalEntry { entry("write_check.done", ["outcome": .string(outcome), "ids_changed": false, "elapsed_ms": 25_000]) }
        #expect(done("works").tone == .good)
        #expect(done("lost_during_hold").tone == .attention && done("lost_during_hold").detail?.contains("macOS вернула своё до конца выдержки") == true)
        #expect(done("overridden_by_system").tone == .attention && done("not_applied").tone == .attention)
        #expect(done("revert_failed").tone == .bad && done("failed").tone == .bad, "экраны не вернулись — красное")
    }

    @Test("«Окна возвращены» зелёное, только если что-то сдвинуто и проход не прерван")
    func windowRestoreTone() {
        #expect(entry("window.restore", ["planned": 3, "moved": 3, "aborted": false]).tone == .good)
        #expect(entry("window.restore", ["planned": 3, "moved": 0, "refused": 3, "aborted": false]).tone == .attention, "ни одно окно не сдвинулось")
        #expect(entry("window.restore", ["planned": 3, "moved": 1, "aborted": true]).tone == .attention, "проход прерван")
        #expect(entry("window.restore", ["planned": 0, "moved": 0, "aborted": false]).tone == .good, "двигать было нечего — это не провал")
    }

    @Test("Набор экранов и окна по экранам читаются по-русски, а не как «имя|номер|id|x,y,WxH@hz»")
    func screensAndWindowCounts() {
        let set = entry("display.set", [
            "reason": "poll", "active": 2, "count": 2,
            "keys": "TriFold-L|0|2|-2048,-1280,2048x1280@60;builtin|0|1|0,0,2056x1329@120",
            "win": "2:3;1:1;off:1", "win_all": 43,
        ])
        let detail = set.detail ?? ""
        #expect(detail.contains("экраны: TriFold-L №2: 2048×1280, угол −2048, −1280; Встроенный дисплей №1: 2056×1329, угол 0, 0"), "\(detail)")
        #expect(detail.contains("окон на экранах: №2 — 3; №1 — 1; вне экранов — 1") && detail.contains("окон всего 43"), "\(detail)")
        #expect(detail.hasPrefix("причина: опрос"), "суть первой, номера и списки — в хвосте: \(detail)")
        #expect(!detail.contains("|") && !detail.contains("@"), "\(detail)")
        #expect(JournalPresenter.screensList("не по формату") == "не по формату", "незнакомое остаётся как есть")
    }

    @Test("Настоящий вид «power.screens.wake» известен, прежний «screens.wake» тоже читается")
    func powerKinds() {
        #expect(entry("power.screens.sleep").text == "Экраны уснули" && entry("power.screens.wake").text == "Экраны проснулись")
        #expect(entry("screens.wake").text == "Экраны проснулись")
        #expect(JournalPresenter.hasPhrase("power.screens.wake") && !JournalPresenter.hasPhrase("power.screens.nothing"))
    }

    @Test("Журнал, правленный руками: число вне пределов целого не роняет окно")
    func hugeNumberDoesNotCrash() {
        let huge = entry("apply.done", ["ms": .double(1e30), "n": .double(.infinity)])
        #expect(huge.detail != nil)
        #expect(entry("apply.done", ["ms": .double(2.5)]).detail == "заняло: 2.5 мс")
    }
}
