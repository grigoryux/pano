import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Сейчас»: состояние крупно, холст мониторов с призраками окон, две группы действий (экраны и окна) и
// «Что изменится». Модель только читается; нажатия идут через `model.perform`.
// ═══════════════════════════════════════════════════════════════════════════════

struct NowPane: View {
    let model: AppModel

    var body: some View {
        PaneContainer {
            StatusHero(model: model)
            CanvasCard(canvas: model.canvas, now: model.now) { id, placement in
                model.dropGhost(id, at: placement)
            }
            HStack(alignment: .top, spacing: 14) {
                ActionGroupCard(
                    title: "Экраны", caption: nil, commands: [.saveLayout, .previewChanges, .applyLayout],
                    hint: model.layoutHint, model: model
                )
                ActionGroupCard(
                    title: "Окна", caption: windowCaption, commands: [.saveWindows, .applyWindows, .undo],
                    hint: model.windowsHint, model: model
                )
            }
            .fixedSize(horizontal: false, vertical: true)
            if let preview = model.preview {
                PreviewCard(preview: preview, model: model)
                    .transition(.opacity)
            }
        }
        .motion(Motion.appear, value: model.preview)
    }

    /// «Видно 9 из 29 — остальные на других столах, свёрнуты или служебные».
    private var windowCaption: String? {
        let counts = model.windowState.counts
        guard counts.known > 0 else { return nil }
        return "Видно \(counts.seen) из \(counts.known): остальные на других столах, свёрнуты или служебные"
    }
}

// MARK: - Состояние

private struct StatusHero: View {
    let model: AppModel

    var body: some View {
        let presentation = model.presentation
        let tone = presentation.tone.palette
        Card(padding: 16, radius: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    IconBadge(symbol: presentation.symbol, tone: tone, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(presentation.title)
                            .font(.system(size: 17, weight: .semibold))
                            .contentTransition(.numericText())
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle = presentation.subtitle {
                            Text(subtitle)
                                .font(Typo.row.weight(.regular))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .motion(Motion.number, value: presentation.title)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 12)
                    if let action = presentation.callToAction {
                        Button(action.title) { model.perform(action.command) }
                            .buttonStyle(GlassButtonStyle(.prominent))
                            .registerFrame("hero.callToAction")
                    }
                }
                if !model.canvas.monitors.isEmpty {
                    ScreenChips(canvas: model.canvas, now: model.now)
                }
            }
        }
    }
}

/// Экраны набора чипами: подключён, выключен или ждём.
private struct ScreenChips: View {
    let canvas: MonitorsCanvasModel
    let now: Date

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 6) {
            ForEach(canvas.monitors) { monitor in
                chip(monitor)
            }
        }
    }

    private func chip(_ monitor: CanvasMonitor) -> some View {
        HStack(spacing: 6) {
            marker(monitor)
            Text(monitor.name)
                .font(Typo.caption.weight(.medium))
            if let note = note(monitor) {
                Text(note)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Palette.chip))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func marker(_ monitor: CanvasMonitor) -> some View {
        switch monitor.presence {
        case .active:
            StateDot(Palette.green)
        case .inactive:
            StateDot(Palette.neutral)
        case .ghost(let waiting):
            Circle()
                .strokeBorder(
                    waiting == nil ? AnyShapeStyle(Palette.neutral) : AnyShapeStyle(Palette.orange),
                    style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])
                )
                .frame(width: 8, height: 8)
        }
    }

    private func note(_ monitor: CanvasMonitor) -> String? {
        switch monitor.presence {
        case .active: nil
        case .inactive: "выключен"
        case .ghost(let waiting):
            waiting.map { "ждём · \(RussianText.elapsed(Int(now.timeIntervalSince($0))))" } ?? "нет"
        }
    }
}

// MARK: - Холст

/// Карточка «Экраны на столе»: холст мониторов с подписями и пояснением цветов. Открыта наружу: лист состояний
/// рисует ровно её, а не копию.
public struct CanvasCard: View {
    private let canvas: MonitorsCanvasModel
    private let now: Date
    private let onDropGhost: (String, GhostPlacement) -> Void

    public init(canvas: MonitorsCanvasModel, now: Date, onDropGhost: @escaping (String, GhostPlacement) -> Void = { _, _ in }) {
        self.canvas = canvas
        self.now = now
        self.onDropGhost = onDropGhost
    }

    public var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(
                    text: "Экраны на столе",
                    trailing: canvas.monitors.isEmpty ? nil : "Подключено \(canvas.connectedCount) из \(canvas.monitors.count)"
                )
                MonitorsCanvas(canvas: canvas, now: now, onDropGhost: onDropGhost)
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

// MARK: - Действия

private struct ActionGroupCard: View {
    let title: String
    let caption: String?
    let commands: [AppCommand]
    let hint: String?
    let model: AppModel

    var body: some View {
        let spec = model.menuSpec
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(Typo.title)
                    .accessibilityAddTraits(.isHeader)
                if let caption {
                    Text(caption)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(commands, id: \.self) { command in
                    if let item = spec.command(command), let busy = model.busyActivity(for: command) {
                        ActionButtonRow(
                            command: item, busyActivity: busy, activity: model.activity,
                            prominent: command == .applyLayout && item.enabled, perform: { model.perform($0) }
                        )
                    }
                }
                if let hint {
                    HintLine(text: hint)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Что изменится

private struct PreviewCard: View {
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
                            }
                        }
                    }
                    if let windows = preview.windows {
                        section("Окна") {
                            if windows.planned == 0 {
                                line("Окна уже на местах — сдвигать нечего", symbol: "checkmark.circle.fill", tone: Palette.green)
                            } else {
                                line("Сдвинула бы \(RussianText.windows(windows.planned))", symbol: "macwindow", tone: Palette.blue)
                            }
                            ForEach(windows.reasons, id: \.self) { reason in
                                line(reason.text, symbol: "exclamationmark.circle", tone: Palette.orange)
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
