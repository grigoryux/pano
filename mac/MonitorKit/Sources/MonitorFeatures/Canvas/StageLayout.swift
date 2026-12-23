import CoreGraphics
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Раскладка макета стола: корпуса мониторов на своих местах, подпись каждого СНАРУЖИ (экран она не закрывает), петли между створками
// тройного монитора. Чистое значение: вид только рисует, а тест проверяет, что подпись не лежит ни на чужом мониторе, ни на соседней
// подписи, а всё вместе помещается в отведённое место.
//
// Подпись стоит над монитором; сверху занято (ноутбук под внешними мониторами) — под ним; занято и снизу — внутри экрана.
// ═══════════════════════════════════════════════════════════════════════════════

struct StageLayout: Equatable {
    /// Где подпись монитора.
    enum Side: Equatable {
        case above, below, inside
    }

    struct Caption: Equatable {
        var side: Side
        /// Какой из вариантов подписи влез (0 — полный).
        var variant: Int
        var rect: CGRect
    }

    struct Device: Equatable, Identifiable {
        var monitor: CanvasMonitor
        var geometry: DeviceGeometry
        var caption: Caption?

        var id: SlotID { monitor.slot }
    }

    /// Строка подписи и зазор между ней и корпусом.
    static let captionHeight: CGFloat = 16
    static let captionGap: CGFloat = 6

    var size: CGSize
    var transform: CanvasTransform
    var devices: [Device]
    /// Петли тройного монитора — между соседними створками.
    var hinges: [CGRect]

    /// - Parameters:
    ///   - captions: ширины вариантов подписи каждого монитора, от полного к короткому; нет записи — подписи нет.
    init(monitors: [CanvasMonitor], size: CGSize, captions: [SlotID: [CGFloat]] = [:]) {
        self.size = size
        let frame = Frame(monitors: monitors, captions: captions)
        let fitted = frame.fit(size)
        let transform = CanvasTransform(bounds: frame.union, scale: fitted.scale, origin: fitted.origin)
        self.transform = transform
        let sides = frame.sides(scale: fitted.scale)
        devices = monitors.map { monitor in
            let tile = transform.canvasRect(monitor.bounds)
            let geometry = DeviceGeometry(
                tile: tile, isBuiltIn: monitor.isBuiltIn, hasNotch: DeviceGeometry.hasNotch(monitor.bounds, isBuiltIn: monitor.isBuiltIn),
                overhang: Self.overhang(monitor, tile: tile, among: monitors, transform: transform))
            var device = Device(monitor: monitor, geometry: geometry)
            if let widths = captions[monitor.slot], !widths.isEmpty {
                device.caption = Self.caption(widths, side: sides[monitor.slot] ?? .inside, geometry: geometry)
            }
            return device
        }
        hinges = Self.hinges(devices)
    }

    func device(_ slot: SlotID) -> Device? { devices.first { $0.id == slot } }

    /// Высота макета для ширины: мониторы не искажаются, подписи и основание ноутбука помещаются.
    static func height(for width: CGFloat, monitors: [CanvasMonitor], captions: [SlotID: [CGFloat]] = [:]) -> CGFloat {
        let frame = Frame(monitors: monitors, captions: captions)
        guard frame.union.width > 0 else { return 0 }
        let scale = frame.scale(width: width, height: .infinity)
        let insets = frame.insets(scale: scale)
        return (frame.union.height * scale + insets.top + insets.bottom).rounded(.up)
    }

    // MARK: Подписи

    /// Первый вариант, который не шире корпуса (короткий — какой есть): соседние подписи друг на друга не заходят.
    private static func caption(_ widths: [CGFloat], side: Side, geometry: DeviceGeometry) -> Caption {
        let room = side == .inside ? geometry.screen.width - 12 : geometry.outer.width
        let variant = widths.firstIndex { $0 <= room } ?? widths.count - 1
        let width = min(widths[variant], max(room, 0))
        let origin = switch side {
        case .above: CGPoint(x: geometry.body.midX - width / 2, y: geometry.body.minY - captionGap - captionHeight)
        case .below: CGPoint(x: geometry.body.midX - width / 2, y: geometry.outer.maxY + captionGap)
        case .inside: CGPoint(x: geometry.screen.minX + 6, y: geometry.screen.minY + 6)
        }
        return Caption(side: side, variant: variant, rect: CGRect(origin: origin, size: CGSize(width: width, height: captionHeight)))
    }

    // MARK: Основание ноутбука и петли

    /// Сколько места у основания слева и справа: упирается в соседний монитор на той же высоте — не заходит на него.
    private static func overhang(
        _ monitor: CanvasMonitor, tile: CGRect, among monitors: [CanvasMonitor], transform: CanvasTransform
    ) -> (left: CGFloat, right: CGFloat) {
        guard monitor.isBuiltIn else { return (0, 0) }
        var room = (left: CGFloat.infinity, right: CGFloat.infinity)
        let line = tile.maxY
        for other in monitors where other.slot != monitor.slot {
            let rect = transform.canvasRect(other.bounds)
            guard rect.minY < line + 8, rect.maxY > line - 1 else { continue }
            if rect.midX < tile.midX { room.left = min(room.left, max(0, tile.minX - rect.maxX)) }
            if rect.midX >= tile.midX { room.right = min(room.right, max(0, rect.minX - tile.maxX)) }
        }
        return room
    }

