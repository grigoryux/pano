import CoreGraphics
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Какое окно где нарисовано на макете: рамка внутри экрана своего монитора, место значка в видимой части окна, переднее ли оно. Одно и
// то же у макета на странице, у малого макета в панели из строки меню, у картинки профиля и у картинок рабочих столов. Чистая функция: тест
// проверяет, что окна не выходят за экраны, а наведение на «Вернуть» переставляет те же самые окна (номера не меняются — окно едет, а не
// мигает).
// ═══════════════════════════════════════════════════════════════════════════════

/// Где окно стоит на самом деле: монитор и рамка в общих точках системы. Меняется, только когда едет само окно, — по этому макет и ведёт его
/// плавно. Растёт макет вместе с окном программы — место прежнее, и окна не отстают от мониторов.
struct StagePlace: Equatable {
    var slot: SlotID
    var frame: CGRect
}

/// Насколько скруглены углы.
struct CornerRadii: Equatable {
    var topLeading: CGFloat = 0
    var topTrailing: CGFloat = 0
    var bottomLeading: CGFloat = 0
    var bottomTrailing: CGFloat = 0

    /// Не меньше `radius` у каждого угла.
    func atLeast(_ radius: CGFloat) -> CornerRadii {
        CornerRadii(
            topLeading: max(topLeading, radius), topTrailing: max(topTrailing, radius), bottomLeading: max(bottomLeading, radius),
            bottomTrailing: max(bottomTrailing, radius))
    }
}

/// Окно на макете, в точках макета.
struct StageWindow: Equatable, Identifiable {
    var id: String
    var bundleID: String?
    var slot: SlotID
    /// Уже обрезана экраном монитора: окно, торчащее за край, на макете не торчит.
    var rect: CGRect
    /// Скругления, которых требует экран: окно в его углу не вылезает за скруглённый угол на рамку монитора.
    var corners = CornerRadii()
    /// Где значок и какого размера; `nil` — окно слишком мало или закрыто окнами спереди.
    var icon: IconPlacement.Spot?
    /// Стоит не там, где записано: оранжевое кольцо.
    var isMisplaced = false
    /// Самое переднее на своём мониторе: светофор цветной, как у окна, с которым работают.
    var isFront = false
    /// Во весь экран: без строки заголовка и скруглений.
    var isFullScreen = false
    var place: StagePlace?
    /// Каким по счёту оно трогается с места, когда окна едут вместе («Вернуть», другой профиль): слева направо, сзади наперёд.
    var moveOrder = 0
}

enum StageWindows {
    /// Каким бывает значок: доля меньшей стороны окна, предел и самый мелкий, который ещё читается.
    struct IconSize: Equatable {
        var share: CGFloat
        var cap: CGFloat
        var minimum: CGFloat

        /// Сторона значка в окне такого размера. Маленькому окну положена бы доля мельче читаемого — берётся самый мелкий читаемый, если он
        /// помещается с полями: пустая плашка не говорит, чьё это окно.
        func side(_ window: CGRect) -> CGFloat {
            let short = min(window.width, window.height)
            return min(max(short * share, min(minimum, short * 0.8)), cap)
        }

        /// Макет на странице: у развёрнутого окна значок крупный — по нему монитор и читается.
        static let stage = IconSize(share: 0.40, cap: 120, minimum: 11)
        /// Малый макет в панели из строки меню.
        static let small = IconSize(share: 0.5, cap: 26, minimum: 8)
        /// Картинка профиля.
        static let picture = IconSize(share: 0.55, cap: 22, minimum: 6)
        /// Картинка рабочего стола в модуле монитора.
        static let thumb = IconSize(share: 0.56, cap: 16, minimum: 6)
    }

    /// Мельче этого окно на макете не видно.
    static let minimumSide: CGFloat = 3

