import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Рабочие столы монитора картинками, по порядку Mission Control: обои и окна стола со значками программ, под картинкой — «Стол 2» или имя
// программы, если стол — «во весь экран». Нажатие — монитор на макете показывает этот стол (ещё раз — снова открытый). Открытый стол в
// светлом кольце, показанный по нажатию — в кольце цветом акцента, тем же, что подпись «стол 2» у монитора на макете.
//
// Рисует окна тот же механизм, что и макет (`StageWindows` + `MiniWindow`). Столов у каждого монитора свои, поэтому полоса — в его модуле.
// ═══════════════════════════════════════════════════════════════════════════════

struct DesktopStrip: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?

    /// Больше картинок — уже не картинки, а рябь: остальные — словами «и ещё 3 стола».
    static let limit = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let desktops, !desktops.desktops.isEmpty {
                DesktopStripLayout {
                    ForEach(desktops.desktops.prefix(Self.limit)) { desktop in
                        thumb(desktop, isOnly: desktops.desktops.count == 1, shared: desktops.sharedAcrossScreens)
                    }
                }
                if desktops.desktops.count > Self.limit {
                    let rest = desktops.desktops.count - Self.limit
                    words("и ещё \(rest) \(RussianText.plural(rest, one: "стол", few: "стола", many: "столов"))")
                }
                if !desktops.everywhere.isEmpty {
                    extra("На всех столах", apps: desktops.everywhere, frame: "everywhere")
                }
                if !desktops.unknown.isEmpty {
                    extra(
                        desktops.desktops.contains { $0.number != nil } ? "Стол неизвестен" : "Где-то ещё", apps: desktops.unknown,
                        frame: "unknown")
                }
            } else if let desktops, !desktops.unknown.isEmpty || !desktops.everywhere.isEmpty {
                extra("Где-то ещё", apps: desktops.unknown + desktops.everywhere, frame: "unknown")
            } else {
                // Нет сведений о столах этого экрана (набор экранов ещё собирается или не опознан) — это не «окон нет». Место — как у
                // картинок: они появятся через секунду, и модуль не вздрогнет.
                words(desktops == nil ? "Столы пока неизвестны" : "Окон не видно")
                    .frame(minHeight: DesktopStripLayout.typicalHeight, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Картинка стола

    @ViewBuilder
    private func thumb(_ desktop: DesktopOnScreen, isOnly: Bool, shared: Bool) -> some View {
        let slot = monitor.slot
        let viewed = model.viewedDesktops[slot]
        let ring: DesktopThumb.Ring = viewed == desktop.id ? .viewed : (desktop.isCurrent && !isOnly ? .open(dimmed: viewed != nil) : .none)
        let face = DesktopThumb(model: model, monitor: monitor, desktop: desktop, ring: ring, title: title(desktop))
        if desktop.number != nil || desktop.kind == .fullScreen {
            Button {
                model.viewDesktop(desktop.id, on: slot)
            } label: {
                face
            }
            .buttonStyle(ThumbStyle())
            .help(help(desktop, viewed: viewed == desktop.id, shared: shared))
            .accessibilityLabel(accessibility(desktop, viewed: viewed == desktop.id))
            .accessibilityAddTraits(viewed == desktop.id ? .isSelected : [])
            .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        } else {
            // Стол без номера (столов не знаем): просто то, что сейчас на экране. Не кнопка — другого стола показать нельзя.
            face
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(desktop.isEmpty ? "Сейчас на экране окон не видно" : "Сейчас на экране: \(RussianText.windows(desktop.windowCount))")
                .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        }
    }

    /// Под картинкой: «Стол 2»; у стола «во весь экран» — имя программы, как в Mission Control.
    private func title(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "Стол \($0)" } ?? "Сейчас"
        case .fullScreen: MissingWindowsPresenter.appName(desktop.apps.first.flatMap { model.icons.name(forBundleID: $0.bundleID) })
        }
    }

    private func help(_ desktop: DesktopOnScreen, viewed: Bool, shared: Bool) -> String {
        var text = DesktopNames.long(desktop).capitalizedFirst
        if shared { text += ", общий для всех мониторов" }
        text += desktop.isEmpty ? " · пусто" : " · \(RussianText.windows(desktop.windowCount))"
        if viewed { return text + ". Показать открытый стол" }
        return text + (desktop.isCurrent ? ". Открыт сейчас" : ". Показать его на макете")
    }

    private func accessibility(_ desktop: DesktopOnScreen, viewed: Bool) -> String {
        var text = DesktopNames.long(desktop).capitalizedFirst
        if desktop.isCurrent { text += ", открыт" } else if viewed { text += ", показан на макете" }
        text += desktop.isEmpty ? ", пусто" : ", \(RussianText.windows(desktop.windowCount))"
        return text
    }

    // MARK: Окна без своего стола

    /// «На всех столах» и окна, чей стол неизвестен: на картинку их не поставить, поэтому строкой со значками.
    private func extra(_ title: String, apps: [AppOnScreen], frame: String) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize()
            AppIconRow(apps: apps, icons: model.icons, size: 16, limit: 6)
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(RussianText.windows(apps.reduce(0) { $0 + $1.windows }))")
        .registerFrame("desk.extra.\(monitor.slot.rawValue).\(frame)")
    }
}

// MARK: - Картинка

/// Обои и окна стола без рамки монитора, под ними — подпись.
private struct DesktopThumb: View {
    enum Ring: Equatable {
        case none
        /// Открыт на мониторе; `dimmed` — макет показывает другой.
        case open(dimmed: Bool)
        /// Не открыт, но его показывает макет: выбор владельца.
        case viewed
    }