    /// Петли — только у тройного монитора (створки называются `…-L`, `…-M`, `…-R`) и только между створками, стоящими вплотную: по две на
    /// стык, как у настоящего.
    private static func hinges(_ devices: [Device]) -> [CGRect] {
        func leaf(_ device: Device) -> (family: String, place: Int)? {
            let name = device.monitor.name
            guard device.monitor.presence == .active, device.monitor.duplicateOf == nil, name.count > 2,
                  let place = ["-L", "-M", "-R"].firstIndex(where: name.hasSuffix) else { return nil }
            return (String(name.dropLast(2)), place)
        }
        var result: [CGRect] = []
        for left in devices {
            guard let first = leaf(left) else { continue }
            for right in devices {
                guard let second = leaf(right), second.family == first.family, second.place == first.place + 1 else { continue }
                let (a, b) = (left.geometry, right.geometry)
                let top = max(a.body.minY, b.body.minY)
                let bottom = min(a.body.maxY, b.body.maxY)
                let height = bottom - top
                let gap = b.body.minX - a.body.maxX
                guard height > min(a.body.height, b.body.height) * 0.6, gap >= 0, gap < a.body.width * 0.05 else { continue }
                let grip = max(a.bezel, b.bezel) * 0.55
                for place in [0.20, 0.80] {
                    let block = height * 0.085
                    result.append(CGRect(x: a.body.maxX - grip, y: top + height * place - block / 2, width: gap + grip * 2, height: block))
                }
            }
        }
        return result
    }
}

// MARK: - Масштаб и поля

/// Сколько места нужно мониторам вокруг себя: подписи сверху и снизу, основание ноутбука. Поля зависят от масштаба, а масштаб — от
/// полей; несколько подстановок сходятся (поля меняются намного медленнее масштаба).
private struct Frame {
    let monitors: [CanvasMonitor]
    let captions: [SlotID: [CGFloat]]
    let union: CGRect

    struct Insets {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var left: CGFloat = 0
        var right: CGFloat = 0
    }

    init(monitors: [CanvasMonitor], captions: [SlotID: [CGFloat]]) {
        self.monitors = monitors
        self.captions = captions
        let union = monitors.reduce(CGRect.null) { $0.union($1.bounds) }
        self.union = union.isNull ? .zero : union
    }

    private static let block = StageLayout.captionHeight + StageLayout.captionGap

    /// Где у каждого монитора свободно для подписи при таком масштабе.
    func sides(scale: CGFloat) -> [SlotID: StageLayout.Side] {
        // Подпись помещается, если до соседа не меньше её высоты с зазорами.
        let clearance = (Self.block + 4) / max(scale, 0.0001)
        var result: [SlotID: StageLayout.Side] = [:]
        for monitor in monitors where captions[monitor.slot]?.isEmpty == false {
            let rect = monitor.bounds
            let neighbours = monitors.filter { other in
                other.slot != monitor.slot && min(other.bounds.maxX, rect.maxX) - max(other.bounds.minX, rect.minX) > rect.width * 0.02
            }
            let blockedAbove = neighbours.contains { $0.bounds.maxY > rect.minY - clearance && $0.bounds.minY < rect.minY }
            let blockedBelow = neighbours.contains { $0.bounds.minY < rect.maxY + clearance && $0.bounds.maxY > rect.maxY }
            result[monitor.slot] = !blockedAbove ? .above : (!blockedBelow ? .below : .inside)
        }
        return result
    }

    func insets(scale: CGFloat) -> Insets {
        var insets = Insets()
        let sides = sides(scale: scale)
        for monitor in monitors {
            let side = sides[monitor.slot]
            let width = monitor.bounds.width * scale
            if side == .above { insets.top = max(insets.top, Self.block - (monitor.bounds.minY - union.minY) * scale) }
            var footer: CGFloat = 0
            if monitor.isBuiltIn {
                footer += DeviceGeometry.baseHeight(for: width)
                let reach = width * DeviceGeometry.baseOverhang
                insets.left = max(insets.left, reach - (monitor.bounds.minX - union.minX) * scale)
                insets.right = max(insets.right, reach - (union.maxX - monitor.bounds.maxX) * scale)
            }
            if side == .below { footer += Self.block }
            insets.bottom = max(insets.bottom, footer - (union.maxY - monitor.bounds.maxY) * scale)
        }
        return insets
    }

    func scale(width: CGFloat, height: CGFloat) -> CGFloat {
        guard union.width > 0, union.height > 0 else { return 1 }
        func fitting(_ insets: Insets) -> CGFloat {
            max(0.0001, min((width - insets.left - insets.right) / union.width, (height - insets.top - insets.bottom) / union.height))
        }
        var scale = fitting(Insets())
        for _ in 0..<6 { scale = fitting(insets(scale: scale)) }
        return scale
    }

    /// Масштаб и начало: всё вместе (мониторы, подписи, основание) — по середине отведённого места.
    func fit(_ size: CGSize) -> (scale: CGFloat, origin: CGPoint) {
        let scale = scale(width: size.width, height: size.height)
        let insets = insets(scale: scale)
        let free = CGSize(
            width: size.width - insets.left - insets.right - union.width * scale,
            height: size.height - insets.top - insets.bottom - union.height * scale)
        return (scale, CGPoint(x: insets.left + max(0, free.width) / 2, y: insets.top + max(0, free.height) / 2))
    }
}

// MARK: - Кто стоит на макете

extension MonitorsCanvasModel {
    /// Отсутствующие стоят рядом с подключёнными погасшими: видно, кого нет за столом. Но внешних мониторов нет ни одного и никого не
    /// ждём — значит, ноутбук унесли: он один и крупно, а не маленьким под рядом пустых экранов. Кого нет, говорят модули под макетом.
    var stageMonitors: [CanvasMonitor] {
        let connected = monitors.filter(\.isConnected)
        let isWaiting = monitors.contains { monitor in
            if case .ghost(let since) = monitor.presence { return since != nil }
            return false
        }
        guard !isWaiting, connected.contains(where: { $0.presence == .active }), connected.allSatisfy(\.isBuiltIn) else { return monitors }
        return connected
    }
}
