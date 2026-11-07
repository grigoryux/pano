import AppKit
import CoreGraphics
import Foundation
import MonitorWindows

/// Подключённые экраны CoreGraphics для сверки ответа о столах: номер, UUID (`CGDisplayCreateUUIDFromDisplayID`, как в
/// `LiveDisplayProbe`), границы, есть ли у экрана место на рабочем столе. ТОЛЬКО ЧТЕНИЕ.
enum OnlineDisplays {
    struct Snapshot {
        var displays: [OnlineDisplay]
        var mainID: UInt32
        var activeCount: Int { displays.filter(\.isActive).count }
    }

    static func read() -> Snapshot {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        let displays = ids.prefix(Int(count)).map { id -> OnlineDisplay in
            var uuid: String?
            if let cfuuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
                uuid = CFUUIDCreateString(nil, cfuuid) as String
            }
            let active = isOnDesktop(active: CGDisplayIsActive(id) != 0, mirrors: CGDisplayMirrorsDisplay(id))
            return OnlineDisplay(runtimeID: id, uuid: uuid, bounds: CGDisplayBounds(id), isActive: active)
        }
        return Snapshot(displays: Array(displays), mainID: CGMainDisplayID())
    }

    /// Есть ли у экрана свои столы: он включён и не повторяет другой. У видеоповтора столов нет (программный повтор DisplayLink
    /// система держит активным) — считай его активным, и проверка «у каждого активного экрана есть столы» краснела бы.
    /// - Parameter master: что вернул `CGDisplayMirrorsDisplay` (`kCGNullDirectDisplay` — экран сам по себе).
    static func isOnDesktop(active: Bool, mirrors master: CGDirectDisplayID) -> Bool {
        active && master == kCGNullDirectDisplay
    }
}
