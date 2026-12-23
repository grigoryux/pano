import CoreGraphics

// ═══════════════════════════════════════════════════════════════════════════════
// Корпус монитора на макете: тонкая чёрная рамка, экран внутри неё, у ноутбука — вырез камеры и основание. Чистое значение: по нему
// рисуют и обои, и окна, и картинку профиля, а тест проверяет, что окна не выходят за экран. Все размеры — доли ширины монитора с
// пределами: один и тот же корпус годится и для макета во всю страницу, и для картинки в сто точек.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeviceGeometry: Equatable {
    /// Корпус вместе с рамкой.
    var body: CGRect
    /// Экран: сюда рисуются обои и окна.
    var screen: CGRect
    /// Скругление корпуса сверху и снизу (у крышки ноутбука низ почти прямой).
    var bodyRadius: CGFloat
    var bodyBottomRadius: CGFloat
    var screenRadius: CGFloat
    var screenBottomRadius: CGFloat
    /// Вырез камеры у верхнего края экрана.
    var notch: CGRect?
    /// Основание ноутбука под крышкой.
    var base: CGRect?

    var bezel: CGFloat { screen.minX - body.minX }

    /// Всё вместе: корпус и основание.
    var outer: CGRect { base.map { body.union($0) } ?? body }

    /// - Parameters:
    ///   - tile: место монитора на макете (границы из системы, переведённые в точки макета): соседние мониторы касаются друг друга.
    ///   - isBuiltIn: экран ноутбука.
    ///   - hasNotch: у экрана есть вырез (`Self.hasNotch`).
    ///   - overhang: насколько основание может выступить за крышку слева и справа.
    init(tile: CGRect, isBuiltIn: Bool, hasNotch: Bool = false, overhang: (left: CGFloat, right: CGFloat) = (.infinity, .infinity)) {
        // Зазор между корпусами соседних мониторов: по половине с каждой стороны.
        let gap = Self.clamp(tile.width * 0.014, 1, 6)
        body = tile.insetBy(dx: min(gap / 2, tile.width / 4), dy: min(gap / 2, tile.height / 4))
        let bezel = Self.clamp(tile.width * (isBuiltIn ? 0.0125 : 0.0115), 1, 5)
        screen = body.insetBy(dx: min(bezel, body.width / 4), dy: min(bezel, body.height / 4))
        let short = min(body.width, body.height)
        bodyRadius = Self.clamp(short * (isBuiltIn ? 0.058 : 0.045), 1.5, isBuiltIn ? 13 : 11)
        bodyBottomRadius = isBuiltIn ? min(bodyRadius * 0.3, 3) : bodyRadius
        screenRadius = max(bodyRadius - bezel, 0.75)
        screenBottomRadius = isBuiltIn ? min(1, screenRadius) : screenRadius
        if isBuiltIn {
            let height = Self.baseHeight(for: tile.width)
            let reach = body.width * Self.baseOverhang
            let left = min(reach, max(0, overhang.left))
            let right = min(reach, max(0, overhang.right))
            base = CGRect(x: body.minX - left, y: body.maxY, width: body.width + left + right, height: height)
            if hasNotch {
                let width = screen.width * 0.094
                let depth = max(screen.height * 0.030, 1.5)
                if width >= 5 { notch = CGRect(x: screen.midX - width / 2, y: screen.minY, width: width, height: depth) }
            }
        }
    }

    /// Один экран, без рамки корпуса: картинка рабочего стола.
    init(bare screen: CGRect, radius: CGFloat) {
        body = screen
        self.screen = screen
        bodyRadius = radius
        bodyBottomRadius = radius
        screenRadius = radius
        screenBottomRadius = radius
    }

    /// Насколько основание шире крышки с каждой стороны (доля ширины крышки).
    static let baseOverhang: CGFloat = 0.062

    static func baseHeight(for width: CGFloat) -> CGFloat {
        clamp(width * 0.0175, 1.5, 7)
    }

    /// Вырез есть у экрана ноутбука выше обычных 16:10 (1512×982, 1728×1117, 2056×1329). Разрешение без полосы у выреза — ровно 16:10,
    /// и вырез на таком экране не виден.
    static func hasNotch(_ bounds: CGRect, isBuiltIn: Bool) -> Bool {
        guard isBuiltIn, bounds.width > 0, bounds.height > 0 else { return false }
        return bounds.width / bounds.height < 1.58
    }

    // MARK: Окна

    /// Рамка в общих точках → место на экране макета (рамка корпуса чуть ужимает картинку).
    func rect(_ global: CGRect, in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .null }
        let x = screen.width / bounds.width
        let y = screen.height / bounds.height
        return CGRect(
            x: screen.minX + (global.minX - bounds.minX) * x, y: screen.minY + (global.minY - bounds.minY) * y,
            width: global.width * x, height: global.height * y)
    }

    /// Скругления углов окна `rect`, при которых оно не вылезает за скруглённые углы экрана: в самом углу — как у экрана, поодаль — меньше,
    /// вдали от угла — никаких.
    func corners(of rect: CGRect) -> CornerRadii {
        let left = rect.minX - screen.minX
        let right = screen.maxX - rect.maxX
        let top = rect.minY - screen.minY
        let bottom = screen.maxY - rect.maxY
        return CornerRadii(
            topLeading: max(0, screenRadius - max(left, top)), topTrailing: max(0, screenRadius - max(right, top)),
            bottomLeading: max(0, screenBottomRadius - max(left, bottom)), bottomTrailing: max(0, screenBottomRadius - max(right, bottom)))
    }

    static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }
}
