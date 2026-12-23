import CoreGraphics
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Какое окно где нарисовано на макете: рамка внутри экрана своего монитора, место значка в видимой части окна, переднее ли оно. Одно и
// то же у макета на странице, у малого макета в панели из строки меню и у картинки профиля. Чистая функция: тест проверяет, что окна
// не выходят за экраны, а наведение на «Вернуть» переставляет те же самые окна (номера не меняются — окно едет, а не мигает).
// ═══════════════════════════════════════════════════════════════════════════════

/// Окно на макете, в точках макета.
struct StageWindow: Equatable, Identifiable {
    var id: String
    var bundleID: String?
    var slot: SlotID
    /// Уже обрезана экраном монитора: окно, торчащее за край, на макете не торчит.
    var rect: CGRect
    /// Где значок и какого размера; `nil` — окно слишком мало или закрыто окнами спереди.
    var icon: IconPlacement.Spot?
    /// Стоит не там, где записано: оранжевое кольцо.
    var isMisplaced = false
    /// Самое переднее на своём мониторе: светофор цветной, как у окна, с которым работают.
    var isFront = false
    /// Во весь экран: без строки заголовка и скруглений.
    var isFullScreen = false
}

enum StageWindows {
    /// Каким бывает значок: доля меньшей стороны окна, предел и самый мелкий, который ещё читается.
    struct IconSize: Equatable {
        var share: CGFloat
        var cap: CGFloat
        var minimum: CGFloat

        /// Макет на странице: у развёрнутого окна значок крупный — по нему монитор и читается.
        static let stage = IconSize(share: 0.40, cap: 76, minimum: 11)
        /// Малый макет в панели из строки меню.
        static let small = IconSize(share: 0.5, cap: 26, minimum: 8)
        /// Картинка профиля.
        static let picture = IconSize(share: 0.55, cap: 20, minimum: 8)
    }

    /// Мельче этого окно на макете не видно.
    static let minimumSide: CGFloat = 3

    /// Окна показанных столов, сзади наперёд.
    /// - Parameters:
    ///   - desktop: какой стол показывает монитор (`nil` — столы неизвестны: видны все его окна).
    ///   - returning: мышь над «Вернуть» — окна, которые сдвинутся, стоят уже там, куда встанут.
    static func make(
        canvas: MonitorsCanvasModel, layout: StageLayout, desktop: (SlotID) -> String?, returning: Bool = false, icons: IconSize = .stage
    ) -> [StageWindow] {
        var targets: [SlotID: [(order: Int, window: StageWindow)]] = [:]
        for device in layout.devices where device.monitor.presence == .active {
            let desktopID = desktop(device.id)
            let isFullScreen = canvas.desktops(for: device.id)?.desktop(desktopID)?.kind == .fullScreen
            for window in canvas.desks.windows(on: device.id, desktopID: desktopID) {
                var shown = window
                var target = device
                if returning, let ghostID = window.misplacedGhostID, let ghost = canvas.ghosts.first(where: { $0.id == ghostID }),
                   let frame = canvas.globalFrame(of: ghost), let place = layout.device(ghost.slot), place.monitor.presence == .active {
                    shown.frame = frame
                    shown.slot = ghost.slot
                    target = place
                }
                guard var item = self.window(shown, on: target) else { continue }
                // Стол «во весь экран»: у окна нет заголовка, даже если сверху его поджимает вырез камеры.
                if isFullScreen, target.id == device.id { item.isFullScreen = true }
                targets[target.id, default: []].append((window.order, item))
            }
        }
        return layout.devices.flatMap { device -> [StageWindow] in
            // Порядок наложения общий для всех экранов: переехавшее окно встаёт среди чужих на своё место.
            var windows = (targets[device.id] ?? []).enumerated()
                .sorted { ($0.element.order, $1.offset) > ($1.element.order, $0.offset) }
                .map(\.element.window)
            if !windows.isEmpty { windows[windows.count - 1].isFront = true }
            return withIcons(windows, size: icons, under: device.caption.flatMap { $0.side == .inside ? $0.rect : nil })
        }
    }

    private static func window(_ window: DeskWindow, on device: StageLayout.Device) -> StageWindow? {
        let bounds = device.monitor.bounds
        let rect = device.geometry.rect(window.frame, in: bounds).intersection(device.geometry.screen)
        guard !rect.isNull, rect.width >= minimumSide, rect.height >= minimumSide else { return nil }
        return StageWindow(
            id: window.id, bundleID: window.bundleID, slot: device.id, rect: rect, isMisplaced: window.isMisplaced,
            isFullScreen: covers(window.frame, bounds))
    }

    /// Окно закрывает экран целиком, вместе со строкой меню.
    static func covers(_ frame: CGRect, _ bounds: CGRect) -> Bool {
        frame.minX <= bounds.minX + 1 && frame.minY <= bounds.minY + 1 && frame.maxX >= bounds.maxX - 1 && frame.maxY >= bounds.maxY - 1
    }

    /// Значок каждого окна — в видимой части; под подписью, которая стоит внутри экрана, он не прячется.
    static func withIcons(_ windows: [StageWindow], size: IconSize, under caption: CGRect? = nil) -> [StageWindow] {
        let spots = IconPlacement.spots(
            for: windows.map(\.rect), maxSize: { min(min($0.width, $0.height) * size.share, size.cap) }, minSize: size.minimum,
            overlays: caption.map { [$0] } ?? [])
        return zip(windows, spots).map { window, spot in
            var copy = window
            copy.icon = spot
            return copy
        }
    }
}
