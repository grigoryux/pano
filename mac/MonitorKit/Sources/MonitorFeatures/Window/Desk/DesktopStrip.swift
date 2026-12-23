import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Рабочие столы монитора картинками, по порядку Mission Control: обои и окна стола со значками программ, под картинкой — «Стол 2» или имя
// программы, если стол — «во весь экран». Нажатие — монитор на макете показывает этот стол (ещё раз — снова открытый). Открытый стол в
// светлом кольце, показанный по нажатию — в кольце цветом акцента, тем же, что подпись «стол 2» у монитора на макете.
//
// Рисует окна тот же механизм, что и макет (`StageWindows` + `MiniWindow`). Окно, закрытое другими, на картинке не видно, как и на самом
// столе: сколько ещё программ там есть — «+3» в углу, их имена — в подсказке и озвучке. Показаны все столы, сколько бы их ни было: до любого
// можно дотянуться, и открытый всегда отмечен. Столы у каждого монитора свои, поэтому полоса — в его модуле.
// ═══════════════════════════════════════════════════════════════════════════════

struct DesktopStrip: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?

    private var strip: DesktopStripLayout {
        DesktopStripLayout(
            aspect: DesktopStripLayout.aspect(monitor.bounds.size),
            reference: DesktopStripLayout.reference(for: model.canvas.monitors.filter { $0.presence == .active }.map(\.bounds.size)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let desktops, !desktops.desktops.isEmpty {
                strip {
                    ForEach(desktops.desktops) { desktop in
                        thumb(desktop, isOnly: desktops.desktops.count == 1, shared: desktops.sharedAcrossScreens)
                    }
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
                strip { DesktopThumb.outline(aspect: strip.aspect, title: Text(" ")) }
                    .hidden()
                    .overlay(alignment: .leading) { words(desktops == nil ? "Столы пока неизвестны" : "Окон не видно") }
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
                .accessibilityLabel(
                    desktop.isEmpty ? "Сейчас на экране окон не видно" : "Сейчас на экране \(DesktopNames.contents(desktop, name: appName))")
                .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        }
    }

    private func appName(_ bundleID: String) -> String? { model.icons.name(forBundleID: bundleID) }

    /// Под картинкой: «Стол 2»; у стола «во весь экран» — имя программы, как в Mission Control.
    private func title(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "Стол \($0)" } ?? "Сейчас"
        case .fullScreen: MissingWindowsPresenter.appName(desktop.apps.first.flatMap { appName($0.bundleID) })
        }
    }

    private func help(_ desktop: DesktopOnScreen, viewed: Bool, shared: Bool) -> String {
        let text = DesktopNames.summary(desktop, notes: shared ? ["общий для всех мониторов"] : [], name: appName)
        if viewed { return text + ". Показать открытый стол" }
        return text + (desktop.isCurrent ? ". Открыт сейчас" : ". Показать его на макете")
    }

    private func accessibility(_ desktop: DesktopOnScreen, viewed: Bool) -> String {
        let note = desktop.isCurrent ? "открыт" : viewed ? "показан на макете" : nil
        return DesktopNames.summary(desktop, notes: note.map { [$0] } ?? [], separator: ", ", name: appName)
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
        Self.outline(
            aspect: DesktopStripLayout.aspect(monitor.bounds.size),
            title: Text(title)
                .font(.system(size: 11, weight: isOpen ? .semibold : .regular))
                .foregroundStyle(titleStyle)
        ) { size in
            picture(size)
                .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
                .overlay { ringShape }
        }
        .contentShape(Rectangle())
    }

    /// Место под картинку в пропорциях экрана и подпись под ним.
    static func outline(aspect: CGFloat, title: Text, @ViewBuilder picture: @escaping (CGSize) -> some View = { _ in EmptyView() }) -> some View {
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(aspect, contentMode: .fit)
                .overlay { GeometryReader { proxy in picture(proxy.size) } }
            title
                .font(.system(size: 11))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }

    private func picture(_ size: CGSize) -> some View {
        let device = StageLayout.Device(
            monitor: monitor, geometry: DeviceGeometry(bare: CGRect(origin: .zero, size: size), radius: Self.radius))
        // Без оранжевых колец: что не на месте, говорит макет, а до неоткрытых столов «Вернуть» не дотягивается.
        let (windows, covered) = StageWindows.thumbnail(canvas: model.canvas, device: device, desktopID: desktop.id, apps: desktop.apps) {
            CoveredCount.rect($0, in: size)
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
            if covered > 0 {
                let place = CoveredCount.rect(covered, in: size)
                CoveredCount(count: covered)
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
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
    private var ringShape: some View {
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

/// «+3» в углу картинки: ещё три программы на этом столе закрыты другими окнами. Имена — в подсказке.
struct CoveredCount: View {
    let count: Int

    var body: some View {
        Text("+\(count)")
            .font(Typo.number(8.5, weight: .semibold))
            .foregroundStyle(.white)
            .fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Capsule().fill(Color.black.opacity(0.62)) }
    }

    /// Где стоит число на картинке такого размера: вплотную к нижнему правому углу, чтобы не доставать до значка по середине.
    static func rect(_ count: Int, in size: CGSize) -> CGRect {
        let badge = CGSize(width: count < 10 ? 16 : 21, height: 11)
        return CGRect(origin: CGPoint(x: size.width - badge.width - 1.5, y: size.height - badge.height - 1.5), size: badge)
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

/// Картинки столов в ряд с переносом, все одной высоты — и у соседних модулей тоже, как в Mission Control: экраны разных пропорций, а подписи
/// под их столами стоят на одной линии. Место делится на четыре: сколько бы столов у монитора ни было, картинки у соседей одинаковые.
/// Столов больше — они мельче, но не мельче `widths.lowerBound`, дальше — вторая строка.
struct DesktopStripLayout: Layout {
    /// Пропорции экрана этого монитора (ширина к высоте).
    let aspect: CGFloat
    /// Пропорции, от которых считается общая высота картинок (`reference(for:)`).
    let reference: CGFloat

    static let widths: ClosedRange<CGFloat> = 38...68
    static let usualCount = 4
    /// Кольца соседних картинок не касаются друг друга.
    static let spacing: CGFloat = 10
    static let lineSpacing: CGFloat = 9

    static func aspect(_ size: CGSize) -> CGFloat { max(size.width, 1) / max(size.height, 1) }

    /// Самый широкий из экранов: его картинка занимает место целиком, у остальных она той же высоты и уже. Не шире 16:9 — рядом со
    /// сверхшироким монитором картинки остальных стали бы крошечными, и не уже 4:3 — у одних повёрнутых мониторов они вытянулись бы вниз.
    static func reference(for screens: [CGSize]) -> CGFloat {
        min(max(screens.map(aspect).max() ?? 1.6, 4.0 / 3), 16.0 / 9)
    }

    /// Сколько картинок в ряду, ширина места под каждую и высота картинки. Место — не уже подписи «Стол 2»: повёрнутый монитор уже неё.
    static func cells(for width: CGFloat, count: Int, aspect: CGFloat, reference: CGFloat) -> (columns: Int, cell: CGFloat, height: CGFloat) {
        guard count > 0, width.isFinite, width > 0 else {
            return (max(count, 1), widths.upperBound / reference * aspect, widths.upperBound / reference)
        }
        let usual = max(1, min(max(count, usualCount), Int((width + spacing) / (widths.lowerBound + spacing))))
        let height = min(widths.upperBound, (width - spacing * CGFloat(usual - 1)) / CGFloat(usual)) / reference
        let cell = min(max(height * aspect, widths.lowerBound), width)
        // Запас — на округление: место, поделённое ровно на четыре, вмещает четыре.
        return (max(1, Int((width + spacing + 0.01) / (cell + spacing))), cell, height)
    }

    private struct Plan {
        var cell: CGFloat
        var rows: [Range<Int>]
        var heights: [CGFloat]
    }

    private func plan(_ subviews: Subviews, width: CGFloat) -> Plan {
        let (columns, cell, height) = Self.cells(for: width, count: subviews.count, aspect: aspect, reference: reference)
        let rows = stride(from: 0, to: subviews.count, by: columns).map { $0..<min($0 + columns, subviews.count) }
        let heights = rows.map { row in
            // Подпись — всё, что в месте кроме картинки во всю его ширину.
            let caption = subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height - cell / aspect }.max() ?? 0
            return height + caption
        }
        return Plan(cell: cell, rows: rows, heights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(subviews.count) * (Self.widths.upperBound + Self.spacing)
        let heights = plan(subviews, width: width).heights
        return CGSize(width: width, height: heights.reduce(0, +) + Self.lineSpacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = plan(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in zip(plan.rows, plan.heights) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (plan.cell + Self.spacing), y: y),
                    proposal: ProposedViewSize(width: plan.cell, height: height))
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
