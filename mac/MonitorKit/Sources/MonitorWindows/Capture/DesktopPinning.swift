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
//   • закреплённые записи неоткрытых СУЩЕСТВУЮЩИХ обычных столов переносятся — не больше, чем окон этого приложения сейчас на том
//     столе (свежие первыми; окон нет — запись выпадает): если окно перетащили со стола на стол, дубля не будет;
//   • неоткрытый стол без закреплённых записей заполняется копиями записей «последнего хорошего» этого стола (новые номера записей,
//     тот же предел) — иначе первое «Запомнить» после обновления программы ничего бы не перенесло;
//   • записи удалённых столов, столов во весь экран и записи без стола не переносятся.
// ═══════════════════════════════════════════════════════════════════════════════

enum DesktopPinning {
    struct Result: Sendable, Equatable {
        var records: [WindowRecord]
        /// Закреплённых записей неоткрытых столов перенесено.
        var carried: Int
        /// Записей «последнего хорошего» добавлено на неоткрытые столы без закреплённых записей.
        var filled: Int
    }

    static func merge(
        snapshot: [WindowRecord], pinned: [WindowRecord], lastGood: [WindowRecord], scan: WindowScan, layout: DesktopLayout,
        makeID: () -> UUID = { UUID() }
    ) -> Result {
        // Неоткрытые существующие обычные столы — по порядку экранов и столов.
        var hidden: [String] = []
        for screen in layout.screens {
            for desktop in screen.desktops where !desktop.isCurrent && !desktop.isFullScreen && !layout.isOpen(desktop.id) {
                if !hidden.contains(desktop.id) { hidden.append(desktop.id) }
            }
        }
        // Сколько окон каждого приложения лежит сейчас на каждом неоткрытом столе. Окна открытых столов (и свёрнутые, которые видит
        // Accessibility) уже в снимке; здесь — окна, которые знает только оконный сервер.
        var capacity: [String: [String: Int]] = [:]
        for window in scan.cgOnly {
            guard case .on(let desktopID) = window.desktop, let bundleID = window.bundleID else { continue }
            capacity[desktopID, default: [:]][bundleID, default: 0] += 1
        }

        var records = snapshot
        var carried = 0
        var filled = 0
        for desktopID in hidden {
            let fromPinned = pinned.filter { $0.desktopID == desktopID }
            let source = fromPinned.isEmpty ? lastGood.filter { $0.desktopID == desktopID } : fromPinned
            for bundleID in Set(source.map(\.bundleID)).sorted() {
                let limit = capacity[desktopID]?[bundleID] ?? 0
                guard limit > 0 else { continue }
                let chosen = source
                    .filter { $0.bundleID == bundleID }
                    .sorted { ($0.lastSeen, $1.id.uuidString) > ($1.lastSeen, $0.id.uuidString) }
                    .prefix(limit)
                if fromPinned.isEmpty {
                    records += chosen.map { record in
                        var copy = record
                        copy.id = makeID()
                        return copy
                    }
                    filled += chosen.count
                } else {
                    records += chosen
                    carried += chosen.count
                }
            }
        }
        return Result(records: records, carried: carried, filled: filled)
    }

    /// На скольких разных столах лежат записи; `nil` — ни у одной записи стол неизвестен.
    static func desktopCount(_ records: [WindowRecord]) -> Int? {
        let desktops = Set(records.compactMap(\.desktopID))
        return desktops.isEmpty ? nil : desktops.count
    }
}
