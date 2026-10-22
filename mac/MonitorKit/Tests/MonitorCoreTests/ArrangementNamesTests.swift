import Testing
@testable import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Имена расстановок без имени от владельца: «Первая», «Вторая», … Прежние «Расстановка N» рядом со словом «Расстановка» в окне читались
// как «Расстановка «Расстановка 2»» (владелец 22.10.2026).
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Имена расстановок по умолчанию: порядковые, прежние «Расстановка N» — порядковыми")
struct ArrangementNamesTests {
    @Test("Порядковые до двадцатой, дальше — «Расстановка N»")
    func ordinals() {
        #expect(ArrangementNames.ordinal(1) == "Первая")
        #expect(ArrangementNames.ordinal(4) == "Четвёртая")
        #expect(ArrangementNames.ordinal(20) == "Двадцатая")
        #expect(ArrangementNames.ordinal(21) == "Расстановка 21")
        #expect(ArrangementNames.ordinal(0) == "Расстановка 0")
    }

    @Test("Следующее имя — по счёту новой, занятое пропускается; свои имена владельца не мешают счёту")
    func next() {
        #expect(ArrangementNames.next(taken: []) == "Первая")
        #expect(ArrangementNames.next(taken: ["Работа"]) == "Вторая")
        #expect(ArrangementNames.next(taken: ["Первая", "Третья"]) == "Четвёртая", "третья по счёту, «Третья» занята — следующая")
    }

    @Test("Прежнее имя по умолчанию — порядковым; имя владельца и похожие на него — нет")
    func migrated() {
        #expect(ArrangementNames.migrated("Расстановка 1") == "Первая")
        #expect(ArrangementNames.migrated("Расстановка 2") == "Вторая")
        #expect(ArrangementNames.migrated("Расстановка 21") == nil, "дальше двадцатой порядковых нет — имя остаётся")
        #expect(ArrangementNames.migrated("Расстановка 02") == nil, "так по умолчанию не называлось — значит, имя владельца")
        #expect(ArrangementNames.migrated("Расстановка 2 для монтажа") == nil)
        #expect(ArrangementNames.migrated("Работа") == nil)
        #expect(ArrangementNames.migrated("расстановка 2") == nil)
    }
}
