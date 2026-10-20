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
}
