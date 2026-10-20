import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Перетаскивание призрака окна: арифметика без экрана")
struct WindowDragTests {
    /// Экраны владельца в общих точках; холст 700 pt шириной: масштаб считается так же, как в окне.
    static let screens: [WindowDrag.Screen] = MonitorFixtures.completeSet.monitors.map { WindowDrag.Screen(slot: $0.slot, bounds: $0.bounds) }
    static let transform = CanvasTransform(bounds: MonitorFixtures.completeSet.bounds, fitting: CGSize(width: 700, height: 300), padding: 12)
    static var scale: CGFloat { transform.scale }

    /// Окно 1280×785 в левом верхнем углу правой панели (как первое окно сетки 2×2).
    static let start = CGRect(x: 2056, y: -1421, width: 1280, height: 785)

    func drag(_ dx: CGFloat, _ dy: CGFloat, start: CGRect = Self.start) -> WindowDrag {
        WindowDrag(start: start, screens: Self.screens, scale: Self.scale, translation: CGSize(width: dx, height: dy))
    }

    @Test("Короткий сдвиг — нажатие, а не перенос")
    func smallMoveIsTap() {
        #expect(drag(0, 0).end() == .tap)
        #expect(drag(2, 1).end() == .tap)
        #expect(!drag(2, 1).isDrag)
        #expect(drag(3, 0).isDrag)
    }

    @Test("Перенос внутри своего экрана: окно сдвигается на сдвиг мыши, поделённый на масштаб, в долях экрана тоже")
    func moveWithinScreen() throws {
        // 30 точек холста вправо и 15 вниз = (30, 15) / масштаб общих точек: далеко от краёв и центра экрана, магнита нет.
        let result = drag(30, 15).end()
        guard case .moved(let landing) = result else { Issue.record("ожидали перенос, а вышло \(result)"); return }
        let dx = 30 / Self.scale
        let dy = 15 / Self.scale
        #expect(landing.slot == MonitorFixtures.right)
        #expect(abs(landing.frame.minX - (Self.start.minX + dx)) < 0.001)
        #expect(abs(landing.frame.minY - (Self.start.minY + dy)) < 0.001)
        #expect(landing.frame.size == Self.start.size, "размер не меняется")
        let screen = MonitorFixtures.rightBounds
        #expect(abs(landing.fraction.minX - (landing.frame.minX - screen.minX) / screen.width) < 1e-9)
        #expect(abs(landing.fraction.width - 0.5) < 1e-9, "ширина окна — полэкрана")
        #expect(landing.placement == GhostPlacement(slot: MonitorFixtures.right, fraction: landing.fraction))
    }

    @Test("Перенос на другой экран: центр окна над левой панелью — окно садится на «левую»")
    func moveToAnotherScreen() throws {
        // От правой панели до левой: центр окна должен оказаться на левой (x от −2048 до 0, y от −1280 до 0).
        let start = CGRect(x: 2056 + 100, y: -1421 + 100, width: 1280, height: 785)
        let target = CGPoint(x: -1024, y: -640)
        let dx = (target.x - start.midX) * Self.scale
        let dy = (target.y - start.midY) * Self.scale
        let result = drag(dx, dy, start: start).end()
        guard case .moved(let landing) = result else { Issue.record("ожидали перенос, а вышло \(result)"); return }
        #expect(landing.slot == MonitorFixtures.left)
        #expect(MonitorFixtures.leftBounds.contains(landing.frame), "окно целиком внутри левой панели: \(landing.frame)")
        #expect(landing.fraction.minX >= 0 && landing.fraction.maxX <= 1 && landing.fraction.minY >= 0 && landing.fraction.maxY <= 1)
    }

    @Test("Прижим к видимой области: окно не выходит за свой экран")
    func clampedInsideScreen() throws {
        // Центр остаётся на правой панели, но окно «торчало» бы за правый нижний край.
        let start = CGRect(x: 4000, y: -300, width: 600, height: 400)
        let result = drag(40, 40, start: start).end()
        guard case .moved(let landing) = result else { Issue.record("ожидали перенос, а вышло \(result)"); return }
        #expect(landing.slot == MonitorFixtures.right)
        #expect(MonitorFixtures.rightBounds.contains(landing.frame), "окно внутри экрана: \(landing.frame)")
    }

    @Test("Окно больше экрана ужимается до экрана")
    func oversizeShrinks() throws {
        // Окно 3000×1500 на правой панели 2560×1600 переносится на среднюю 2048×1280.
        let start = CGRect(x: 2056, y: -1421, width: 3000, height: 1500)
        let dx = (1024 - start.midX) * Self.scale
        let dy = (-640 - start.midY) * Self.scale
        let result = drag(dx, dy, start: start).end()
        guard case .moved(let landing) = result else { Issue.record("ожидали перенос, а вышло \(result)"); return }
        #expect(landing.slot == MonitorFixtures.middle)
        #expect(landing.frame.width <= 2048 + 0.001 && landing.frame.height <= 1280 + 0.001)
        #expect(MonitorFixtures.middleBounds.insetBy(dx: -0.001, dy: -0.001).contains(landing.frame))
    }

