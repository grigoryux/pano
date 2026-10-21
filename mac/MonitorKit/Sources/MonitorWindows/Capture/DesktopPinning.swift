import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// «Запомнить» по рабочим столам — только по надёжным столам опроса (точный источник, столы не менялись за время опроса); без них
// «Запомнить» как раньше: закрепляется снимок видимых окон.
//
// Accessibility видит окна только открытых столов, поэтому снимок описывает лишь их. Чтобы «Запомнить» на столе 1 не стирало стол 2:
//   • открытые столы (открытый стол каждого экрана; при открытом столе программы во весь экран обычные столы этого экрана скрыты)
//     заменяются снимком;
//   • записи неоткрытых СУЩЕСТВУЮЩИХ обычных столов переносятся по паре «стол + приложение»: закреплённые записи этой пары, а если
//     их нет — копии записей «последнего хорошего» этой пары (новые номера записей). Иначе браузер, открытый на столе 2 после
//     закрепления мессенджера, не сохранился бы;
//   • записей переносится не больше, чем окон этого приложения сейчас на том столе, и КАКИЕ — решают настоящие окна: оконный сервер
//     знает их рамки, запись встаёт в пару с окном, к рамке которого её место ближе всего (назначение один к одному), «видели
//     последней» — только последним признаком. У записей одного «Запомнить» отметка «видели» одинаковая, и без рамок решал бы
//     случай: осталась бы запись закрытого или перенесённого окна (потом встанет не туда или дубль);
//   • записи удалённых столов, столов во весь экран и записи без стола не переносятся.
// Окна «только сервера», о столе которых источник не ответил, предел не пополняют: их число идёт в журнал (без имён).
// ═══════════════════════════════════════════════════════════════════════════════

enum DesktopPinning {
    struct Result: Sendable, Equatable {
        var records: [WindowRecord]
        /// Закреплённых записей неоткрытых столов перенесено.
        var carried: Int
        /// Записей «последнего хорошего» добавлено на неоткрытые столы (по парам «стол + приложение» без закреплённых записей).
        var filled: Int
        /// Окон «только сервера» без ответа о столе у приложений, чьи записи ждали переноса: предел их не учёл.
        var unanswered: Int
        /// С каким окном оконного сервера встала в пару каждая перенесённая или добавленная запись (номер записи → номер окна).
        var windowNumbers: [UUID: Int]
    }

    /// - Parameter copyCarried: записи переносятся в НОВУЮ расстановку («Запомнить как новую»): перенесённые из выбранной — копии под
    ///   новыми номерами, чтобы у расстановок не было общих записей (правка одной не задевала другую).
    static func merge(
        snapshot: [WindowRecord], pinned: [WindowRecord], lastGood: [WindowRecord], scan: WindowScan, layout: DesktopLayout,
        slotBounds: [SlotID: CGRect], copyCarried: Bool = false, makeID: () -> UUID = { UUID() }
    ) -> Result {
        // Неоткрытые существующие обычные столы — по порядку экранов и столов.
        var hidden: [String] = []
        for screen in layout.screens {
            for desktop in screen.desktops where !desktop.isCurrent && !desktop.isFullScreen && !layout.isOpen(desktop.id) {
                if !hidden.contains(desktop.id) { hidden.append(desktop.id) }
            }
        }
        // Окна каждого приложения на каждом неоткрытом столе — их знает только оконный сервер (окна открытых столов и свёрнутые,
        // которые видит Accessibility, уже в снимке).
        var windows: [String: [String: [CGOnlyWindow]]] = [:]
        for window in scan.cgOnly {
            guard case .on(let desktopID) = window.desktop, let bundleID = window.bundleID else { continue }
            windows[desktopID, default: [:]][bundleID, default: []].append(window)
        }

        var result = Result(records: snapshot, carried: 0, filled: 0, unanswered: 0, windowNumbers: [:])
        var waiting = Set<String>()  // приложения, чьи записи ждали переноса
        for desktopID in hidden {
            let pinnedHere = pinned.filter { $0.desktopID == desktopID }
            let lastGoodHere = lastGood.filter { $0.desktopID == desktopID }
            for bundleID in Set(pinnedHere.map(\.bundleID)).union(lastGoodHere.map(\.bundleID)).sorted() {
                waiting.insert(bundleID)
                let fromPinned = pinnedHere.filter { $0.bundleID == bundleID }
                let candidates = fromPinned.isEmpty ? lastGoodHere.filter { $0.bundleID == bundleID } : fromPinned
                let here = windows[desktopID]?[bundleID] ?? []
                for (record, window) in assign(candidates, to: here, slotBounds: slotBounds) {
                    var kept = record
                    if fromPinned.isEmpty || copyCarried { kept.id = makeID() }
                    if fromPinned.isEmpty {
                        result.filled += 1
                    } else {
                        result.carried += 1
                    }
                    result.windowNumbers[kept.id] = window.number
                    result.records.append(kept)
                }
            }
        }
        result.unanswered = scan.cgOnly.filter { window in
            window.desktop == .unknown && window.bundleID.map(waiting.contains) == true
        }.count
        return result
    }

    /// Какие записи с какими окнами: назначение один к одному, где сумма расстояний от места записи до рамки окна наименьшая;
    /// при равенстве — свежее «видели последней», затем номер записи (порядок не случаен). Записей больше, чем окон, — лишние
    /// выпадают; окон больше — лишние окна остаются без записи. Порядок итога — порядок записей.
    static func assign(_ records: [WindowRecord], to windows: [CGOnlyWindow], slotBounds: [SlotID: CGRect]) -> [(WindowRecord, CGOnlyWindow)] {
        guard !records.isEmpty, !windows.isEmpty else { return [] }
        let freshness = records.indices.sorted { left, right in
            (records[left].lastSeen, records[left].id.uuidString) < (records[right].lastSeen, records[right].id.uuidString)
        }
        var rank = [Int](repeating: 0, count: records.count)
        for (position, index) in freshness.enumerated() { rank[index] = position }
        let weights = records.indices.map { row in
            windows.map { window in
                // Ближе — тяжелее; вес всегда больше нуля (ноль у венгерского алгоритма — «пары нет»), свежесть — младшие разряды.
                let closeness = max(1, 1_000_000 - Int64(min(999_999, distance(of: records[row], to: window.bounds, slotBounds: slotBounds).rounded())))
                return closeness * 1_000 + Int64(min(rank[row], 999))
            }
        }
        let assignment = Hungarian.maximize(weights)
        return records.indices.compactMap { row in assignment[row].map { (records[row], windows[$0]) } }
    }

    /// Насколько место записи далеко от рамки окна: сдвиг начала плюс разница размеров (в пунктах). Экрана записи нет — очень далеко.
    static func distance(of record: WindowRecord, to frame: CGRect, slotBounds: [SlotID: CGRect]) -> CGFloat {
        guard let bounds = slotBounds[record.placement.slot] else { return 999_999 }
        let target = record.placement.target(onDisplay: bounds)
        return target.travel(to: frame) + abs(target.width - frame.width) + abs(target.height - frame.height)
    }

    /// На скольких разных столах лежат записи; `nil` — ни у одной записи стол неизвестен.
    static func desktopCount(_ records: [WindowRecord]) -> Int? {
        let desktops = Set(records.compactMap(\.desktopID))
        return desktops.isEmpty ? nil : desktops.count
    }
}
