import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Холст мониторов: экраны в общих координатах (как их ставит система: встроенный в нулевой точке, экраны выше —
// с отрицательным Y), на них — призраки окон из профиля, а отсутствующий экран — пунктиром. Призрак окна можно
// перетащить: новое положение запоминается в профиле. Вся арифметика — в `CanvasTransform` и `WindowDrag`.
//
// ⚠️ Ничего на AppKit (ImageRenderer рисует такое «запрещающим знаком»): только фигуры, текст и жесты.
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамка холста: высота следует за шириной по форме раскладки (в пределах), чтобы экраны не искажались.
private struct CanvasFrame: Layout {
    let bounds: CGRect
    let padding: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 560
        return CGSize(width: width, height: CanvasTransform.height(for: width, bounds: bounds, padding: padding))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

struct MonitorsCanvas: View {
    let canvas: MonitorsCanvasModel
    let now: Date
    /// Владелец отпустил призрак на новом месте.
    var onDropGhost: (String, GhostPlacement) -> Void = { _, _ in }

    @State private var active: ActiveDrag?

    private static let space = "monitors-canvas"
    private static let padding: CGFloat = 14

    private struct ActiveDrag: Equatable {
        var id: String
        var drag: WindowDrag
    }

    var body: some View {
        if canvas.monitors.isEmpty {
            emptyState
        } else {
            CanvasFrame(bounds: canvas.bounds, padding: Self.padding) {
                GeometryReader { proxy in
                    scene(in: proxy.size)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Palette.neutral)
            Text("Нет данных об экранах")
                .font(Typo.row)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(RoundedRectangle(cornerRadius: Metrics.groupRadius, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: Сцена

    private func scene(in size: CGSize) -> some View {
        let transform = CanvasTransform(bounds: canvas.bounds, fitting: size, padding: Self.padding)
        let screens = canvas.monitors.map { WindowDrag.Screen(slot: $0.slot, bounds: $0.bounds) }
        let highlighted = active?.drag.landing?.slot
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Metrics.groupRadius, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: Metrics.groupRadius, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            ForEach(canvas.monitors) { monitor in
                MonitorTile(monitor: monitor, rect: transform.canvasRect(monitor.bounds), highlighted: highlighted == monitor.slot)
                    .allowsHitTesting(false)
            }
            ForEach(canvas.ghosts) { ghost in
                if let global = canvas.globalFrame(of: ghost) {
                    ghostView(ghost, global: global, transform: transform, screens: screens)
                }
            }
            ForEach(canvas.monitors) { monitor in
                // Подписи лежат поверх окон, но нажатий не ловят: окно под подписью тянется как обычно.
                MonitorLabel(monitor: monitor, rect: transform.canvasRect(monitor.bounds), now: now)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    @ViewBuilder
    private func ghostView(_ ghost: WindowGhost, global: CGRect, transform: CanvasTransform, screens: [WindowDrag.Screen]) -> some View {
        let dragging = active?.id == ghost.id
        let shownGlobal = dragging ? (active?.drag.landing?.frame ?? global) : global
        let rect = transform.canvasRect(shownGlobal)
        GhostTile(ghost: ghost, rect: rect, lifted: dragging)
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        var drag = active?.drag ?? WindowDrag(start: global, screens: screens, scale: transform.scale)
                        drag.translation = value.translation
                        active = ActiveDrag(id: ghost.id, drag: drag)
                    }
                    .onEnded { value in
                        guard var drag = active?.drag else { return }
                        drag.translation = value.translation
                        active = nil
                        if case .moved(let landing) = drag.end() {
                            onDropGhost(ghost.id, landing.placement)
                        }
                    }
            )
            .accessibilityLabel(ghost.accessibilityText(on: canvas.monitor(for: ghost.slot)?.name))
            .accessibilityHint("Перетащите, чтобы изменить сохранённое положение окна")
    }
}

// MARK: - Экран

/// Подложка экрана: подключённый — стекло с рамкой, выключенный — тусклый, отсутствующий — пунктир.
private struct MonitorTile: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let highlighted: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            switch monitor.presence {
            case .active:
                shape.fill(LinearGradient(
                    colors: [Color.primary.opacity(scheme == .dark ? 0.16 : 0.09), Color.primary.opacity(scheme == .dark ? 0.08 : 0.04)],
                    startPoint: .top, endPoint: .bottom
                ))
                .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.32 : 0.26), lineWidth: 1))
            case .inactive:
                shape.fill(Color.primary.opacity(0.03))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
            case .ghost(let waiting):
                shape.fill(waiting == nil ? AnyShapeStyle(Color.primary.opacity(0.02)) : AnyShapeStyle(Palette.orange.opacity(0.06)))
                    .overlay(
                        shape.strokeBorder(
                            waiting == nil ? AnyShapeStyle(Palette.neutral) : AnyShapeStyle(Palette.orange),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 5])
                        )
                    )
            }
            if highlighted {
                shape.strokeBorder(Palette.blue, lineWidth: 2)
            }
        }
        .frame(width: rect.width, height: rect.height)
        // Рамка записывается ДО `.position`: позиционирующая обёртка занимает всё предложенное место, а не рамку экрана.
        .registerFrame("monitor.\(monitor.slot.rawValue)")
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Подписи экрана поверх окон: имя из паспорта, размер, место; у отсутствующего — «не подключён» или «ждём · 7 с».
/// Каждая подпись на своей полупрозрачной подложке: окно под ней не мешает читать.
private struct MonitorLabel: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let now: Date
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let size = RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))
        let backdrop = scheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.62)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if monitor.isBuiltIn {
                        Image(systemName: "laptopcomputer")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(monitor.name)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(monitor.isGhost ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                Text(size)
                    .font(Typo.number(11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let note {
                    Text(note.text)
                        .font(Typo.caption.weight(.medium))
                        .foregroundStyle(note.tone)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(backdrop))
            .padding(6)
            Text(monitor.slot.rawValue)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(backdrop))
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(size: size))
    }

    private var note: (text: String, tone: Tone)? {
        switch monitor.presence {
        case .active: return nil
        case .inactive: return ("выключен", Palette.neutral)
        case .ghost(let waiting):
            if let waiting { return ("ждём · \(RussianText.elapsed(Int(now.timeIntervalSince(waiting))))", Palette.orange) }
            return ("не подключён", Palette.neutral)
        }
    }

    private func accessibilityText(size: String) -> String {
        let state: String
        switch monitor.presence {
        case .active: state = "подключён"
        case .inactive: state = "выключен"
        case .ghost: state = "не подключён"
        }
        return "\(monitor.name), \(monitor.slot.rawValue), \(size), \(state)"
    }
}

