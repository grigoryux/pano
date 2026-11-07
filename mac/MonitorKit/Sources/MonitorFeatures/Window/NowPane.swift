import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточки главной страницы, которые живут отдельно от неё: «Экраны» (холст с легендой, нужен листам состояний и тестам)
// и «Что изменится» (разница экранов и окон, способ записи; места окон при этом видны на столе). Сама страница — `Desk/`.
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

// MARK: - Что изменится

struct PreviewCard: View {
    let preview: ChangePreview
    let model: AppModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Что изменится")
                        .font(Typo.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        model.dismissPreview()
                    } label: {
                        Image(systemName: PanoIcon.close)
                            .font(.system(size: 15))
                    }
                    .buttonStyle(QuietIconButtonStyle(size: 24))
                    .accessibilityLabel("Закрыть")
                    .registerFrame("preview.close")
                }
                if preview.layout == nil && preview.windows == nil {
                    HintLine(text: "Сравнивать не с чем: мониторы ещё не запомнены.")
                } else {
                    if let layout = preview.layout {
                        section("Мониторы") {
                            // Что сказать, решает `PreviewPresenter`: пара, поменявшаяся местами, — одной строкой, без координат;
                            // причина «только до выхода из системы» — по имени монитора.
                            ForEach(PreviewPresenter.layoutLines(layout)) { row in
                                line(row.text, symbol: row.symbol, tone: row.tone.palette)
                            }
                        }
                    }
                    if let windows = preview.windows {
                        section("Окна") {
                            // Что сказать, решает `PreviewPresenter`: отказ слоя — жёлтым, с причиной; «уже на местах» — только
                            // когда сдвигать нечего и причин нет.
                            ForEach(PreviewPresenter.windowLines(windows, autoRestore: model.settings.autoRestore)) { row in
                                line(row.text, symbol: row.symbol, tone: row.tone.palette)
                            }
                        }
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func line(_ text: String, symbol: String, tone: Tone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: 16)
            Text(text)
                .font(Typo.row.weight(.regular))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

}
