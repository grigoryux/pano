import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Стол: экраны в общих координатах (как их ставит система: встроенный в нулевой точке, экраны выше — с отрицательным Y). Плитка
// экрана — ровная, как в «Системных настройках → Дисплеи» (без картинок и градиентов), у главного экрана — полоска строки меню.
// На плитке — НАСТОЯЩИЕ окна стола мини-окнами со значками приложений, в их размерах и местах, сзади наперёд; окно не на своём
// месте — в оранжевой рамке. Плитка показывает открытый стол экрана или тот, что владелец выбрал точкой у нижнего края плитки.
// Сохранённые места окон (призраки) видны, только пока мышь над «Вернуть» («куда встанут окна»), и только для показанного стола:
// оранжевый пунктир — куда встанет окно; его можно перетащить, новое место запомнится. Отсутствующий экран — серый пунктир, ожидаемый —
// оранжевый; они стоят рядом с подключёнными и лежат ПОД ними (слои — `scene`). Второй вход монитора (тот же монитор ещё раз, через
// DisplayLink, невидимый) — почти пустая плитка в сплошной оранжевой рамке: он подключён, но его не видно. Подпись — на светлой капсуле у
// каждой плитки.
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
    /// Место пропавшего монитора, который на деле подключён, но не узнан (`AppModel.unrecognizedSlot`): у него «не узнан», а не
    /// «не подключён».
    var unrecognized: SlotID?
    /// Какой неоткрытый стол показывает плитка экрана (выбран точкой); нет записи — открытый.
    var viewedDesktops: [SlotID: String] = [:]
    /// Видно, куда встанут окна (мышь над «Вернуть»): на столе — сохранённые места окон, которые сдвинутся, и их можно перетащить.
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
            Text("Нет данных о мониторах")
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

    /// Слои снизу вверх: мониторы, которых нет на рабочем столе (плитка, подпись, запомненные окна) → настоящие плитки → их окна →
    /// их подписи и затемнение → места окон («куда встанут») → точки столов. Отсутствующий мост ставит рядом с настоящими
    /// (`AbsentMonitorLayout`), а если место всё же легло под плитку (листы, заготовки), настоящая закрывает его, а не наоборот: пунктир
    /// прежних мониторов поверх подключённых и подписи друг на друге (владелец 07.11.2026) больше не получатся.
    private func scene(in size: CGSize) -> some View {
        let transform = CanvasTransform(bounds: canvas.bounds, fitting: size, padding: padding)
        let screens = canvas.monitors.map { WindowDrag.Screen(slot: $0.slot, bounds: $0.bounds) }
        let highlighted = active?.drag.landing?.slot
        let live = canvas.monitors.filter { $0.presence == .active }
        let away = canvas.monitors.filter { $0.presence != .active }
        return ZStack(alignment: .topLeading) {
            ForEach(away) { monitor in
                tile(monitor, transform: transform, highlighted: highlighted)
                overlay(monitor, transform: transform)
            }
            ForEach(live) { monitor in
                tile(monitor, transform: transform, highlighted: highlighted)
            }
            if !compact {
                ForEach(live) { monitor in
                    windowsLayer(monitor, transform: transform)
                        .allowsHitTesting(false)
                }
            }
            ForEach(live) { monitor in
                overlay(monitor, transform: transform)
            }
            if showsGhosts, !compact {
                ForEach(movingGhosts) { ghost in
                    if let global = canvas.globalFrame(of: ghost) {
                        ghostView(ghost, global: global, transform: transform, screens: screens)
                    }
                }
            }
            if !showsGhosts {
                ForEach(live) { monitor in
                    if let desktops = canvas.desktops(for: monitor.slot), desktops.desktops.count > 1 {
                        DesktopDots(
                            slot: monitor.slot, desktops: desktops.desktops, shown: shownDesktop(monitor.slot),
                            rect: transform.canvasRect(monitor.bounds), compact: compact, icons: icons, onSelect: onSelectDesktop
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

    private func tile(_ monitor: CanvasMonitor, transform: CanvasTransform, highlighted: SlotID?) -> some View {
        ScreenTile(
            monitor: monitor, rect: transform.canvasRect(monitor.bounds), highlighted: highlighted == monitor.slot,
            attention: monitor.isGhost && monitor.slot == unrecognized)
            .allowsHitTesting(false)
    }

    /// Подпись, примечание, затемнение и запомненные окна отсутствующего. Поверх окон нажатий не ловят.
    private func overlay(_ monitor: CanvasMonitor, transform: CanvasTransform) -> some View {
        ScreenOverlay(
            monitor: monitor, rect: transform.canvasRect(monitor.bounds), now: now,
            dimming: dimming[monitor.slot.rawValue] ?? 0,
            desktops: canvas.desktops(for: monitor.slot), shownDesktop: shownDesktop(monitor.slot),
            viewingOther: viewedDesktops[monitor.slot] != nil,
            remembered: monitor.isGhost ? canvas.ghosts.filter { $0.slot == monitor.slot } : [],
            icons: icons, compact: compact, unrecognized: monitor.isGhost && monitor.slot == unrecognized
        )
        .allowsHitTesting(false)
    }

    /// Окна показанного стола экрана, сзади наперёд, обрезанные по плитке. Значок каждого — в видимой части окна (`IconPlacement`).
    private func windowsLayer(_ monitor: CanvasMonitor, transform: CanvasTransform) -> some View {
        let tile = transform.canvasRect(monitor.bounds)
        let shown = canvas.desks.windows(on: monitor.slot, desktopID: shownDesktop(monitor.slot)).compactMap { window -> (DeskWindow, CGRect)? in
            let rect = transform.canvasRect(window.frame).intersection(tile)
            guard !rect.isNull, rect.width >= 3, rect.height >= 3 else { return nil }
            return (window, rect)
        }
        // Поверх окон лежат подпись экрана (слева сверху) и номера столов (снизу по центру): значки под ними не прячутся.
        var overlays = [CGRect(x: tile.minX, y: tile.minY, width: min(tile.width * 0.62, 170), height: 26)]
        if let count = canvas.desktops(for: monitor.slot)?.desktops.count, count > 1 {
            let width = CGFloat(count) * 21 + 10
            overlays.append(CGRect(x: tile.midX - width / 2, y: tile.maxY - 28, width: width, height: 26))
        }
        let spots = IconPlacement.spots(for: shown.map(\.1), maxSize: { min(min($0.width, $0.height) * 0.42, 28) }, overlays: overlays)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(shown.enumerated()), id: \.element.0.id) { index, item in
                MiniWindow(bundleID: item.0.bundleID, misplaced: item.0.isMisplaced, rect: item.1, icon: spots[index], icons: icons)
            }
        }
    }

    /// Призраки, которые что-то значат, пока видно «куда встанут окна»: места окон показанного стола, куда окна сдвинутся.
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
    // Окно — непрозрачное: сквозь полупрозрачное просвечивали значки окон сзади (замер на живом столе владельца).
    static let window = Tone(0xF7F7F9, dark: 0x454A54)
    static let windowTitle = Tone(light: Color.black.opacity(0.06), dark: Color.white.opacity(0.07))
    static let windowEdge = Tone(light: Color.black.opacity(0.17), dark: Color.white.opacity(0.11))
    /// Тень окна на плитке — короткая (радиус 1 pt): широкая мягкая в светлой теме читалась как градиентная полоса.
    static let windowShadow = Color.black.opacity(0.16)
    static let label = Tone(light: Color.white.opacity(0.82), dark: Color.black.opacity(0.42))
}

// MARK: - Экран

/// Сам экран на столе: лицо плитки (`MonitorTileFace`), подсветка места, куда бросают окно, и рамка для тестов.
private struct ScreenTile: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let highlighted: Bool
    /// Отсутствующий требует действия (подключён, но не узнан): пунктир оранжевый, как у ожидаемого.
    var attention = false

    var body: some View {
        ZStack {
            MonitorTileFace(monitor: monitor, size: rect.size, attention: attention)
            if highlighted {
                RoundedRectangle(cornerRadius: MonitorTileFace.radius(monitor), style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
            }
        }
        .frame(width: rect.width, height: rect.height)
        // Рамка записывается ДО `.position`: позиционирующая обёртка занимает всё предложенное место, а не рамку экрана.
        .registerFrame("monitor.\(monitor.slot.rawValue)")
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Лицо плитки экрана — одно у стола и у картинки профиля на его карточке: ровная плитка в рамке, главный — с полоской строки меню.
/// Выключенный — тусклый, отсутствующий — пунктир. Второй вход монитора — почти пустой, в сплошной оранжевой рамке: он подключён (не
/// пунктир), но картинки на нём не видно.
struct MonitorTileFace: View {
    let monitor: CanvasMonitor
    let size: CGSize
    /// Отсутствующий требует действия (подключён, но не узнан): пунктир оранжевый, как у ожидаемого.
    var attention = false
    /// Скругление, если не обычное (на крошечной плитке картинки профиля обычное съело бы углы окон).
    var cornerRadius: CGFloat?

    /// Скругление плитки на столе: у ноутбука — мягче, как у его экрана.
    static func radius(_ monitor: CanvasMonitor) -> CGFloat {
        monitor.isBuiltIn ? 9 : 7
    }

    var body: some View {
        let radius = cornerRadius ?? Self.radius(monitor)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack(alignment: .top) {
            switch monitor.presence {
            case .active where monitor.duplicateOf != nil:
                // Без полоски строки меню: главным второй вход не бывает, а полоска читалась бы как «тут рабочий стол».
                shape.fill(Color.primary.opacity(0.03))
                shape.strokeBorder(Palette.orange, lineWidth: 1.5)
            case .active:
                shape.fill(DeskTones.screen)
                if monitor.bounds.origin == .zero {
                    // Главный экран (со строкой меню): как в «Системных настройках → Дисплеи».
                    Rectangle()
                        .fill(DeskTones.menuBar)
                        .frame(height: max(cornerRadius == nil ? 2.5 : 1.5, size.height * 0.035))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous))
                }
                shape.strokeBorder(DeskTones.bezel, lineWidth: 1)
            case .inactive:
                shape.fill(Color.primary.opacity(0.04))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
            case .ghost(let waiting):
                let orange = waiting != nil || attention
                shape.fill(orange ? AnyShapeStyle(Palette.orange.opacity(0.07)) : AnyShapeStyle(Color.primary.opacity(0.02)))
                    .overlay(
                        shape.strokeBorder(
                            orange ? AnyShapeStyle(Palette.orange) : AnyShapeStyle(Palette.neutral),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 5])
                        )
                    )
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Окно на плитке — одно у стола и у картинки профиля на его карточке: плашка со строкой заголовка, тонким краем и значком приложения в
/// видимой части окна (`IconPlacement`: значок не больше окна и не вылезает за край; крошечное или закрытое окно — без значка). Не на
/// своём месте — оранжевая рамка.
struct MiniWindow: View {
    let bundleID: String?
    var misplaced = false
    let rect: CGRect
    /// Где стоит значок (в точках холста) и какого он размера; `nil` — окно почти целиком закрыто, значка нет.
    let icon: IconPlacement.Spot?
    let icons: any AppIconProviding
    /// Рамки окна и значка для тестов (картинки профилей: значок лежит внутри своего окна); `nil` — не записывать.
    var frameID: String?
    var iconFrameID: String?

    var body: some View {
        let radius = min(max(min(rect.width, rect.height) * 0.06, 2), 5)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let titleHeight = min(max(rect.height * 0.09, 2), 6)
        ZStack(alignment: .topLeading) {
            // Короткая тень у самой плашки (не у значка): окно чуть приподнято над экраном, но не размыто по нему полосой.
            shape.fill(DeskTones.window)
                .shadow(color: DeskTones.windowShadow, radius: 1, y: 0.5)
            Rectangle()
                .fill(DeskTones.windowTitle)
                .frame(height: titleHeight)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous))
            if misplaced {
                shape.fill(Palette.orange.opacity(0.10))
                shape.strokeBorder(Palette.orange, lineWidth: 1.5)
            } else {
                shape.strokeBorder(DeskTones.windowEdge, lineWidth: 1)
            }
            if let icon {
                AppIconView(bundleID: bundleID, size: icon.size, icons: icons)
                    .modifier(OptionalFrame(id: iconFrameID))
                    .position(x: icon.center.x - rect.minX, y: icon.center.y - rect.minY)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        // Рамка — до `.position` (позиционирующая обёртка занимает всё предложенное место).
        .modifier(OptionalFrame(id: frameID))
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

/// Поверх окон: имя экрана, номер показанного стола (когда это не открытый), примечание («ждём · 7 с», «второй вход») и затемнение. У
/// отсутствующего — ещё его запомненные окна; он лежит под настоящими плитками (`MonitorsCanvas.scene`).
private struct ScreenOverlay: View {
    let monitor: CanvasMonitor
    let rect: CGRect
    let now: Date
    let dimming: Int
    let desktops: ScreenDesktops?
    let shownDesktop: String?
    let viewingOther: Bool
    /// Запомненные места окон этого экрана — у отсутствующего экрана: видно, что его окна не потеряны.
    var remembered: [WindowGhost] = []
    var icons: any AppIconProviding = NoAppIcons.shared
    var compact = false
    /// Пропавший монитор на деле подключён, но не узнан.
    var unrecognized = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !compact, monitor.isGhost, !remembered.isEmpty, rect.height >= 54, rect.width >= 100 {
                RememberedWindows(ghosts: remembered, icons: icons)
                    .frame(width: rect.width, height: rect.height)
            }
            if dimming > 0, monitor.presence == .active {
                // Тёмный слой, как в настоящем затемнении: экран на столе показывает, какой он при выбранной яркости.
                RoundedRectangle(cornerRadius: monitor.isBuiltIn ? 9 : 7, style: .continuous)
                    .fill(Color.black.opacity(Double(dimming) / 100))
            }
            // Не узнанный в малом виде — пунктир без подписи: безымянный монитор мог стоять поверх него, и подписи легли бы одна на другую.
            if !(compact && unrecognized) {
                // Первый вариант, который влез по ширине плитки (`ViewThatFits` строит все, показывает первый влезший, иначе последний).
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(labelVariants.enumerated()), id: \.offset) { _, variant in
                        if variant.title == nil, variant.note == nil {
                            // Не влезло даже коротко — без подписи: обрезанное «вт…» ничего не говорит (кто это, говорят состояние и озвучка).
                            Color.clear.frame(width: 0, height: 0)
                        } else {
                            label(title: variant.title, note: variant.note)
                        }
                    }
                }
                .padding(compact ? 4 : 6)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private typealias Note = (text: String, tone: AnyShapeStyle)

    /// Имя на плитке: на странице — из паспорта, в малом виде — место. У второго входа в малом виде — место оригинала («средняя»): номер
    /// «средняя 2» владельцу ничего не говорит.
    private var title: String {
        compact ? (monitor.duplicateOf ?? monitor.slot).rawValue : monitor.name
    }

    /// Подписи от полной к короткой. На узкой плитке примечание уходит целиком, а имя экрана остаётся: какой стол показан, видно и по
    /// точкам, а что монитора нет — по пунктиру (прежде у пунктира уходило имя: «с… 7 с» в панели из строки меню). У второго входа
    /// наоборот — остаётся примечание («второй вход», затем «второй»): имя у него то же, что у оригинала, и без примечания плитка
    /// выглядела бы самой средней; не влезло и «второй» — подписи нет (`nil, nil`), плитку объясняет сплошная оранжевая рамка.
    private var labelVariants: [(title: String?, note: Note?)] {
        if monitor.presence == .active, monitor.duplicateOf != nil {
            let short = Self.duplicateNote(compact: true)
            return [(title, note), (nil, note), (nil, short), (nil, nil)]
        }
        return [(title, note), (title, nil)]
    }

    /// Подпись на капсуле-подложке — у каждой плитки, в том числе у пунктирной и выключенной (прежде у них подложки не было, и подпись
    /// отсутствующего сливалась с тем, что рядом).
    private func label(title: String?, note: Note?) -> some View {
        HStack(spacing: 4) {
            if let title {
                if monitor.isBuiltIn, !compact {
                    Image(systemName: PanoIcon.builtInDisplay)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 10 : 10.5, weight: .semibold))
                    .lineLimit(1)
            }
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
        .background(Capsule().fill(DeskTones.label))
    }

    /// Примечание второго входа: «второй вход», в малом виде — «второй».
    private static func duplicateNote(compact: Bool) -> Note {
        (compact ? "второй" : "второй вход", AnyShapeStyle(Palette.orange))
    }

    /// Подпись рядом с именем: состояние экрана, а у подключённого — какой стол показан (когда столов больше одного).
    private var note: Note? {
        switch monitor.presence {
        case .active where monitor.duplicateOf != nil:
            return Self.duplicateNote(compact: compact)
        case .active:
            // Стол называется, только когда плитка показывает НЕоткрытый (номер цветом акцента, как выбранное; оранжевый на столе —
            // только «не на своём месте»). Открытый и так отмечен в полоске столов под плиткой — «· стол 1» на каждой плитке был повтором.
            guard !compact, viewingOther, let desktops, desktops.desktops.count > 1,
                  let shown = desktops.desktops.first(where: { $0.id == shownDesktop }) else { return nil }
            return ("· \(DesktopNames.short(shown))", AnyShapeStyle(Color.accentColor))
        case .inactive:
            return (compact ? "выкл." : "выключен", AnyShapeStyle(Palette.neutral))
        case .ghost(let waiting):
            if unrecognized { return ("не узнан", AnyShapeStyle(Palette.orange)) }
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
        case .active where monitor.duplicateOf != nil: state = "второй вход через DisplayLink, его не видно"
        case .active: state = "подключён"
        case .inactive: state = "выключен"
        case .ghost: state = unrecognized ? "не узнан" : "не подключён"
        }
        // У второго входа место — оригинала («средняя»): «средняя 2» владельцу ничего не говорит.
        var text = "\(monitor.name), \((monitor.duplicateOf ?? monitor.slot).rawValue), \(size), \(state)"
        if let desktops, desktops.desktops.count > 1, let shown = desktops.desktops.first(where: { $0.id == shownDesktop }) {
            text += viewingOther ? ", показан \(DesktopNames.long(shown)) (не открыт)" : ", открыт \(DesktopNames.long(shown))"
        }
        return text
    }
}

/// Столы экрана у нижнего края плитки — номерами, как в Mission Control и на карточке экрана: показанный залит цветом акцента,
/// открытый (когда показан другой) обведён, стол во весь экран — значком своего приложения. Нажатие показывает на плитке окна того
/// стола. Узкая плитка и панель из строки меню — точками (в панели они не нажимаются).
private struct DesktopDots: View {
    let slot: SlotID
    let desktops: [DesktopOnScreen]
    let shown: String?
    let rect: CGRect
    let compact: Bool
    var icons: any AppIconProviding = NoAppIcons.shared
    let onSelect: (SlotID, String) -> Void

    private static let segment: CGFloat = 20

    var body: some View {
        let numbersFit = !compact && rect.height >= 60 && CGFloat(desktops.count) * (Self.segment + 1) + 14 <= rect.width - 16
        let dot: CGFloat = compact ? 4 : 6
        let hit: CGFloat = compact ? 7 : 14
        let dotsFit = rect.height >= (compact ? 26 : 44) && CGFloat(desktops.count) * hit + 12 <= rect.width
        if numbersFit || dotsFit {
            HStack(spacing: numbersFit ? 1 : (compact ? 2 : 1)) {
                ForEach(desktops) { desktop in
                    Button {
                        onSelect(slot, desktop.id)
                    } label: {
                        Group {
                            if numbersFit {
                                number(desktop)
                            } else {
                                mark(desktop, size: dot).frame(width: hit, height: hit)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(DesktopNames.long(desktop).capitalizedFirst)
                    .accessibilityLabel(DesktopNames.long(desktop).capitalizedFirst + (desktop.isCurrent ? ", открыт" : ""))
                    .accessibilityAddTraits(desktop.id == shown ? .isSelected : [])
                    .registerFrame("desk.\(slot.rawValue).\(desktop.id)")
                }
            }
            .padding(.horizontal, numbersFit ? 3 : (compact ? 3 : 4))
            .padding(.vertical, numbersFit ? 2 : 0)
            .background(Capsule().fill(DeskTones.label))
            .position(x: rect.midX, y: rect.maxY - (numbersFit ? 15 : (compact ? 6 : 11)))
        }
    }

    /// Номер стола в кружке: показанный — залит акцентом, открытый (если показан другой) — обведён, остальные — тише.
    @ViewBuilder
    private func number(_ desktop: DesktopOnScreen) -> some View {
        let isShown = desktop.id == shown
        let size = Self.segment
        ZStack {
            if isShown {
                Circle().fill(Color.accentColor)
            } else if desktop.isCurrent {
                Circle().strokeBorder(Color.primary.opacity(0.55), lineWidth: 1)
            }
            switch desktop.kind {
            case .regular(let number):
                Text(number.map(String.init) ?? "•")
                    .font(Typo.number(10.5, weight: .semibold))
                    .foregroundStyle(isShown ? AnyShapeStyle(Color.white) : (desktop.isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)))
            case .fullScreen:
                if let app = desktop.apps.first {
                    AppIconView(bundleID: app.bundleID, size: 13, icons: icons)
                        .opacity(isShown || desktop.isCurrent ? 1 : 0.75)
                } else {
                    Image(systemName: PanoIcon.fullScreen)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isShown ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                }
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func mark(_ desktop: DesktopOnScreen, size: CGFloat) -> some View {
        let isShown = desktop.id == shown
        // Показан неоткрытый стол — его точка цветом акцента, как выбранное; открытый остаётся залитым серым.
        let style: AnyShapeStyle = if isShown {
            desktop.isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor)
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

/// Отсутствующий экран: что для него запомнено — значки приложений и «4 окна ждут» (теми же словами, что его карточка). Окна вернутся
/// вместе с экраном.
private struct RememberedWindows: View {
    let ghosts: [WindowGhost]
    let icons: any AppIconProviding

    var body: some View {
        var seen = Set<String>()
        let apps = ghosts.compactMap(\.bundleID).filter { seen.insert($0).inserted }
        VStack(spacing: 5) {
            if !apps.isEmpty {
                HStack(spacing: 4) {
                    ForEach(apps.prefix(4), id: \.self) { bundleID in
                        AppIconView(bundleID: bundleID, size: 16, icons: icons)
                    }
                    if apps.count > 4 {
                        Text("+\(apps.count - 4)")
                            .font(Typo.number(10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(0.8)
            }
            Text(RussianText.windowsWaiting(ghosts.count))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }
}

// MARK: - Сохранённое место окна («куда встанет»)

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