    @Test("Магнит: рядом с левым краем и центром экрана окно примагничивается, далеко — нет")
    func snapping() throws {
        let screen = MonitorFixtures.middleBounds
        // Окно 600×400 на средней: сдвинем так, чтобы левый край оказался в 4 точках холста от края экрана.
        let start = CGRect(x: screen.minX + 400, y: screen.minY + 300, width: 600, height: 400)
        let nearLeft = (screen.minX + 4 / Self.scale - start.minX) * Self.scale
        let snapped = drag(nearLeft, 0, start: start).landing
        #expect(snapped?.frame.minX == screen.minX, "в 4 точках холста от края — примагнитилось к краю")
        let farLeft = (screen.minX + 20 / Self.scale - start.minX) * Self.scale
        let free = drag(farLeft, 0, start: start).landing
        #expect(abs((free?.frame.minX ?? 0) - (screen.minX + 20 / Self.scale)) < 0.001, "в 20 точках холста магнита нет")
        // Центр по горизонтали.
        let centered = drag((screen.midX - 300 + 3 / Self.scale - start.minX) * Self.scale, 0, start: start).landing
        #expect(centered?.frame.midX == screen.midX, "около центра — по центру экрана")
    }

    @Test("Слишком далеко от экранов — перенос отменяется, окно возвращается; рядом с экраном — ближайший экран")
    func outsideScreens() throws {
        // Центр окна далеко над всеми экранами.
        let far = drag(0, -4000 * Self.scale).end()
        #expect(far == .cancelled)
        // Центр окна чуть вне правого края всей раскладки (в пределах maxOutside) — ближайшая правая панель.
        let start = CGRect(x: 4000, y: -600, width: 400, height: 300)
        let dx = (MonitorFixtures.rightBounds.maxX + 10 / Self.scale - start.midX) * Self.scale
        guard case .moved(let landing) = drag(dx, 0, start: start).end() else { Issue.record("ожидали посадку на ближайший экран"); return }
        #expect(landing.slot == MonitorFixtures.right)
        #expect(MonitorFixtures.rightBounds.contains(landing.frame))
    }

    @Test("Вернули туда же — «без изменений», а не перенос")
    func unchanged() {
        // Сдвиг на 10 точек холста и обратно, пока магнит не вернул окно на то же место: окно у левого края экрана.
        let start = CGRect(x: MonitorFixtures.rightBounds.minX, y: MonitorFixtures.rightBounds.minY, width: 600, height: 400)
        let result = drag(4, 4, start: start).end()
        #expect(result == .unchanged, "магнит вернул окно в тот же угол: \(result)")
    }

    @Test("Пустая раскладка: посадки нет")
    func noScreens() {
        let empty = WindowDrag(start: Self.start, screens: [], scale: 0.1, translation: CGSize(width: 50, height: 50))
        #expect(empty.landing == nil)
        #expect(empty.end() == .cancelled)
    }

    @Test("Призрак из заготовки: положение в общих точках считается по доле экрана и совпадает со стартом переноса")
    func ghostFrameMatchesFixture() throws {
        let canvas = MonitorFixtures.withWindows
        let first = try #require(canvas.ghosts.first { $0.id == "w1" })
        let frame = try #require(canvas.globalFrame(of: first))
        #expect(abs(frame.minX - 2056) < 0.001 && abs(frame.minY + 1421) < 0.001)
        #expect(abs(frame.width - 1280) < 0.001 && abs(frame.height - 785) < 0.001)
    }
}

@Suite("Холст: перевод общих точек в точки холста и обратно")
struct CanvasTransformTests {
    let bounds = MonitorFixtures.completeSet.bounds

    @Test("Границы четырёх экранов владельца: от −2048 до 4616 по X и от −1421 до 1329 по Y")
    func fixtureBounds() {
        #expect(bounds == CGRect(x: -2048, y: -1421, width: 6664, height: 2750))
        #expect(MonitorsCanvasModel.empty.bounds == .zero)
    }

    @Test("Вписывание по центру: масштаб по меньшей стороне, поля со всех сторон")
    func fitting() {
        let transform = CanvasTransform(bounds: bounds, fitting: CGSize(width: 700, height: 400), padding: 10)
        let rect = transform.canvasRect(bounds)
        #expect(rect.minX >= 10 - 0.001 && rect.maxX <= 690 + 0.001)
        #expect(rect.minY >= 10 - 0.001 && rect.maxY <= 390 + 0.001)
        // Ширина упирается в поля: 680 / 6664.
        #expect(abs(transform.scale - 680.0 / 6664.0) < 1e-9)
        #expect(abs(rect.midX - 350) < 0.001 && abs(rect.midY - 200) < 0.001, "по центру")
    }

    @Test("Туда и обратно: точка и прямоугольник возвращаются без потерь")
    func roundTrip() {
        let transform = CanvasTransform(bounds: bounds, fitting: CGSize(width: 640, height: 280), padding: 12)
        let point = CGPoint(x: 2056, y: -1421)
        let back = transform.globalPoint(transform.canvasPoint(point))
        #expect(abs(back.x - point.x) < 1e-6 && abs(back.y - point.y) < 1e-6)
        let rect = MonitorFixtures.middleBounds
        let rectBack = transform.globalRect(transform.canvasRect(rect))
        #expect(abs(rectBack.minX - rect.minX) < 1e-6 && abs(rectBack.width - rect.width) < 1e-6 && abs(rectBack.height - rect.height) < 1e-6)
    }

    @Test("Высота холста по ширине: следует за раскладкой, но в пределах")
    func heightForWidth() {
        let natural = CanvasTransform.height(for: 640, bounds: bounds, padding: 12)
        #expect(natural > 150 && natural < 340)
        #expect(CanvasTransform.height(for: 640, bounds: .zero, padding: 12) == 150)
        let tall = CGRect(x: 0, y: 0, width: 1000, height: 5000)
        #expect(CanvasTransform.height(for: 640, bounds: tall, padding: 12) == 340, "очень высокая раскладка упирается в потолок")
        let wide = CGRect(x: 0, y: 0, width: 10_000, height: 500)
        #expect(CanvasTransform.height(for: 640, bounds: wide, padding: 12) == 150, "очень вытянутая — в пол")
    }
}
