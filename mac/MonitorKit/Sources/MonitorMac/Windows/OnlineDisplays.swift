import AppKit
import CoreGraphics
import Foundation
import MonitorWindows

/// Подключённые экраны CoreGraphics для сверки ответа о столах: номер, UUID (`CGDisplayCreateUUIDFromDisplayID`, как в
/// `LiveDisplayProbe`), границы, активен ли. ТОЛЬКО ЧТЕНИЕ.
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
            return OnlineDisplay(runtimeID: id, uuid: uuid, bounds: CGDisplayBounds(id), isActive: CGDisplayIsActive(id) != 0)
        }
        return Snapshot(displays: Array(displays), mainID: CGMainDisplayID())
    }
}
