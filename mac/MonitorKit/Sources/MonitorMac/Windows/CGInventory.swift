import AppKit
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

    /// Полная опись для рабочих столов: окна ВСЕХ столов (и не на экране) — слой 0, обычные приложения с Dock с идентификатором
    /// пакета (не сама программа и не скрытые ⌘H: их окон не видно ни на одном столе), не меньше 100×100 пт; по порядку описи
    /// оконного сервера (спереди назад). Приложение — по процессу (`NSRunningApplication`), заголовков нет.
    static func inventory() -> [CGWindowEntry] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var bundleByPID: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && !app.isTerminated && !app.isHidden && app.processIdentifier != ownPID {
            if let bundleID = app.bundleIdentifier { bundleByPID[app.processIdentifier] = bundleID }
        }
        return allWindows().compactMap { window in
            guard window.isKnown, let bundleID = bundleByPID[window.pid] else { return nil }
            return CGWindowEntry(number: window.number, pid: window.pid, bounds: window.bounds, bundleID: bundleID, isOnScreen: window.isOnScreen)
        }
    }

    /// Дешёвая сводка для ритма снимков: только то, что может попасть в профили, — окна слоя 0 приложений с Dock (не
    /// считая самой программы) размером не меньше 120×80 пт. Мерцание служебных окон (оверлеи, окна фоновых программ)
    /// сюда не входит: иначе оно бесконечно сбрасывало бы пятисекундное затишье, и опрос не наступал бы никогда.
    static func snapshot() -> CGWindowSnapshot {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let regular = Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID }
                .map(\.processIdentifier)
        )
        let minimum = LiveWindow.minimumTrackedSize
        let entries = onScreenWindows()
            .filter { $0.layer == 0 && regular.contains($0.pid) && $0.bounds.width >= minimum.width && $0.bounds.height >= minimum.height }
            .map { CGWindowEntry(number: $0.number, pid: $0.pid, bounds: $0.bounds) }
        return CGWindowSnapshot(entries: entries)
    }
}
