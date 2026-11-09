import Testing
@testable import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Имена профилей без имени от владельца: «Первый», «Второй», … (профиль — мужского рода, владелец 09.11.2026). Сохранённые имена не
// трогаются; прежние «Расстановка N» по-прежнему читаются «Первая», «Вторая» (рядом со словом «Расстановка» они читались как
// «Расстановка «Расстановка 2»», владелец 22.10.2026).
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Имена профилей по умолчанию: порядковые мужского рода; прежние «Расстановка N» — порядковыми, как раньше")
struct ArrangementNamesTests {
    @Test("Порядковые мужского рода до двадцатого, дальше — «Профиль N»")
    func ordinals() {
        #expect(ArrangementNames.ordinal(1) == "Первый")
        #expect(ArrangementNames.ordinal(3) == "Третий")
        #expect(ArrangementNames.ordinal(4) == "Четвёртый")
        #expect(ArrangementNames.ordinal(20) == "Двадцатый")
        #expect(ArrangementNames.ordinal(21) == "Профиль 21")
        #expect(ArrangementNames.ordinal(0) == "Профиль 0")
    }

    @Test("Следующее имя — по счёту нового, занятое пропускается без учёта регистра; свои имена владельца не мешают счёту")
    func next() {
        #expect(ArrangementNames.next(taken: []) == "Первый")
        #expect(ArrangementNames.next(taken: ["Работа"]) == "Второй")
        #expect(ArrangementNames.next(taken: ["Первый", "Второй"]) == "Третий", "пустое имя при «Первом» и «Втором» — «Третий»")
        #expect(ArrangementNames.next(taken: ["Первый", "Третий"]) == "Четвёртый", "третий по счёту, «Третий» занят — следующий")
        #expect(ArrangementNames.next(taken: ["Первый", "третий"]) == "Четвёртый", "«третий» строчными тоже занимает «Третий»")
        #expect(ArrangementNames.next(taken: ["Первая", "Вторая"]) == "Третий", "прежние имена женского рода не мешают: они остаются как есть")
    }

    @Test("Прежнее имя по умолчанию — порядковым женского рода, как читалось до профилей; имя владельца и похожие на него — нет")
    func migrated() {
        #expect(ArrangementNames.migrated("Расстановка 1") == "Первая")
        #expect(ArrangementNames.migrated("Расстановка 2") == "Вторая")
        #expect(ArrangementNames.migrated("Расстановка 21") == nil, "дальше двадцатой порядковых нет — имя остаётся")
        #expect(ArrangementNames.migrated("Расстановка 02") == nil, "так по умолчанию не называлось — значит, имя владельца")
        #expect(ArrangementNames.migrated("Расстановка 2 для монтажа") == nil)
        #expect(ArrangementNames.migrated("Работа") == nil)
        #expect(ArrangementNames.migrated("расстановка 2") == nil)
        #expect(ArrangementNames.legacyOrdinal(1) == "Первая" && ArrangementNames.legacyOrdinal(21) == "Расстановка 21")
    }
}
