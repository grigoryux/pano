import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточки экранов: у каждого экрана своё имя, размер, яркость и приложения. Яркость — затемнение картинки поверх экрана:
// настоящей подсветкой панелей программа управлять не может (они не отвечают на команды, правая идёт через DisplayLink).
// Приложения — значки из системы: на нынешнем столе этого экрана и на других столах (номер стола без закрытых вызовов системы
// неизвестен, известно лишь «на другом»).
// ═══════════════════════════════════════════════════════════════════════════════

struct ScreenCards: View {
    let model: AppModel

    var body: some View {
        let monitors = Self.ordered(model.canvas.monitors)
        if !monitors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 196, maximum: 340), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(monitors) { monitor in
                        ScreenCard(model: model, monitor: monitor, desktops: model.canvas.desktops(for: monitor.slot))
                    }
                }
                HintLine(text: "Яркость здесь — затемнение картинки поверх экрана: подсветкой самих панелей программа управлять не может.")
            }
        }
    }

    /// Внешние экраны слева направо, встроенный — последним.
    static func ordered(_ monitors: [CanvasMonitor]) -> [CanvasMonitor] {
        let external = monitors.filter { !$0.isBuiltIn }.sorted { ($0.bounds.minX, $0.bounds.minY) < ($1.bounds.minX, $1.bounds.minY) }
        return external + monitors.filter(\.isBuiltIn)
    }
}

struct ScreenCard: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?

    var body: some View {
        let connected = monitor.presence == .active
        Card(padding: 14, radius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                header(connected: connected)
                brightness(connected: connected)
                AppsBlock(desktops: desktops, icons: model.icons, connected: connected)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func header(connected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                marker
                Text(monitor.name)
                    .font(Typo.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            HStack(spacing: 6) {
                Text(monitor.slot.rawValue)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Palette.chip))
                Text(subtitle)
                    .font(Typo.number(11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var subtitle: String {
        switch monitor.presence {
        case .active: RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))
        case .inactive: "выключен"
        case .ghost(let waiting): waiting == nil ? "не подключён" : "ждём"
        }
    }

    @ViewBuilder
    private var marker: some View {
        switch monitor.presence {
        case .active: StateDot(Palette.green)
        case .inactive: StateDot(Palette.neutral)
        case .ghost(let waiting):
            Circle()
                .strokeBorder(
                    waiting == nil ? AnyShapeStyle(Palette.neutral) : AnyShapeStyle(Palette.orange),
                    style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])
                )
                .frame(width: 8, height: 8)
        }
    }

    private func brightness(connected: Bool) -> some View {
        let slot = monitor.slot
        let value = model.brightness(for: slot)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .lastTextBaseline) {
                BigNumber("\(value)", unit: "%", size: 34)
                Spacer(minLength: 4)
                Text("Яркость")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
            GlassSlider(
                value: Binding(
                    get: { Double(model.brightness(for: slot)) },
                    set: { model.setBrightness(Int($0.rounded()), for: slot, persist: false) }
                ),
                in: Double(AppModel.minimumBrightness)...100,
                step: Double(DimmingRules.step),
                tint: Palette.blue,
                isEnabled: connected,
                accessibilityLabel: "Яркость экрана \(monitor.name)",
                valueText: { "\(Int($0.rounded())) процентов" },
                onEditingChanged: { editing in
                    if !editing { model.persistDimming() }
                }
            )
            .registerFrame("brightness.\(slot.rawValue)")
        }
    }
}

/// Приложения экрана: значки на нынешнем столе и сводка про другие столы.
private struct AppsBlock: View {
    let desktops: ScreenDesktops?
    let icons: any AppIconProviding
    let connected: Bool

    private static let visible = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let desktops, !desktops.currentApps.isEmpty {
                let here = desktops.currentApps
                HStack(spacing: -4) {
                    ForEach(Array(here.prefix(Self.visible).enumerated()), id: \.element.id) { index, app in
                        AppIconView(bundleID: app.bundleID, size: 24, icons: icons)
                            .zIndex(Double(Self.visible - index))
                    }
                    if here.count > Self.visible {
                        Text("+\(here.count - Self.visible)")
                            .font(Typo.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 10)
                    }
                }
                Text("На столе: \(RussianText.windows(desktops.currentWindows))")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(connected ? "Окон на столе не видно" : "Окон нет")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
            if let desktops, !desktops.elsewhereApps.isEmpty {
                HStack(spacing: 6) {
                    HStack(spacing: -3) {
                        ForEach(Array(desktops.elsewhereApps.prefix(4).enumerated()), id: \.element.id) { index, app in
                            AppIconView(bundleID: app.bundleID, size: 15, icons: icons)
                                .zIndex(Double(4 - index))
                        }
                    }
                    Text("На других столах: \(desktops.elsewhereWindows)")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
