import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макет стола на подложке, отдельно от страницы: его рисуют листы состояний и тесты — ровно тот вид, что на странице, а не копию.
// Сама страница — `Desk/`.
// ═══════════════════════════════════════════════════════════════════════════════

public struct CanvasCard: View {
    private let canvas: MonitorsCanvasModel
    private let now: Date
    private let icons: any AppIconProviding
    private let wallpapers: any WallpaperProviding
    private let dimming: [String: Int]
    private let viewedDesktops: [SlotID: String]
    private let returning: Bool
    private let onDropGhost: (String, GhostPlacement) -> Void

    public init(
        canvas: MonitorsCanvasModel, now: Date, icons: any AppIconProviding = NoAppIcons.shared,
        wallpapers: any WallpaperProviding = NoWallpapers.shared, dimming: [String: Int] = [:],
        viewedDesktops: [SlotID: String] = [:], returning: Bool = false,
        onDropGhost: @escaping (String, GhostPlacement) -> Void = { _, _ in }
    ) {
        self.canvas = canvas
        self.now = now
        self.icons = icons
        self.wallpapers = wallpapers
        self.dimming = dimming
        self.viewedDesktops = viewedDesktops
        self.returning = returning
        self.onDropGhost = onDropGhost
        wallpapers.refresh(for: canvas)
    }

    public var body: some View {
        MonitorsCanvas(
            canvas: canvas, now: now, icons: icons, wallpapers: wallpapers, dimming: dimming, viewedDesktops: viewedDesktops,
            returning: returning, showsPlaces: returning, onDropGhost: onDropGhost)
            .padding(16)
            .plate()
    }
}
