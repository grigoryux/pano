import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Стол: экраны в общих координатах (как их ставит система: встроенный в нулевой точке, экраны выше — с отрицательным Y), на них —
// окна из профиля значками приложений, а отсутствующий экран — пунктиром. Три панели режет одна картинка-панорама, как на настоящем
// столе. Окно можно перетащить: новое положение запоминается в профиле. Вся арифметика — в `CanvasTransform` и `WindowDrag`.
//
// ⚠️ Ничего на AppKit (ImageRenderer рисует такое «запрещающим знаком»): только фигуры, текст, картинки и жесты.
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамка холста: высота следует за шириной по форме раскладки (в пределах), чтобы экраны не искажались.
private struct CanvasFrame: Layout {
    let bounds: CGRect
    let padding: CGFloat
    let limits: ClosedRange<CGFloat>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 560
        return CGSize(width: width, height: CanvasTransform.height(for: width, bounds: bounds, padding: padding, limits: limits))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// Значок приложения: настоящий из системы, а если приложения нет (или идентификатора нет) — спокойный запасной знак окна.
struct AppIconView: View {
    let bundleID: String?
    let size: CGFloat
    let icons: any AppIconProviding

    var body: some View {
        if let bundleID, let image = icons.icon(forBundleID: bundleID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.72, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

struct MonitorsCanvas: View {
    let canvas: MonitorsCanvasModel
    let now: Date
    var icons: any AppIconProviding = NoAppIcons.shared
    /// Затемнение по местам экранов (проценты): тёмный слой на экране показывает, как он выглядит при выбранной яркости.
    var dimming: [String: Int] = [:]
    var limits: ClosedRange<CGFloat> = 150...340
    /// Поля вокруг экранов.
    var padding: CGFloat = 14
    /// Малый вид для панели из строки меню: только экраны с короткими подписями (место), без окон и без перетаскивания.
    var compact = false
    /// Владелец отпустил призрак на новом месте.
    var onDropGhost: (String, GhostPlacement) -> Void = { _, _ in }

    @State private var active: ActiveDrag?
    @Environment(\.colorScheme) private var scheme

    private static let space = "monitors-canvas"

    private struct ActiveDrag: Equatable {
        var id: String
        var drag: WindowDrag
    }

    var body: some View {
        if canvas.monitors.isEmpty {
            emptyState
        } else {
            CanvasFrame(bounds: canvas.bounds, padding: padding, limits: limits) {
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
        let transform = CanvasTransform(bounds: canvas.bounds, fitting: size, padding: padding)
        let screens = canvas.monitors.map { WindowDrag.Screen(slot: $0.slot, bounds: $0.bounds) }
        let highlighted = active?.drag.landing?.slot
        let span = transform.canvasRect(canvas.bounds)
        return ZStack(alignment: .topLeading) {
            ForEach(canvas.monitors) { monitor in
                ScreenTile(
                    monitor: monitor, rect: transform.canvasRect(monitor.bounds), span: span,
                    highlighted: highlighted == monitor.slot
                )
                .allowsHitTesting(false)
            }
            if !compact {
                ForEach(canvas.ghosts) { ghost in
                    if let global = canvas.globalFrame(of: ghost) {
                        ghostView(ghost, global: global, transform: transform, screens: screens)
                    }
                }
            }
            ForEach(canvas.monitors) { monitor in
                // Подпись и остальное поверх окон нажатий не ловят: окно под ними тянется как обычно.
                ScreenOverlay(
                    monitor: monitor, rect: transform.canvasRect(monitor.bounds), now: now, icons: icons,
                    dimming: dimming[monitor.slot.rawValue] ?? 0,
                    otherDesktops: compact ? [] : (canvas.desktops(for: monitor.slot)?.elsewhereApps ?? []), compact: compact
                )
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
        GhostTile(ghost: ghost, rect: rect, lifted: dragging, icons: icons)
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

/// Сам экран: рамка и картинка-панорама. Подключённый — светится панорамой, выключенный — тусклый, отсутствующий — пунктир.
private struct ScreenTile: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let span: CGRect
    let highlighted: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let radius: CGFloat = monitor.isBuiltIn ? 9 : 7
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let screen = RoundedRectangle(cornerRadius: max(radius - 2, 3), style: .continuous)
        ZStack {
            switch monitor.presence {
            case .active:
                shape.fill(scheme == .dark ? Color.black.opacity(0.62) : Color.black.opacity(0.18))
                screen
                    .fill(Panorama.fill(for: rect, span: span, scheme: scheme))
                    .padding(2.5)
                screen
                    .fill(Panorama.depth(scheme))
                    .padding(2.5)
                shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.20 : 0.55), lineWidth: 1)
            case .inactive:
                shape.fill(Color.primary.opacity(0.05))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
            case .ghost(let waiting):
                shape.fill(waiting == nil ? AnyShapeStyle(Color.primary.opacity(0.02)) : AnyShapeStyle(Palette.orange.opacity(0.07)))
                    .overlay(
                        shape.strokeBorder(
                            waiting == nil ? AnyShapeStyle(Palette.neutral) : AnyShapeStyle(Palette.orange),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 5])
                        )
                    )
            }
            if highlighted {
                shape.strokeBorder(Palette.blue, lineWidth: 2.5)
            }
        }
        .frame(width: rect.width, height: rect.height)
        // Рамка записывается ДО `.position`: позиционирующая обёртка занимает всё предложенное место, а не рамку экрана.
        .registerFrame("monitor.\(monitor.slot.rawValue)")
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Поверх окон: имя экрана, место, примечание («ждём · 7 с»), чип «на других столах» и затемнение.
private struct ScreenOverlay: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let now: Date
    let icons: any AppIconProviding
    let dimming: Int
    let otherDesktops: [AppOnScreen]
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let backdrop = Color.black.opacity(scheme == .dark ? 0.42 : 0.30)
        let size = RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))
        ZStack(alignment: .topLeading) {
            if dimming > 0, monitor.presence == .active {
                // Тёмный слой, как в настоящем затемнении: экран на столе показывает, какой он при выбранной яркости.
                RoundedRectangle(cornerRadius: monitor.isBuiltIn ? 9 : 7, style: .continuous)
                    .fill(Color.black.opacity(Double(dimming) / 100))
                    .padding(2.5)
            }
            HStack(spacing: 4) {
                if monitor.isBuiltIn, !compact {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(compact ? monitor.slot.rawValue : monitor.name)
                    .font(.system(size: compact ? 10 : 10.5, weight: .semibold))
                    .lineLimit(1)
                if let note {
                    Text(note.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(note.tone)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(monitor.isGhost ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 2 : 3)
            .background(Capsule().fill(monitor.presence == .active ? backdrop : Color.clear))
            .padding(compact ? 4 : 7)
            if !otherDesktops.isEmpty, monitor.presence == .active {
                OtherDesktopsChip(apps: otherDesktops, icons: icons)
                    .padding(7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(size: size))
    }

    private var note: (text: String, tone: Tone)? {
        switch monitor.presence {
        case .active: return nil
        case .inactive: return (compact ? "выкл." : "выключен", Palette.neutral)
        case .ghost(let waiting):
            if let waiting {
                let elapsed = RussianText.elapsed(Int(now.timeIntervalSince(waiting)))
                return (compact ? elapsed : "ждём · \(elapsed)", Palette.orange)
            }
            return (compact ? "нет" : "не подключён", Palette.neutral)
        }
    }

    private func accessibilityText(size: String) -> String {
        let state: String
        switch monitor.presence {
        case .active: state = "подключён"
        case .inactive: state = "выключен"
        case .ghost: state = "не подключён"
        }
        var text = "\(monitor.name), \(monitor.slot.rawValue), \(size), \(state)"
        if !otherDesktops.isEmpty {
            text += ", окон на других столах: \(otherDesktops.reduce(0) { $0 + $1.windows })"
        }
        return text
    }
}

/// «На других столах этого экрана»: значки приложений внахлёст и число окон. Номер стола без закрытых вызовов системы неизвестен.
struct OtherDesktopsChip: View {
    let apps: [AppOnScreen]
    let icons: any AppIconProviding

    var body: some View {
        let total = apps.reduce(0) { $0 + $1.windows }
        HStack(spacing: 5) {
            HStack(spacing: -5) {
                ForEach(Array(apps.prefix(3).enumerated()), id: \.element.id) { index, app in
                    AppIconView(bundleID: app.bundleID, size: 15, icons: icons)
                        .zIndex(Double(3 - index))
                }
            }
            Image(systemName: "square.on.square")
                .font(.system(size: 9, weight: .semibold))
            Text("\(total)")
                .font(Typo.number(10.5))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.black.opacity(0.5)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
    }
}

// MARK: - Окно на экране

/// Окно профиля: стеклянная плитка со значком приложения. Синяя — стоит на месте, оранжевая — вернётся сюда, пунктир — ждёт.
private struct GhostTile: View {
    let ghost: WindowGhost
    let rect: CGRect
    let lifted: Bool
    let icons: any AppIconProviding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let tone: Tone = ghost.state == .willMove ? Palette.orange : Palette.blue
        let width = max(rect.width, 6)
        let height = max(rect.height, 6)
        let iconSize = min(max(min(width, height) * 0.52, 0), 34)
        ZStack {
            switch ghost.state {
            case .waiting:
                shape.fill(Color.white.opacity(0.06))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            case .inPlace, .willMove:
                shape.fill(Color.white.opacity(lifted ? 0.30 : 0.16))
                    .overlay(shape.fill(tone.opacity(ghost.state == .willMove ? 0.30 : 0.10)))
                    .overlay(shape.strokeBorder(ghost.state == .willMove ? AnyShapeStyle(tone) : AnyShapeStyle(Color.white.opacity(0.55)), lineWidth: 1))
            }
            if iconSize >= 12 {
                AppIconView(bundleID: ghost.bundleID, size: iconSize, icons: icons)
                    .opacity(ghost.state == .waiting ? 0.55 : 1)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(lifted ? 0.34 : 0.14), radius: lifted ? 7 : 2, y: lifted ? 3 : 1)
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
