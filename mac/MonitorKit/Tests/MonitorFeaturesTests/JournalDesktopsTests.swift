import AppKit
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// Событие слоя окон `window.desktops`: откуда программа знает рабочие столы. Пишется при запуске и при смене источника;
// окно читает его по-русски: и сам вид события, и поле `source` с каждым из трёх значений.

@Suite("Журнал: источник рабочих столов читается по-русски")
struct JournalDesktopsTests {
    private func entry(_ fields: [String: LogValue]) -> JournalEntry {
        JournalPresenter.entry(LogEvent("window.desktops", fields, at: MonitorFixtures.referenceNow), id: 0)
    }

    @Test("Вид события известен: своя фраза без точки и значок из SF Symbols, цвет спокойный")
    func kindHasPhrase() {
        #expect(JournalPresenter.hasPhrase("window.desktops"))
        let shown = entry(["source": "skylight"])
        #expect(shown.text == "Рабочие столы: откуда программа их знает")
        #expect(!shown.text.contains("."), "фраза без точки: иначе окно приняло бы её за сырой вид события")
        #expect(NSImage(systemSymbolName: shown.symbol, accessibilityDescription: nil) != nil, "нет значка \(shown.symbol)")
        #expect(shown.tone == .neutral)
    }

    @Test("Поле «источник» и все три его значения — словами, а не метками «skylight», «file», «none»")
    func sourceValuesAreRussian() {
        #expect(entry(["source": "skylight"]).detail == "источник: ответ системы, точно и сразу")
        #expect(entry(["source": "file"]).detail == "источник: файл настроек системы, с задержкой")
        #expect(entry(["source": "none"]).detail == "источник: столы неизвестны")
        for label in ["skylight", "file", "none"] {
            let detail = entry(["source": .string(label)]).detail ?? ""
            #expect(!detail.contains(label), "метка «\(label)» осталась непереведённой: \(detail)")
        }
    }

    @Test("«Запомнить» по столам: сколько записей перенесено с неоткрытых столов и добавлено из последнего удачного — по-русски")
    func saveCountsAreRussian() {
        let saved = JournalPresenter.entry(
            LogEvent("window.save", ["pinned": true, "records": 5, "carried": 2, "filled": 1], at: MonitorFixtures.referenceNow), id: 0)
        #expect(saved.detail == "перенесено с неоткрытых столов 2 · добавлено из последнего удачного 1 · закреплено: да · записей 5", "\(saved.detail ?? "—")")
    }

    @Test("Отказ «Запомнить», когда открытый стол сменился во время записи: своя фраза без точки, причина по-русски, цвет «внимание»")
    func saveAbortedIsRussian() {
        let aborted = JournalPresenter.entry(LogEvent("window.save_aborted", ["why": "desktop_changed"], at: MonitorFixtures.referenceNow), id: 0)
        #expect(JournalPresenter.hasPhrase("window.save_aborted"))
        #expect(aborted.text == "Окна не запомнены: рабочий стол сменился во время записи" && !aborted.text.contains("."))
        #expect(aborted.detail == "почему: открытый рабочий стол сменился")
        #expect(aborted.tone == .attention)
        #expect(NSImage(systemSymbolName: aborted.symbol, accessibilityDescription: nil) != nil)
    }

    @Test("Окна «только сервера» без ответа о столе при «Запомнить» — числом, по-русски")
    func saveUnansweredIsRussian() {
        let saved = JournalPresenter.entry(
            LogEvent("window.save", ["pinned": true, "records": 3, "carried": 0, "filled": 0, "unanswered": 2], at: MonitorFixtures.referenceNow), id: 0)
        #expect(saved.detail?.contains("окон без ответа о столе 2") == true, "\(saved.detail ?? "—")")
    }

    @Test("Возврат окон отложен, потому что открытый стол сменился во время поиска окон: своя фраза без точки, причины по-русски, цвет спокойный")
    func restorePostponedIsRussian() {
        let postponed = JournalPresenter.entry(
            LogEvent("window.restore_postponed", ["origin": "pending", "why": "desktop_changed", "retry": true], at: MonitorFixtures.referenceNow), id: 0)
        #expect(JournalPresenter.hasPhrase("window.restore_postponed"))
        #expect(postponed.text == "Возврат окон отложен: рабочий стол сменился во время поиска окон" && !postponed.text.contains("."))
        #expect(postponed.detail == "почему: открытый рабочий стол сменился · когда: повтор отложенных · повторю сам: да", "\(postponed.detail ?? "—")")
        #expect(postponed.tone == .neutral)
        #expect(NSImage(systemSymbolName: postponed.symbol, accessibilityDescription: nil) != nil)
    }
}