// MARK: - Призрак окна

private struct GhostTile: View {
    let ghost: WindowGhost
    let rect: CGRect
    let lifted: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let tone: Tone = ghost.state == .willMove ? Palette.orange : Palette.blue
        ZStack {
            switch ghost.state {
            case .waiting:
                shape.fill(Palette.blue.opacity(0.05))
                    .overlay(shape.strokeBorder(Palette.blue.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            case .inPlace, .willMove:
                shape.fill(tone.opacity(lifted ? 0.28 : 0.13))
                    .overlay(shape.strokeBorder(tone.opacity(0.62), lineWidth: 1))
            }
        }
        .frame(width: max(rect.width, 6), height: max(rect.height, 6))
        .shadow(color: .black.opacity(lifted ? 0.28 : 0), radius: lifted ? 6 : 0, y: lifted ? 3 : 0)
        .registerFrame("ghost.\(ghost.id)")
        .position(x: rect.midX, y: rect.midY)
        .motion(Motion.spring, value: lifted)
    }
}

extension WindowGhost {
    func accessibilityText(on screen: String?) -> String {
        let place = screen.map { "на экране \($0)" } ?? "на экране «\(slot.rawValue)»"
        switch state {
        case .inPlace: return "Окно \(place), стоит на месте"
        case .willMove: return "Окно \(place), будет возвращено сюда"
        case .waiting: return "Окно \(place), ждёт"
        }
    }
}
