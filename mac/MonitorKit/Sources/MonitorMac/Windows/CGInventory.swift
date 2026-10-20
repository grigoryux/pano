import CoreGraphics
import Foundation
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Опись оконного сервера БЕЗ заголовков: номер окна, процесс, слой, границы, «на экране ли». Заголовки окон из
// оконного сервера не читаются никогда (иначе macOS спросит право на запись экрана): они приходят из Accessibility.
// Опись нужна для двух вещей: дешёвая сводка раз в 2 секунды и классификация того, чего Accessibility не видит
// (другой стол, свёрнуто, скрыто, служебное).
// ═══════════════════════════════════════════════════════════════════════════════

enum CGInventory {
    /// Все окна оконного сервера, включая лежащие вне экрана (другие столы, свёрнутые, скрытые).
    static func allWindows() -> [ServerWindow] {
        records(options: [.optionAll])
    }

    /// Только то, что на экране сейчас.
    static func onScreenWindows() -> [ServerWindow] {
        records(options: [.optionOnScreenOnly])
    }

    private static func records(options: CGWindowListOption) -> [ServerWindow] {
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var result: [ServerWindow] = []
        result.reserveCapacity(list.count)
        for info in list {
            guard let number = (info[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary)
            else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            result.append(ServerWindow(number: number, pid: pid, layer: layer, bounds: bounds, isOnScreen: onScreen))
        }
        return result
    }

    /// Дешёвая сводка для ритма снимков.
    static func snapshot() -> CGWindowSnapshot {
        CGWindowSnapshot(
            entries: onScreenWindows().filter(\.isKnown).map { CGWindowEntry(number: $0.number, pid: $0.pid, bounds: $0.bounds) }
        )
    }
}
