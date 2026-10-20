import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays

/// Дополняет запись набора экранов числом окон на каждом экране — по оконному серверу, БЕЗ имён приложений и заголовков
/// (читаются только границы, слой и признак «на экране»). Это нужно, чтобы по журналу переподключений видеть, КАК система
/// сгребает окна на оставшийся экран и когда они расходятся обратно, — единственный способ проверить это на деле.
public enum WindowCountAnnotator {
    /// `win` — окна на экране сейчас: `номер:число;…` (только окна приложений от 100×100 pt, слой 0), `off` — вне всех экранов;
    /// `win_all` — всего окон приложений того же вида, включая скрытые и на других столах.
    public static func annotate(_ snapshot: DisplaySnapshot) -> [String: LogValue] {
        let onScreen = windows(options: [.optionOnScreenOnly, .excludeDesktopElements])
        let all = windows(options: [.optionAll, .excludeDesktopElements])
        var counts: [UInt32: Int] = [:]
        var outside = 0
        for center in onScreen {
            if let display = snapshot.active.first(where: { $0.bounds.contains(center) }) {
                counts[display.runtimeID, default: 0] += 1
            } else {
                outside += 1
            }
        }
        var parts = snapshot.active.sorted { $0.runtimeID < $1.runtimeID }.map { "\($0.runtimeID):\(counts[$0.runtimeID] ?? 0)" }
        parts.append("off:\(outside)")
        return ["win": .string(parts.joined(separator: ";")), "win_all": .int(all.count)]
    }

    /// Центры окон приложений. Имён и заголовков не читаем.
    private static func windows(options: CGWindowListOption) -> [CGPoint] {
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        var centers: [CGPoint] = []
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDictionary = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
                  rect.width >= 100, rect.height >= 100 else { continue }
            centers.append(CGPoint(x: rect.midX, y: rect.midY))
        }
        return centers
    }
}
