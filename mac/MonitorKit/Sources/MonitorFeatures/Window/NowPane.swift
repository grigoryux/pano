import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточка «Мониторы» — холст с легендой, отдельно от страницы: её рисуют листы состояний и тесты. Сама страница — `Desk/`.
// ═══════════════════════════════════════════════════════════════════════════════

// MARK: - Холст

/// Карточка «Экраны»: холст мониторов с подписями и пояснением цветов. Открыта наружу: листы состояний и тесты рисуют
/// ровно её, а не копию.
public struct CanvasCard: View {
    private let canvas: MonitorsCanvasModel
    private let now: Date
    private let icons: any AppIconProviding
    private let dimming: [String: Int]
    private let viewedDesktops: [SlotID: String]
    private let showsGhosts: Bool
    private let onDropGhost: (String, GhostPlacement) -> Void

    public init(
        canvas: MonitorsCanvasModel, now: Date, icons: any AppIconProviding = NoAppIcons.shared, dimming: [String: Int] = [:],
        viewedDesktops: [SlotID: String] = [:], showsGhosts: Bool = false,
        onDropGhost: @escaping (String, GhostPlacement) -> Void = { _, _ in }
    ) {
        self.canvas = canvas
        self.now = now
        self.icons = icons
        self.dimming = dimming
        self.viewedDesktops = viewedDesktops
        self.showsGhosts = showsGhosts
        self.onDropGhost = onDropGhost
    }

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(
                    text: "Мониторы",
                    trailing: canvas.monitors.isEmpty ? nil : "Подключено \(canvas.connectedCount) из \(canvas.monitors.count)"
                )
                MonitorsCanvas(
                    canvas: canvas, now: now, icons: icons, dimming: dimming, viewedDesktops: viewedDesktops,
                    showsGhosts: showsGhosts, onDropGhost: onDropGhost
                )
                if !canvas.monitors.isEmpty {
                    CanvasLegend(
                        showsWaiting: canvas.monitors.contains { if case .ghost(let since) = $0.presence { since != nil } else { false } },
                        showsMisplaced: canvas.desks.windows.contains(where: \.isMisplaced),
                        showsGhosts: showsGhosts,
                        showsDuplicate: canvas.monitors.contains { $0.presence == .active && $0.duplicateOf != nil }
                    )
                }
            }
        }
    }
}

/// Что значат знаки на столе. Редкие знаки («ждём монитор», «второй вход», окна не на месте) — только когда они на столе есть.
private struct CanvasLegend: View {
    let showsWaiting: Bool
    let showsMisplaced: Bool
    let showsGhosts: Bool
    var showsDuplicate = false

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 4) {
            item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(DeskTones.screen)
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(DeskTones.bezel, lineWidth: 1))), "монитор")
            item(AnyView(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(DeskTones.window)
                .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(DeskTones.windowEdge, lineWidth: 1))), "окно")
            if showsMisplaced {
                item(AnyView(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Palette.orange.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(Palette.orange, lineWidth: 1.5))), "окно не на месте")
            }
            if showsGhosts {
                item(AnyView(RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Palette.orange, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))), "куда встанет окно")
            }
            item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Palette.neutral, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))), "монитора нет")
            if showsWaiting {
                item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Palette.orange, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))), "ждём монитор")
            }
            if showsDuplicate {
                // Как плитка второго входа: подключён (рамка сплошная), но его не видно (почти пустой).
                item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.03))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Palette.orange, lineWidth: 1.5))), "второй вход")
            }
        }
        .accessibilityHidden(true)
    }

    private func item(_ swatch: AnyView, _ text: String) -> some View {
        HStack(spacing: 6) {
            swatch.frame(width: 16, height: 11)
            Text(text)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
        }
    }
}
