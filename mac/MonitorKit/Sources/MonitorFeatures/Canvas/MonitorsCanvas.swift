import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макет стола: те же мониторы на тех же местах (общие координаты системы: главный экран в нулевой точке, экраны выше — с отрицательным
// Y), с обоями владельца, а на них — настоящие окна открытых столов в своих местах и размерах, сзади наперёд. Имя стоит снаружи корпуса.
// Окно не на своём месте — в оранжевом кольце. Мышь над «Вернуть» — окна макета сами уезжают туда, куда встанут настоящие; убрали
// мышь — вернулись. Настоящее окно переставили — на макете оно едет, а не перескакивает (`StageWindow.place`).
//
// Слои снизу вверх: мониторы, которых нет (погасшие корпуса) → корпуса и обои подключённых → петли → окна ВСЕХ мониторов одним слоем (окно
// едет с монитора на монитор, а не пропадает на одном и появляется на другом) → затемнение и вырез → места окон, которые можно
// перетащить → подписи. Отсутствующего мост ставит рядом с настоящими (`AbsentMonitorLayout`), а если место всё же легло под настоящий
// (листы, заготовки), настоящий закрывает его, а не наоборот.
//
// ⚠️ Ничего на AppKit (ImageRenderer рисует такое «запрещающим знаком»): только фигуры, текст, картинки и жесты.
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамка макета: по ширине — высота без искажений, в пределах; дали меньше высоты — мониторы ужимаются, а не обрезаются.
private struct StageFrame: Layout {
    let monitors: [CanvasMonitor]
    let captions: [SlotID: [CGFloat]]
    let limits: ClosedRange<CGFloat>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 560
        let ideal = min(StageLayout.height(for: width, monitors: monitors, captions: captions), limits.upperBound)
        let lowest = min(limits.lowerBound, ideal)
        return CGSize(width: width, height: proposal.height.map { min(max($0, lowest), ideal) } ?? ideal)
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
    var icons: any AppIconProviding = NoAppIcons.shared
    var wallpapers: any WallpaperProviding = NoWallpapers.shared
    /// Затемнение по местам экранов (проценты): экран на макете такой же тёмный, как настоящий при выбранной яркости.
    var dimming: [String: Int] = [:]
    var limits: ClosedRange<CGFloat> = 150...520
    /// Малый макет для панели из строки меню: подписаны только мониторы, с которыми что-то не так; ничего не нажимается.
    var compact = false
    /// Место пропавшего монитора, который на деле подключён, но не узнан (`AppModel.unrecognizedSlot`): у него «не узнан», а не
    /// «не подключён».
    var unrecognized: SlotID?
    /// Какой не открытый стол показывает монитор (владелец выбрал его в карточке монитора); нет записи — открытый.
    var viewedDesktops: [SlotID: String] = [:]
    /// Окна макета стоят там, куда их вернут (мышь над «Вернуть» или возврат идёт).
    var returning = false
    /// Окна не на месте — в оранжевых кольцах. В панели — только когда о них сказано крупно: подписи под макетом там нет, и кольца были бы
    /// загадкой.
    var marksMisplaced = true
    /// Куда встанут окна, можно поправить: места перетаскиваются.
    var showsPlaces = false
    /// Владелец перетащил место окна на макете.
    var onDropGhost: (String, GhostPlacement) -> Void = { _, _ in }

    @Environment(\.colorScheme) private var scheme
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
            let monitors = canvas.stageMonitors
            let captions = captions(monitors)
            let widths = captions.mapValues { $0.map(\.width) }
            StageFrame(monitors: monitors, captions: widths, limits: limits) {
                GeometryReader { proxy in
                    scene(StageLayout(monitors: monitors, size: proxy.size, captions: widths), captions: captions)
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

    // MARK: Что показано

    /// Какой стол показывает монитор.
    private func shownDesktop(_ slot: SlotID) -> String? {
        viewedDesktops[slot] ?? canvas.desktops(for: slot)?.current?.id
    }

    /// Не открытый стол, который выбрал владелец.
    private func viewed(_ slot: SlotID) -> DesktopOnScreen? {
        guard let id = viewedDesktops[slot], let desktops = canvas.desktops(for: slot)?.desktops, desktops.count > 1 else { return nil }
        return desktops.first { $0.id == id && !$0.isCurrent }
    }

    /// Строка меню — у каждого монитора; одни столы на все экраны — только у главного; на столе «во весь экран» её нет.
    private func desk(_ device: StageLayout.Device) -> DeviceBack.Desk {
        let screen = canvas.desktops(for: device.id)
        if screen?.desktop(shownDesktop(device.id))?.kind == .fullScreen { return .black }
        return .wallpaper(menuBar: device.monitor.bounds.origin == .zero || screen?.sharedAcrossScreens != true)
    }

    private func isUnrecognized(_ monitor: CanvasMonitor) -> Bool {
        monitor.isGhost && monitor.slot == unrecognized
    }

    private func captions(_ monitors: [CanvasMonitor]) -> [SlotID: [StageCaption]] {
        // Два монитора с одним местом мост не отдаёт, но рисунок не должен ронять программу, если отдаст: за ней — возврат окон после сна.
        Dictionary(monitors.map { monitor in
            (monitor.slot, StageCaption.variants(
                for: monitor, now: now, compact: compact, unrecognized: isUnrecognized(monitor), viewed: viewed(monitor.slot)))
        }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Сцена

    private func scene(_ layout: StageLayout, captions: [SlotID: [StageCaption]]) -> some View {
        // Второй вход монитора подключён, но картинки на нём нет: он лежит с погасшими.
        let live = layout.devices.filter { $0.monitor.presence == .active && $0.monitor.duplicateOf == nil }
        let away = layout.devices.filter { $0.monitor.presence != .active || $0.monitor.duplicateOf != nil }
        let all = StageWindows.make(
            canvas: canvas, devices: layout.devices, desktop: shownDesktop, returning: returning, icons: compact ? .small : .stage)
        let windows = marksMisplaced ? all : StageWindows.calm(all)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(away) { device in
                    awayDevice(device)
                        .transition(.opacity)
                }
                ForEach(live) { device in
                    DeviceBack(
                        device: device, wallpaper: wallpapers.wallpaper(for: device.monitor, dark: scheme == .dark), desk: desk(device),
                        frameID: "monitor.\(device.id.rawValue)")
                        .transition(.opacity)
                }
                ForEach(Array(layout.hinges.enumerated()), id: \.offset) { _, rect in
                    HingeView(rect: rect)
                }
                ForEach(windows) { window in
                    MiniWindow(window: window, icons: icons)
                        .transition(.opacity)
                }
                ForEach(live) { device in
                    DeviceFront(device: device, dimming: dimming[device.id.rawValue] ?? 0)
                        .transition(.opacity)
                }
            }
            // Макет только показывает: мышь берут одни места окон, которые можно перетащить.
            .allowsHitTesting(false)
            if showsPlaces, !compact {
                ghosts(layout, shown: Set(windows.map(\.id)))
                    .transition(.opacity)
            }
            ForEach(layout.devices) { device in
                caption(device, captions: captions[device.id] ?? [])
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .motion(Motion.swap, value: Contents(windows: Set(windows.map(\.id)), desktops: layout.devices.map { shownDesktop($0.id) }))
        .motion(Motion.glide, value: layout.devices.map { MonitorPlace(slot: $0.id, bounds: $0.monitor.bounds, presence: $0.monitor.presence) })
        .coordinateSpace(name: Self.space)
        .flightStart(ProfilePicture.snapshot(layout, windows: all), isOn: !compact)
    }

    /// Что показано: окна и столы сменились — картинки сменяют друг друга плавно.
    private struct Contents: Equatable {
        var windows: Set<String>
        var desktops: [String?]
    }

    /// Мониторы подключили, выключили или переставили — макет перестраивается плавно, вместе с окнами.
    private struct MonitorPlace: Equatable {
        var slot: SlotID
        var bounds: CGRect
        var presence: CanvasMonitor.Presence
    }

    private func awayDevice(_ device: StageLayout.Device) -> some View {
        let monitor = device.monitor
        let waiting: Bool = if case .ghost(let since) = monitor.presence { since != nil } else { false }
        let remembered = monitor.isGhost ? canvas.ghosts.filter { $0.slot == monitor.slot } : []
        return AwayDevice(
            device: device, outline: waiting || isUnrecognized(monitor) || monitor.duplicateOf != nil, frameID: "monitor.\(monitor.slot.rawValue)"
        ) {
            if !compact, !remembered.isEmpty, device.geometry.screen.height >= 54, device.geometry.screen.width >= 96 {
                RememberedWindows(ghosts: remembered, icons: icons)
            }
        }
    }

    /// Подпись снаружи корпуса и озвучка монитора целиком.
    private func caption(_ device: StageLayout.Device, captions: [StageCaption]) -> some View {
        let monitor = device.monitor
        let text = monitor.accessibilityText(
            desktops: canvas.desktops(for: monitor.slot), viewed: viewed(monitor.slot), unrecognized: isUnrecognized(monitor))
        let highlighted = active?.drag.landing?.slot == monitor.slot
        return ZStack(alignment: .topLeading) {
            if highlighted {
                device.geometry.bodyShape
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .frame(width: device.geometry.body.width, height: device.geometry.body.height)
                    .position(x: device.geometry.body.midX, y: device.geometry.body.midY)
            }
            if let spot = device.caption, captions.indices.contains(spot.variant) {
                StageCaption.Label(caption: captions[spot.variant], inside: spot.side == .inside)
                    .frame(width: spot.rect.width, height: spot.rect.height)
                    .registerFrame("monitor.caption.\(monitor.slot.rawValue)")
                    .position(x: spot.rect.midX, y: spot.rect.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    // MARK: Места окон

    /// Куда встанут окна показанных столов: место можно перетащить, новое запомнится. Само окно макета уже стоит там, поэтому место без
    /// заливки; окна на макете нет (его программа закрыта) — место пунктиром со значком.
    private func ghosts(_ layout: StageLayout, shown: Set<String>) -> some View {
        let screens = layout.devices.map { WindowDrag.Screen(slot: $0.id, bounds: $0.monitor.bounds) }
        let moving = canvas.ghosts.filter { ghost in
            guard ghost.state == .willMove || active?.id == ghost.id else { return false }
            guard let desktop = ghost.desktopID else { return true }
            return desktop == shownDesktop(ghost.slot)
        }
        let arrived = Set(canvas.desks.windows.filter { shown.contains($0.id) }.compactMap(\.misplacedGhostID))
        return ForEach(moving) { ghost in
            if let global = canvas.globalFrame(of: ghost) {
                ghostView(ghost, global: global, layout: layout, screens: screens, arrived: arrived.contains(ghost.id))
            }
        }
    }

    @ViewBuilder
    private func ghostView(
        _ ghost: WindowGhost, global: CGRect, layout: StageLayout, screens: [WindowDrag.Screen], arrived: Bool
    ) -> some View {
        let dragging = active?.id == ghost.id
        let landing = dragging ? active?.drag.landing : nil
        if let device = layout.device(landing?.slot ?? ghost.slot) {
            let rect = device.geometry.rect(landing?.frame ?? global, in: device.monitor.bounds)
            GhostTile(ghost: ghost, rect: rect, lifted: dragging, isEmpty: arrived && !dragging, icons: icons)
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            var drag = active?.drag ?? WindowDrag(start: global, screens: screens, scale: layout.transform.scale)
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
}

// MARK: - Запомненные окна отсутствующего монитора

/// Отсутствующий монитор: что для него запомнено — значки программ и «4 окна ждут» (теми же словами, что его карточка). Окна вернутся
/// вместе с монитором.
private struct RememberedWindows: View {
    let ghosts: [WindowGhost]
    let icons: any AppIconProviding

    var body: some View {
        var seen = Set<String>()
        let apps = ghosts.compactMap(\.bundleID).filter { seen.insert($0).inserted }
        VStack(spacing: 6) {
            if !apps.isEmpty {
                HStack(spacing: 5) {
                    ForEach(apps.prefix(4), id: \.self) { bundleID in
                        AppIconView(bundleID: bundleID, size: 20, icons: icons)
                    }
                    if apps.count > 4 {
                        Text("+\(apps.count - 4)")
                            .font(Typo.number(11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(0.85)
            }
            Text(RussianText.windowsWaiting(ghosts.count))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Сохранённое место окна («куда встанет»)

/// Куда встанет окно. Перетаскивается — новое место запоминается.
private struct GhostTile: View {
    let ghost: WindowGhost
    let rect: CGRect
    let lifted: Bool
    /// Окно макета уже стоит на этом месте: видно его, а не место.
    let isEmpty: Bool
    let icons: any AppIconProviding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let width = max(rect.width, 6)
        let height = max(rect.height, 6)
        let iconSize = min(min(width, height) * 0.42, 40)
        ZStack {
            if !isEmpty {
                shape.fill(WindowTones.body(nil).opacity(lifted ? 0.85 : 0.6))
                shape.fill(Palette.orange.opacity(lifted ? 0.24 : 0.14))
                shape.strokeBorder(Palette.orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                if iconSize >= 11 {
                    AppIconView(bundleID: ghost.bundleID, size: iconSize, icons: icons)
                        .opacity(0.9)
                }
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
