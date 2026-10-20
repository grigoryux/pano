import AppKit
import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows

/// Видимые области экранов (без строки меню и Dock) для подтверждённого набора. Единственное место, где переворачивается
/// ось Y: `NSScreen` считает от левого НИЖНЕГО угла главного экрана, всё остальное — от верхнего левого (CG).
///
/// `NSScreen` может отставать от CoreGraphics (CLAUDE.md), поэтому экран `NSScreen` принимается только если его
/// границы после переворота совпали с границами слоя экранов; иначе берутся границы экрана и запас на строку меню.
public struct ScreenAreaProvider: DisplayAreaProvider {
    /// Запас сверху, когда настоящую видимую область получить не удалось (строка меню с вырезом).
    public static let fallbackMenuBarInset: CGFloat = 38

    public init() {}

    public func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea] {
        await MainActor.run { Self.read(epoch) }
    }

    @MainActor
    static func read(_ epoch: DisplayEpoch) -> [SlotID: DisplayArea] {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? 0
        var screenByID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screenByID[number.uint32Value] = screen
            }
        }
        var result: [SlotID: DisplayArea] = [:]
        for (slot, geometry) in epoch.slots {
            let bounds = geometry.bounds
            if let screen = screenByID[geometry.runtimeID],
               nearlyEqual(flip(screen.frame, primaryHeight: primaryHeight), bounds) {
                result[slot] = DisplayArea(bounds: bounds, visibleFrame: flip(screen.visibleFrame, primaryHeight: primaryHeight))
            } else {
                result[slot] = fallback(bounds)
            }
        }
        return result
    }

    static func fallback(_ bounds: CGRect) -> DisplayArea {
        DisplayArea(
            bounds: bounds,
            visibleFrame: CGRect(x: bounds.minX, y: bounds.minY + fallbackMenuBarInset, width: bounds.width, height: max(0, bounds.height - fallbackMenuBarInset))
        )
    }

    /// Cocoa (начало внизу слева у главного экрана) → CG (начало вверху слева).
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func nearlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}