    let model: AppModel
    let monitor: CanvasMonitor
    let desktop: DesktopOnScreen
    let ring: Ring
    let title: String

    @Environment(\.colorScheme) private var scheme
    private static let radius: CGFloat = 5

    var body: some View {
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(max(monitor.bounds.width, 1) / max(monitor.bounds.height, 1), contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        picture(proxy.size)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
                .overlay { outline }
            Text(title)
                .font(.system(size: 11, weight: isOpen ? .semibold : .regular))
                .foregroundStyle(titleStyle)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .contentShape(Rectangle())
    }

    private func picture(_ size: CGSize) -> some View {
        let device = StageLayout.Device(
            monitor: monitor, geometry: DeviceGeometry(bare: CGRect(origin: .zero, size: size), radius: Self.radius))
        // Без оранжевых колец: что не на месте, говорит макет, а до неоткрытых столов «Вернуть» не дотягивается.
        let windows = StageWindows.make(canvas: model.canvas, devices: [device], desktop: { _ in desktop.id }, icons: .thumb).map { window in
            var calm = window
            calm.isMisplaced = false
            return calm
        }
        return ZStack(alignment: .topLeading) {
            if desktop.kind == .fullScreen {
                Rectangle().fill(Color.black)
            } else {
                WallpaperView(wallpaper: model.wallpapers.wallpaper(for: monitor, dark: scheme == .dark), size: size)
            }
            ForEach(windows) { window in
                MiniWindow(window: window, icons: model.icons)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var isOpen: Bool {
        if case .open = ring { return true }
        return false
    }

    private var titleStyle: AnyShapeStyle {
        switch ring {
        case .viewed: AnyShapeStyle(Color.accentColor)
        case .open: AnyShapeStyle(.primary)
        case .none: AnyShapeStyle(.secondary)
        }
    }

    @ViewBuilder
    private var outline: some View {
        let outset: CGFloat = 3.5
        let shape = RoundedRectangle(cornerRadius: Self.radius + outset, style: .continuous)
        Group {
            switch ring {
            case .none: RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1)
            case .open(let dimmed): shape.strokeBorder(Color.primary.opacity(dimmed ? 0.28 : 0.72), lineWidth: 2).padding(-outset)
            case .viewed: shape.strokeBorder(Color.accentColor, lineWidth: 2).padding(-outset)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Картинка под мышью чуть ярче, при нажатии уходит вглубь.
private struct ThumbStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThumbBody(configuration: configuration)
    }
}

private struct ThumbBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .brightness(hovering && !configuration.isPressed ? 0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .motion(Motion.press, value: configuration.isPressed)
            .motion(Motion.hover, value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Ряд картинок

/// Картинки столов в ряд с переносом, все одной ширины. Место делится на четыре: у соседних модулей картинки одинаковые, сколько бы столов
/// у монитора ни было. Столов больше — они мельче, но не мельче `widths.lowerBound`, дальше — вторая строка.
struct DesktopStripLayout: Layout {
    static let widths: ClosedRange<CGFloat> = 38...68
    static let usualCount = 4
    /// Кольца соседних картинок не касаются друг друга.
    static let spacing: CGFloat = 10
    static let lineSpacing: CGFloat = 9
    /// Высота ряда у монитора 16:10 — место под столы, пока они неизвестны.
    static let typicalHeight: CGFloat = 54

    /// Сколько картинок в ряду и какой они ширины.
    static func cells(for width: CGFloat, count: Int) -> (columns: Int, width: CGFloat) {
        guard count > 0, width.isFinite, width > 0 else { return (max(count, 1), widths.upperBound) }
        let columns = max(1, min(max(count, usualCount), Int((width + spacing) / (widths.lowerBound + spacing))))
        return (columns, min(widths.upperBound, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (cell: CGFloat, rows: [Range<Int>], heights: [CGFloat]) {
        let (columns, cell) = Self.cells(for: width, count: subviews.count)
        let rows = stride(from: 0, to: subviews.count, by: columns).map { $0..<min($0 + columns, subviews.count) }
        let heights = rows.map { row in
            subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
        return (cell, rows, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(subviews.count) * (Self.widths.upperBound + Self.spacing)
        let heights = rows(subviews, width: width).heights
        return CGSize(width: width, height: heights.reduce(0, +) + Self.lineSpacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (cell, rows, heights) = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in zip(rows, heights) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + Self.spacing), y: y),
                    proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + Self.lineSpacing
        }
    }
}

// MARK: - Значки программ в строку

/// Значки приложений в строку (не внахлёст: внахлёст они читались как один размытый значок), «+N», если не поместились. Значков
/// столько, сколько влезает в отведённую ширину (не больше `limit`). Соседям по строке ряд ставится с `layoutPriority(1)` — ему достаётся
/// вся ширина до них.
struct AppIconRow: View {
    let apps: [AppOnScreen]
    let icons: any AppIconProviding
    var size: CGFloat = 18
    var limit = 5

    var body: some View {
        if !apps.isEmpty {
            // Первый вариант, который влез: от `limit` значков вниз до одного.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: min(limit, apps.count), through: 1, by: -1)), id: \.self) { shown in
                    strip(shown)
                }
            }
        }
    }

    private func strip(_ shown: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(apps.prefix(shown)) { app in
                AppIconView(bundleID: app.bundleID, size: size, icons: icons)
            }
            if apps.count > shown {
                Text("+\(apps.count - shown)")
                    .font(Typo.number(11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)
            }
        }
        // Вариант не сжимается: иначе «+2» сжималось в ноль (замер на живом столе) — лишнее уходит в «+N» целыми значками.
        .fixedSize()
    }
}