    /// Окна показанных столов, сзади наперёд.
    /// - Parameters:
    ///   - devices: мониторы, на которых рисуем: весь макет или один экран (картинка рабочего стола).
    ///   - desktop: какой стол показывает монитор (`nil` — столы неизвестны: видны все его окна).
    ///   - returning: мышь над «Вернуть» — окна, которые сдвинутся, стоят уже там, куда встанут.
    static func make(
        canvas: MonitorsCanvasModel, devices: [StageLayout.Device], desktop: (SlotID) -> String?, returning: Bool = false,
        icons: IconSize = .stage
    ) -> [StageWindow] {
        var targets: [SlotID: [(order: Int, window: StageWindow)]] = [:]
        for device in devices where device.monitor.presence == .active {
            let desktopID = desktop(device.id)
            let isFullScreen = canvas.desktops(for: device.id)?.desktop(desktopID)?.kind == .fullScreen
            for window in canvas.desks.windows(on: device.id, desktopID: desktopID) {
                var shown = window
                var target = device
                if returning, let ghostID = window.misplacedGhostID, let ghost = canvas.ghosts.first(where: { $0.id == ghostID }),
                   let frame = canvas.globalFrame(of: ghost), let place = devices.first(where: { $0.id == ghost.slot }),
                   place.monitor.presence == .active {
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
        var shown: [(order: Int, window: StageWindow)] = []
        for device in devices {
            let own = (targets[device.id] ?? []).enumerated()
                .sorted { ($0.element.order, $1.offset) > ($1.element.order, $0.offset) }
                .map(\.element)
            var windows = own.map(\.window)
            if !windows.isEmpty { windows[windows.count - 1].isFront = true }
            let placed = withIcons(windows, size: icons, under: device.caption.flatMap { $0.side == .inside ? $0.rect : nil })
            for (item, window) in zip(own, placed) {
                var window = window
                if window.isMisplaced { window.moveOrder = shown.count { $0.window.isMisplaced } }
                shown.append((item.order, window))
            }
        }
        // Порядок наложения общий для всех экранов: окно, которое едет с монитора на монитор, не выскакивает вперёд и не проваливается назад,
        // ещё не тронувшись.
        return shown.enumerated()
            .sorted { ($0.element.order, $1.offset) > ($1.element.order, $0.offset) }
            .map(\.element.window)
    }

    /// Те же окна без оранжевых колец: там, где о «не на месте» не говорят.
    static func calm(_ windows: [StageWindow]) -> [StageWindow] {
        windows.map { window in
            var calm = window
            calm.isMisplaced = false
            return calm
        }
    }

    /// Сколько программ стола на картинке не узнать: их окна закрыты другими или слишком малы, и значков нет.
    static func covered(_ apps: [AppOnScreen], in windows: [StageWindow]) -> Int {
        let seen = Set(windows.filter { $0.icon != nil }.compactMap(\.bundleID))
        return apps.count { !seen.contains($0.bundleID) }
    }

    /// Картинка рабочего стола: его окна и сколько программ на ней не узнать. Число стоит в углу картинки (`badge`), и значок под ним не
    /// прячется: отходит в ту часть окна, что осталась видна, а не осталось — эту программу тоже считает число. Значки, которым число не
    /// мешает, стоят где стояли: у развёрнутого окна — по середине.
    static func thumbnail(
        canvas: MonitorsCanvasModel, device: StageLayout.Device, desktopID: String?, apps: [AppOnScreen], badge: (Int) -> CGRect
    ) -> (windows: [StageWindow], covered: Int) {
        var windows = calm(make(canvas: canvas, devices: [device], desktop: { _ in desktopID }, icons: .thumb))
        let hidden = covered(apps, in: windows)
        guard hidden > 0 else { return (windows, 0) }
        let badge = badge(hidden)
        let moved = withIcons(windows, size: .thumb, under: badge)
        for index in windows.indices where hides(badge, windows[index].icon) { windows[index].icon = moved[index].icon }
        return (windows, covered(apps, in: windows))
    }

    /// Число закрывает значок, а не касается его скруглённого угла.
    private static func hides(_ badge: CGRect, _ icon: IconPlacement.Spot?) -> Bool {
        guard let icon else { return false }
        let common = icon.rect.intersection(badge)
        return !common.isNull && min(common.width, common.height) > 1.5
    }

    private static func window(_ window: DeskWindow, on device: StageLayout.Device) -> StageWindow? {
        let bounds = device.monitor.bounds
        let rect = device.geometry.rect(window.frame, in: bounds).intersection(device.geometry.screen)
        guard !rect.isNull, rect.width >= minimumSide, rect.height >= minimumSide else { return nil }
        return StageWindow(
            id: window.id, bundleID: window.bundleID, slot: device.id, rect: rect, corners: device.geometry.corners(of: rect),
            isMisplaced: window.isMisplaced, isFullScreen: covers(window.frame, bounds),
            place: StagePlace(slot: device.id, frame: window.frame))
    }

    /// Окно закрывает экран целиком, вместе со строкой меню.
    static func covers(_ frame: CGRect, _ bounds: CGRect) -> Bool {
        frame.minX <= bounds.minX + 1 && frame.minY <= bounds.minY + 1 && frame.maxX >= bounds.maxX - 1 && frame.maxY >= bounds.maxY - 1
    }

    /// Значок каждого окна — в видимой части; под подписью, которая стоит внутри экрана, он не прячется.
    static func withIcons(_ windows: [StageWindow], size: IconSize, under caption: CGRect? = nil) -> [StageWindow] {
        let spots = IconPlacement.spots(
            for: windows.map(\.rect), maxSize: size.side, minSize: size.minimum, overlays: caption.map { [$0] } ?? [])
        return zip(windows, spots).map { window, spot in
            var copy = window
            copy.icon = spot
            return copy
        }
    }
}
