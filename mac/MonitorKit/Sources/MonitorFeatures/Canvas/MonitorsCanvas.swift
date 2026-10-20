import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Стол: экраны в общих координатах (как их ставит система: встроенный в нулевой точке, экраны выше — с отрицательным Y). Плитка
// экрана — ровная, как в «Системных настройках → Дисплеи» (без картинок и градиентов), у главного экрана — полоска строки меню.
// На плитке — НАСТОЯЩИЕ окна стола мини-окнами со значками приложений, в их размерах и местах, сзади наперёд; окно не на своём
// месте — в оранжевой рамке. Плитка показывает открытый стол экрана или тот, что владелец выбрал точкой у нижнего края плитки.
// Сохранённые места окон (призраки) видны только в «Что изменится» и только для показанного стола: оранжевый пунктир — куда
// встанет окно; его можно перетащить, новое место запомнится. Отсутствующий экран — серый пунктир, ожидаемый — оранжевый.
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
            Image(systemName: PanoIcon.window)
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
    /// Малый вид для панели из строки меню: экраны с короткими подписями (место) и точками столов, без окон, ничего не нажимается.
    var compact = false
    /// Какой неоткрытый стол показывает плитка экрана (выбран точкой); нет записи — открытый.
    var viewedDesktops: [SlotID: String] = [:]
    /// «Что изменится» открыто: на столе видны сохранённые места окон, которые сдвинутся, и их можно перетащить.
    var showsGhosts = false
    /// Владелец нажал точку стола у нижнего края плитки.
    var onSelectDesktop: (SlotID, String) -> Void = { _, _ in }
    /// Владелец отпустил призрак на новом месте.
    var onDropGhost: (String, GhostPlacement) -> Void = { _, _ in }

    @State private var active: ActiveDrag?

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
    }

    /// Какой стол показывает плитка экрана.
    private func shownDesktop(_ slot: SlotID) -> String? {
        viewedDesktops[slot] ?? canvas.desktops(for: slot)?.current?.id
    }

    // MARK: Сцена

    private func scene(in size: CGSize) -> some View {
        let transform = CanvasTransform(bounds: canvas.bounds, fitting: size, padding: padding)
        let screens = canvas.monitors.map { WindowDrag.Screen(slot: $0.slot, bounds: $0.bounds) }
        let highlighted = active?.drag.landing?.slot
        return ZStack(alignment: .topLeading) {
            ForEach(canvas.monitors) { monitor in
                ScreenTile(monitor: monitor, rect: transform.canvasRect(monitor.bounds), highlighted: highlighted == monitor.slot)
                    .allowsHitTesting(false)
            }
            if !compact {
                ForEach(canvas.monitors) { monitor in
                    if monitor.presence == .active {
                        windowsLayer(monitor, transform: transform)
                            .allowsHitTesting(false)
                    }
                }
            }
            ForEach(canvas.monitors) { monitor in
                // Подписи и затемнение поверх окон нажатий не ловят.
                ScreenOverlay(
                    monitor: monitor, rect: transform.canvasRect(monitor.bounds), now: now,
                    dimming: dimming[monitor.slot.rawValue] ?? 0,
                    desktops: canvas.desktops(for: monitor.slot), shownDesktop: shownDesktop(monitor.slot),
                    viewingOther: viewedDesktops[monitor.slot] != nil, compact: compact
                )
                .allowsHitTesting(false)
            }
            if showsGhosts, !compact {
                ForEach(movingGhosts) { ghost in
                    if let global = canvas.globalFrame(of: ghost) {
                        ghostView(ghost, global: global, transform: transform, screens: screens)
                    }
                }
            }
            if !showsGhosts {
                ForEach(canvas.monitors) { monitor in
                    if monitor.presence == .active, let desktops = canvas.desktops(for: monitor.slot), desktops.desktops.count > 1 {
                        DesktopDots(
                            slot: monitor.slot, desktops: desktops.desktops, shown: shownDesktop(monitor.slot),
                            rect: transform.canvasRect(monitor.bounds), compact: compact, onSelect: onSelectDesktop
                        )
                        .allowsHitTesting(!compact)
                        // В панели из строки меню точки не нажимаются — и для озвучки они не кнопки (стол назван в подписи плитки).
                        .accessibilityHidden(compact)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    /// Окна показанного стола экрана, сзади наперёд, обрезанные по плитке.
    private func windowsLayer(_ monitor: CanvasMonitor, transform: CanvasTransform) -> some View {
        let tile = transform.canvasRect(monitor.bounds)
        let windows = canvas.desks.windows(on: monitor.slot, desktopID: shownDesktop(monitor.slot))
        return ZStack(alignment: .topLeading) {
            ForEach(windows) { window in
                let rect = transform.canvasRect(window.frame).intersection(tile)
                if !rect.isNull, rect.width >= 3, rect.height >= 3 {
                    MiniWindow(window: window, rect: rect, icons: icons)
                }
            }
        }
    }

    /// Призраки, которые что-то значат в «Что изменится»: места окон показанного стола, куда окна сдвинутся.
    private var movingGhosts: [WindowGhost] {
        canvas.ghosts.filter { ghost in
            guard ghost.state == .willMove || active?.id == ghost.id else { return false }
            guard let desktop = ghost.desktopID else { return true }
            return desktop == shownDesktop(ghost.slot)
        }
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

// MARK: - Цвета плиток

/// Цвета стола — ровные, без градиентов; «экран» — спокойный серо-голубой, окна — светлые плашки.
enum DeskTones {
    static let screen = Tone(0xCBD3DE, dark: 0x2A2F38)
    static let bezel = Tone(light: Color.black.opacity(0.16), dark: Color.white.opacity(0.15))
    static let menuBar = Tone(light: Color.white.opacity(0.62), dark: Color.white.opacity(0.09))
    static let window = Tone(light: Color.white.opacity(0.94), dark: Color(hex: 0x454A54))
    static let windowTitle = Tone(light: Color.black.opacity(0.055), dark: Color.white.opacity(0.07))
    static let windowEdge = Tone(light: Color.black.opacity(0.13), dark: Color.white.opacity(0.11))
    static let label = Tone(light: Color.white.opacity(0.82), dark: Color.black.opacity(0.42))
}

// MARK: - Экран

/// Сам экран: ровная плитка в рамке. Главный — с полоской строки меню. Выключенный — тусклый, отсутствующий — пунктир.
private struct ScreenTile: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let highlighted: Bool

    var body: some View {
        let radius: CGFloat = monitor.isBuiltIn ? 9 : 7
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack(alignment: .top) {
            switch monitor.presence {
            case .active:
                shape.fill(DeskTones.screen)
                if monitor.bounds.origin == .zero {
                    // Главный экран (со строкой меню): как в «Системных настройках → Дисплеи».
                    Rectangle()
                        .fill(DeskTones.menuBar)
                        .frame(height: max(2.5, rect.height * 0.035))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous))
                }
                shape.strokeBorder(DeskTones.bezel, lineWidth: 1)
            case .inactive:
                shape.fill(Color.primary.opacity(0.04))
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
                shape.strokeBorder(Color.accentColor, lineWidth: 2.5)
            }
        }
        .frame(width: rect.width, height: rect.height)
        // Рамка записывается ДО `.position`: позиционирующая обёртка занимает всё предложенное место, а не рамку экрана.
        .registerFrame("monitor.\(monitor.slot.rawValue)")
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Окно на плитке: светлая плашка со строкой заголовка и значком приложения. Не на своём месте — оранжевая рамка.
private struct MiniWindow: View {
    let window: DeskWindow
    let rect: CGRect
    let icons: any AppIconProviding

    var body: some View {
        let radius = min(max(min(rect.width, rect.height) * 0.06, 2), 5)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let titleHeight = min(max(rect.height * 0.09, 2), 6)
        let iconSize = min(min(rect.width, rect.height) * 0.42, 28)
        ZStack(alignment: .top) {
            shape.fill(DeskTones.window)
            Rectangle()
                .fill(DeskTones.windowTitle)
                .frame(height: titleHeight)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous))
            if window.isMisplaced {
                shape.fill(Palette.orange.opacity(0.10))
                shape.strokeBorder(Palette.orange, lineWidth: 1.5)
            } else {
                shape.strokeBorder(DeskTones.windowEdge, lineWidth: 1)
            }
            if iconSize >= 11 {
                AppIconView(bundleID: window.bundleID, size: iconSize, icons: icons)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Поверх окон: имя экрана, номер показанного стола, примечание («ждём · 7 с») и затемнение.
private struct ScreenOverlay: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let now: Date
    let dimming: Int
    let desktops: ScreenDesktops?
    let shownDesktop: String?
    let viewingOther: Bool
    var compact = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if dimming > 0, monitor.presence == .active {
                // Тёмный слой, как в настоящем затемнении: экран на столе показывает, какой он при выбранной яркости.
                RoundedRectangle(cornerRadius: monitor.isBuiltIn ? 9 : 7, style: .continuous)
                    .fill(Color.black.opacity(Double(dimming) / 100))
            }
            // На узкой плитке подпись стола уходит целиком, а имя экрана остаётся: какой стол показан, видно и по точкам.
            ViewThatFits(in: .horizontal) {
                label(note: note)
                label(note: monitor.presence == .active ? nil : note)
            }
            .padding(compact ? 4 : 6)
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func label(note: (text: String, tone: AnyShapeStyle)?) -> some View {
        HStack(spacing: 4) {
            if monitor.isBuiltIn, !compact {
                Image(systemName: PanoIcon.builtInDisplay)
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
        .foregroundStyle(monitor.isGhost ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, compact ? 2 : 3)
        .background(Capsule().fill(monitor.presence == .active ? AnyShapeStyle(DeskTones.label) : AnyShapeStyle(Color.clear)))
    }

    /// Подпись рядом с именем: состояние экрана, а у подключённого — какой стол показан (когда столов больше одного).
    private var note: (text: String, tone: AnyShapeStyle)? {
        switch monitor.presence {
        case .active:
            guard !compact, let desktops, desktops.desktops.count > 1,
                  let shown = desktops.desktops.first(where: { $0.id == shownDesktop }) else { return nil }
            // Показан неоткрытый стол — номер оранжевым (это просмотр, а не то, что на экране сейчас); полностью — в озвучке.
            let name = DesktopNames.short(shown)
            return viewingOther ? ("· \(name)", AnyShapeStyle(Palette.orange)) : ("· \(name)", AnyShapeStyle(.secondary))
        case .inactive:
            return (compact ? "выкл." : "выключен", AnyShapeStyle(Palette.neutral))
        case .ghost(let waiting):
            if let waiting {
                let elapsed = RussianText.elapsed(Int(now.timeIntervalSince(waiting)))
                return (compact ? elapsed : "ждём · \(elapsed)", AnyShapeStyle(Palette.orange))
            }
            return (compact ? "нет" : "не подключён", AnyShapeStyle(Palette.neutral))
        }
    }

    private var accessibilityText: String {
        let size = RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))
        let state: String
        switch monitor.presence {
        case .active: state = "подключён"
        case .inactive: state = "выключен"
        case .ghost: state = "не подключён"
        }
        var text = "\(monitor.name), \(monitor.slot.rawValue), \(size), \(state)"
        if let desktops, desktops.desktops.count > 1, let shown = desktops.desktops.first(where: { $0.id == shownDesktop }) {
            text += viewingOther ? ", показан \(DesktopNames.long(shown)) (не открыт)" : ", открыт \(DesktopNames.long(shown))"
        }
        return text
    }
}

/// Точки столов у нижнего края плитки: какой стол показан и сколько их. Нажатие показывает на плитке окна того стола.
private struct DesktopDots: View {
    let slot: SlotID
    let desktops: [DesktopOnScreen]
    let shown: String?
    let rect: CGRect
    let compact: Bool
    let onSelect: (SlotID, String) -> Void

    var body: some View {
        let dot: CGFloat = compact ? 4 : 6
        let hit: CGFloat = compact ? 7 : 14
        let fits = rect.height >= (compact ? 26 : 44) && CGFloat(desktops.count) * hit + 12 <= rect.width
        if fits {
            HStack(spacing: compact ? 2 : 1) {
                ForEach(desktops) { desktop in
                    Button {
                        onSelect(slot, desktop.id)
                    } label: {
                        mark(desktop, size: dot)
                            .frame(width: hit, height: hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(DesktopNames.long(desktop).capitalizedFirst)
                    .accessibilityLabel(DesktopNames.long(desktop).capitalizedFirst + (desktop.isCurrent ? ", открыт" : ""))
                    .accessibilityAddTraits(desktop.id == shown ? .isSelected : [])
                    .registerFrame("desk.\(slot.rawValue).\(desktop.id)")
                }
            }
            .padding(.horizontal, compact ? 3 : 4)
            .background(Capsule().fill(DeskTones.label))
            .position(x: rect.midX, y: rect.maxY - (compact ? 6 : 11))
        }
    }

    @ViewBuilder
    private func mark(_ desktop: DesktopOnScreen, size: CGFloat) -> some View {
        let isShown = desktop.id == shown
        // Показан неоткрытый стол — его точка оранжевая, как подпись «· стол N»; открытый остаётся залитым серым.
        let style: AnyShapeStyle = if isShown {
            desktop.isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.orange)
        } else {
            desktop.isCurrent ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary)
        }
        switch desktop.kind {
        case .fullScreen:
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(isShown ? style : AnyShapeStyle(Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 1.5, style: .continuous).strokeBorder(style, lineWidth: 1))
                .frame(width: size + 1, height: size - 1)
        case .regular:
            Circle()
                .fill(isShown || desktop.isCurrent ? style : AnyShapeStyle(Color.clear))
                .overlay(Circle().strokeBorder(style, lineWidth: 1))
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Сохранённое место окна («Что изменится»)

/// Куда встанет окно: оранжевый пунктир со значком приложения. Перетаскивается — новое место запоминается.
private struct GhostTile: View {
    let ghost: WindowGhost
    let rect: CGRect
    let lifted: Bool
    let icons: any AppIconProviding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let width = max(rect.width, 6)
        let height = max(rect.height, 6)
        let iconSize = min(max(min(width, height) * 0.42, 0), 28)
        ZStack {
            // Светлая плашка окна под оранжевой тонировкой: место читается как «окно встанет сюда», а не как тёмная дыра.
            shape.fill(DeskTones.window.opacity(lifted ? 0.85 : 0.6))
            shape.fill(Palette.orange.opacity(lifted ? 0.24 : 0.14))
            shape.strokeBorder(Palette.orange, style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
            if iconSize >= 11 {
                AppIconView(bundleID: ghost.bundleID, size: iconSize, icons: icons)
                    .opacity(0.9)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(lifted ? 0.30 : 0), radius: lifted ? 6 : 0, y: lifted ? 3 : 0)
        .contentShape(shape)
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

// MARK: - Названия столов

/// Как называть стол: «стол 2», «рабочий стол 2» (как в Mission Control), «во весь экран».
enum DesktopNames {
    /// Коротко, для плитки: «стол 2».
    static func short(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "стол \($0)" } ?? "открытый стол"
        case .fullScreen: "во весь экран"
        }
    }

    /// Полно, для подсказки и озвучки: «рабочий стол 2».
    static func long(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "рабочий стол \($0)" } ?? "открытый стол"
        case .fullScreen: "программа во весь экран"
        }
    }
}

extension String {
    /// Первая буква заглавная («Рабочий стол 2» в подсказке).
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
