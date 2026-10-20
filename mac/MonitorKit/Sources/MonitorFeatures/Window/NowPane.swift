import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточки главной страницы, которые живут отдельно от неё: «Экраны на столе» (холст с легендой, нужен и листам состояний) и «Что
// изменится» (разница экранов и окон, способ записи). Сама страница — `Desk/`.
// ═══════════════════════════════════════════════════════════════════════════════

// MARK: - Холст

/// Карточка «Экраны на столе»: холст мониторов с подписями и пояснением цветов. Открыта наружу: лист состояний
/// рисует ровно её, а не копию.
public struct CanvasCard: View {
    private let canvas: MonitorsCanvasModel
    private let now: Date
    private let icons: any AppIconProviding
    private let dimming: [String: Int]
    private let onDropGhost: (String, GhostPlacement) -> Void

    public init(
        canvas: MonitorsCanvasModel, now: Date, icons: any AppIconProviding = NoAppIcons.shared, dimming: [String: Int] = [:],
        onDropGhost: @escaping (String, GhostPlacement) -> Void = { _, _ in }
    ) {
        self.canvas = canvas
        self.now = now
        self.icons = icons
        self.dimming = dimming
        self.onDropGhost = onDropGhost
    }

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(
                    text: "Экраны на столе",
                    trailing: canvas.monitors.isEmpty ? nil : "Подключено \(canvas.connectedCount) из \(canvas.monitors.count)"
                )
                MonitorsCanvas(canvas: canvas, now: now, icons: icons, dimming: dimming, onDropGhost: onDropGhost)
                if !canvas.monitors.isEmpty {
                    CanvasLegend(
                        showsWaiting: canvas.monitors.contains { if case .ghost(let since) = $0.presence { since != nil } else { false } },
                        showsWindows: !canvas.ghosts.isEmpty
                    )
                }
            }
        }
    }
}

/// Что значат цвета на холсте.
private struct CanvasLegend: View {
    let showsWaiting: Bool
    let showsWindows: Bool

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 4) {
            item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.1))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))), "экран подключён")
            item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Palette.neutral, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))), "экрана нет")
            if showsWaiting {
                item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Palette.orange, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))), "ждём экран")
            }
            if showsWindows {
                item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.blue.opacity(0.2))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Palette.blue.opacity(0.75), lineWidth: 1))), "окно на месте")
                item(AnyView(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.orange.opacity(0.2))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Palette.orange.opacity(0.75), lineWidth: 1))), "окно вернётся сюда")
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
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть")
                    .registerFrame("preview.close")
                }
                if preview.layout == nil && preview.windows == nil {
                    HintLine(text: "Сравнивать не с чем: для этого набора экранов ничего не сохранено.")
                } else {
                    if let layout = preview.layout {
                        section("Экраны") {
                            if layout.isEmpty {
                                line("Раскладка уже верна — менять нечего", symbol: "checkmark.circle.fill", tone: Palette.green)
                            } else {
                                ForEach(layout.changes) { change in
                                    line(change.text, symbol: symbol(for: change), tone: change.kind == .missing ? Palette.neutral : Palette.blue)
                                }
                                if let persistence = layout.persistence {
                                    let row = PreviewPresenter.persistenceLine(persistence)
                                    line(row.text, symbol: row.symbol, tone: row.tone.palette)
                                }
                            }
                        }
                    }
                    if let windows = preview.windows {
                        section("Окна") {
                            // Что сказать, решает `PreviewPresenter`: отказ слоя — жёлтым, с причиной; «уже на местах» — только
                            // когда сдвигать нечего и причин нет.
                            ForEach(PreviewPresenter.windowLines(windows)) { row in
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

    private func symbol(for change: LayoutDiff.Change) -> String {
        switch change.kind {
        case .move: "arrow.right"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .missing: "minus.circle"
        }
    }
}
