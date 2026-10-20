import CoreGraphics
import Foundation
import MonitorCore
@testable import MonitorWindows

/// Временная папка на один тест; убирается сама.
final class TempDir: @unchecked Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "monitor-windows-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appending(path: name)
    }
}

/// Расстановка владельца (замер 19.10): ноутбук в (0,0), средняя над ним, левая слева от средней, правая справа выше.
enum Fixture {
    static let laptop: SlotID = "ноутбук"
    static let left: SlotID = "левая"
    static let middle: SlotID = "средняя"
    static let right: SlotID = "правая"

    static let bounds: [SlotID: CGRect] = [
        laptop: CGRect(x: 0, y: 0, width: 1728, height: 1117),
        middle: CGRect(x: 0, y: -1280, width: 2048, height: 1280),
        left: CGRect(x: -2048, y: -1280, width: 2048, height: 1280),
        right: CGRect(x: 2056, y: -1421, width: 2560, height: 1600),
    ]

    /// Высота строки меню в видимой области (сверху).
    static let menuBar: CGFloat = 38

    static func epoch(_ number: Int = 1, fingerprint: String = "set-A", complete: Bool = true, slots: [SlotID]? = nil) -> DisplayEpoch {
        let chosen = slots ?? [laptop, left, middle, right]
        var geometry: [SlotID: DisplayGeometry] = [:]
        for (index, slot) in chosen.enumerated() {
            geometry[slot] = DisplayGeometry(runtimeID: UInt32(index + 1), bounds: bounds[slot]!)
        }
        return DisplayEpoch(number: number, fingerprint: fingerprint, isComplete: complete, slots: geometry)
    }

    static func areas(slots: [SlotID]? = nil) -> [SlotID: DisplayArea] {
        var result: [SlotID: DisplayArea] = [:]
        for slot in slots ?? [laptop, left, middle, right] {
            let full = bounds[slot]!
            let visible = CGRect(x: full.minX, y: full.minY + menuBar, width: full.width, height: full.height - menuBar)
            result[slot] = DisplayArea(bounds: full, visibleFrame: visible)
        }
        return result
    }

    static func slotBounds(slots: [SlotID]? = nil) -> [SlotID: CGRect] {
        areas(slots: slots).mapValues(\.bounds)
    }

    static func handle(_ token: UInt64, pid: Int32 = 100) -> WindowHandle {
        WindowHandle(pid: pid, token: token)
    }

    static func live(
        _ token: UInt64,
        _ bundleID: String = "com.example.app",
        title: String = "",
        frame: CGRect,
        pid: Int32 = 100,
        ordinal: Int = 0,
        docURL: String? = nil,
        minimized: Bool = false,
        fullScreen: Bool = false,
        subrole: String = WindowRole.standardSubrole
    ) -> LiveWindow {
        LiveWindow(
            handle: handle(token, pid: pid),
            bundleID: bundleID,
            title: title,
            subrole: subrole,
            docURL: docURL,
            frame: frame,
            isMinimized: minimized,
            isFullScreen: fullScreen,
            ordinal: ordinal
        )
    }

    /// Запись окна, стоящего на экране `slot` в рамке `frame` (общие координаты).
    static func record(
        _ bundleID: String = "com.example.app",
        title: String = "",
        volatile: Bool = false,
        docURL: String? = nil,
        ordinal: Int = 0,
        slot: SlotID,
        frame: CGRect,
        minimized: Bool = false,
        fullScreen: Bool = false,
        id: UUID = UUID(),
        lastSeen: Date = Date(timeIntervalSince1970: 1_760_000_000)
    ) -> WindowRecord {
        WindowRecord(
            id: id,
            bundleID: bundleID,
            title: title,
            titleVolatile: volatile,
            docURL: docURL,
            ordinal: ordinal,
            isMinimized: minimized,
            isFullScreen: fullScreen,
            placement: Placement(frame: frame, slot: slot, displayBounds: bounds[slot]!),
            lastSeen: lastSeen
        )
    }

    /// Рамка в долях экрана → общие координаты.
    static func frame(on slot: SlotID, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        let display = bounds[slot]!
        return CGRect(x: display.minX + x, y: display.minY + y, width: width, height: height)
    }
}

/// Сравнение прямоугольников с запасом на плавающую точку.
func near(_ a: CGRect, _ b: CGRect, _ epsilon: CGFloat = 0.001) -> Bool {
    abs(a.minX - b.minX) <= epsilon && abs(a.minY - b.minY) <= epsilon
        && abs(a.width - b.width) <= epsilon && abs(a.height - b.height) <= epsilon
}
