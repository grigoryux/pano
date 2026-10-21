import AppKit
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Журнал: расстановки окон")
struct JournalArrangementsTests {
    @Test("У каждого действия с расстановками своя фраза без точки и значок; числа по-русски; имени расстановки в событии нет")
    func arrangementPhrases() {
        let kinds = ["window.arrangement_saved", "window.arrangement_selected", "window.arrangement_renamed", "window.arrangement_deleted"]
        for kind in kinds {
            #expect(JournalPresenter.hasPhrase(kind), "\(kind)")
            let entry = JournalPresenter.entry(LogEvent(kind, [:], at: MonitorFixtures.referenceNow), id: 0)
            #expect(!entry.text.contains(".") && !entry.text.contains(kind), "\(entry.text)")
            #expect(NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil) != nil, "\(kind)")
        }
        let deleted = JournalPresenter.entry(
            LogEvent("window.arrangement_deleted", ["arrangements": 1, "selected": true], at: MonitorFixtures.referenceNow), id: 0)
        #expect(deleted.detail == "расстановок 1 · была выбрана: да", "\(deleted.detail ?? "—")")
    }
}
