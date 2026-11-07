import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Копии расстановок прежнего набора экранов для нового («Перенести»): новый тройной монитор с теми же именами панелей — другой
// набор, а расстановки владельца («Первая», «Вторая») остались у прежнего. Прежний набор не меняется. Чистая функция.
//
//   • номера — новые: и у расстановок (у прежнего набора свои, например `pinned-…` из файла схемы 1), и у записей (на номер записи
//     ссылаются отложенные, журнал отмены, «поставлено нами», «то же окно»). Имена, время, места и доли, заголовок, приложение,
//     документ, порядковый номер, «свёрнуто» и «во весь экран», «когда видели» — как были;
//   • выбранная — копия той, что просили (нажатая капсула), иначе копия выбранной у прежнего набора;
//   • стол записи остаётся, только если ТОЧНЫЙ источник столов говорит, что этот стол сейчас у того же места (столы ноутбука). Столы
//     новых панелей — другие, а столы прежних после отключения macOS сливает в ноутбук: такая привязка навсегда запретила бы пару
//     (`WindowMatcher.forbids`) и путала бы «ждёт стол N». Без стола запись ведёт себя, как до рабочих столов. Номер стола нигде не
//     хранится (`DesktopLayout`), поэтому «тот же по счёту стол» не найти.
// ═══════════════════════════════════════════════════════════════════════════════

public enum ArrangementCopies {
    public struct Copies: Sendable, Equatable {
        public var arrangements: [WindowArrangement]
        /// Номер копии, которая станет выбранной; `nil` — копировать нечего.
        public var activeID: String?
        /// Сколько записей окон скопировано (во всех расстановках).
        public var records: Int
        /// У скольких записей стол сохранён и у скольких сброшен (записи без стола не считаются ни там, ни там).
        public var desktopsKept: Int
        public var desktopsDropped: Int
    }

    /// Копии всех непустых расстановок `source`; выбранная — копия `wanted` (если она у `source` есть), иначе копия выбранной у `source`.
    public static func copies(
        of source: WindowProfile, selecting wanted: String?, layout: DesktopLayout,
        makeArrangementID: () -> String = { UUID().uuidString }, makeRecordID: () -> UUID = { UUID() }
    ) -> Copies {
        let chosen = wanted.flatMap { id in source.arrangements.first { $0.id == id }?.id }
            ?? source.activeArrangementID ?? source.arrangements.first?.id
        var arrangements: [WindowArrangement] = []
        var activeID: String?
        var records = 0
        var kept = 0
        var dropped = 0
        for arrangement in source.arrangements where !arrangement.records.isEmpty {
            var copy = arrangement
            copy.id = makeArrangementID()
            copy.records = []
            for original in arrangement.records {
                var record = original
                record.id = makeRecordID()
                if let id = original.desktopID {
                    record.desktopID = desktop(id, slot: original.placement.slot, layout: layout)
                    if record.desktopID == nil { dropped += 1 } else { kept += 1 }
                }
                copy.records.append(record)
            }
            records += copy.records.count
            if arrangement.id == chosen { activeID = copy.id }
            arrangements.append(copy)
        }
        return Copies(
            arrangements: arrangements, activeID: activeID ?? arrangements.first?.id, records: records, desktopsKept: kept,
            desktopsDropped: dropped)
    }

    /// Стол записи на месте `slot` в новом наборе: остаётся, только если источник столов точный и этот стол сейчас у того же места (при
    /// общих на все экраны столах — если такой стол есть). Иначе `nil` — «стол неизвестен».
    public static func desktop(_ id: String, slot: SlotID, layout: DesktopLayout) -> String? {
        guard layout.source == .exact else { return nil }
        if layout.sharedAcrossScreens { return layout.contains(id) ? id : nil }
        return layout.owner(of: id) == slot ? id : nil
    }
}
