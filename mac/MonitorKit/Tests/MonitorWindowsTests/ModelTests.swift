import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Окна: геометрия и запись")
struct WindowModelTests {
    @Test("Слот окна — тот, чьи границы содержат центр окна")
    func slotByCenter() {
        let bounds = Fixture.slotBounds()
        // Окно почти целиком на средней, но выступает на левую: центр решает.
        let frame = CGRect(x: -100, y: -900, width: 600, height: 400)
        #expect(SlotLookup.slot(containingCenterOf: frame, in: bounds) == Fixture.middle)
        // Центр на левой при большей части площади на средней.
        let other = CGRect(x: -700, y: -900, width: 1000, height: 400)
        #expect(SlotLookup.slot(containingCenterOf: other, in: bounds) == Fixture.left)
    }

    @Test("Центр ровно на границе экранов относится к правому экрану; в зазоре и вне экранов слота нет")
    func slotOnBoundaryAndOutside() {
        let bounds = Fixture.slotBounds()
        let twin: [SlotID: CGRect] = ["а": CGRect(x: 0, y: 0, width: 100, height: 100), "б": CGRect(x: 100, y: 0, width: 100, height: 100)]
        #expect(SlotLookup.slot(containingCenterOf: CGRect(x: 50, y: 10, width: 100, height: 20), in: twin) == "б")
        // Центр (2048, 150): между ноутбуком (до 1728) и правой (с 2056) зазор — ни один экран его не содержит.
        #expect(SlotLookup.slot(containingCenterOf: CGRect(x: 1998, y: 100, width: 100, height: 100), in: bounds) == nil)
        #expect(SlotLookup.slot(containingCenterOf: CGRect(x: 5000, y: 5000, width: 100, height: 100), in: bounds) == nil)
    }

    @Test("Пересекающиеся границы (зеркало): выигрывает меньший SlotID, порядок словаря не важен")
    func mirroredSlotsAreDeterministic() {
        let mirrored: [SlotID: CGRect] = ["б": CGRect(x: 0, y: 0, width: 100, height: 100), "а": CGRect(x: 0, y: 0, width: 100, height: 100)]
        for _ in 0..<20 {
            #expect(SlotLookup.slot(containingCenterOf: CGRect(x: 10, y: 10, width: 20, height: 20), in: mirrored) == "а")
        }
    }

    @Test("Место окна считается от начала экрана; экран выше главного имеет отрицательный Y")
    func placementIsRelativeToDisplay() {
        let frame = CGRect(x: 100, y: -1180, width: 800, height: 600)  // на средней: её origin (0, -1280)
        let placement = Placement(frame: frame, slot: Fixture.middle, displayBounds: Fixture.bounds[Fixture.middle]!)
        #expect(near(placement.rel, CGRect(x: 100, y: 100, width: 800, height: 600)))
        #expect(near(placement.frac, CGRect(x: 100.0 / 2048, y: 100.0 / 1280, width: 800.0 / 2048, height: 600.0 / 1280), 1e-9))
        #expect(placement.displaySize == CGSize(width: 2048, height: 1280))
        #expect(placement.slot == Fixture.middle)
    }

    @Test("Тот же размер экрана — цель в точках, иной размер — по долям")
    func targetUsesRelOrFrac() {
        let placement = Placement(
            frame: CGRect(x: 100, y: -1180, width: 800, height: 600),
            slot: Fixture.middle,
            displayBounds: Fixture.bounds[Fixture.middle]!
        )
        // Тот же размер, но экран теперь в другом месте общего пространства.
        let moved = CGRect(x: 500, y: -2000, width: 2048, height: 1280)
        #expect(near(placement.target(onDisplay: moved), CGRect(x: 600, y: -1900, width: 800, height: 600)))
        // Экран на 1 пт отличается (округление системы) — всё ещё «тот же».
        let almost = CGRect(x: 0, y: -1280, width: 2049, height: 1279)
        #expect(near(placement.target(onDisplay: almost), CGRect(x: 100, y: -1180, width: 800, height: 600)))
        // Размер экрана изменился вдвое по ширине: доли.
        let narrower = CGRect(x: 0, y: -1280, width: 1024, height: 1280)
        let byFraction = placement.target(onDisplay: narrower)
        #expect(near(byFraction, CGRect(x: 50, y: -1180, width: 400, height: 600), 1e-6))
    }

    @Test("Допуски: положение ±2 пт, размер ±3 пт или 1 % — что больше")
    func toleranceBoundaries() {
        let target = CGRect(x: 100, y: 100, width: 1000, height: 800)
        let tolerance = FrameTolerance.standard
        #expect(tolerance.isWithin(CGRect(x: 102, y: 98, width: 1000, height: 800), of: target))
        #expect(!tolerance.isWithin(CGRect(x: 102.5, y: 100, width: 1000, height: 800), of: target))
        // 1 % от 1000 = 10 пт: больше 3, поэтому допуск по ширине 10.
        #expect(tolerance.isWithin(CGRect(x: 100, y: 100, width: 1010, height: 800), of: target))
        #expect(!tolerance.isWithin(CGRect(x: 100, y: 100, width: 1011, height: 800), of: target))
        // У маленького окна 1 % меньше 3 пт: действует 3.
        let small = CGRect(x: 0, y: 0, width: 200, height: 150)
        #expect(tolerance.isWithin(CGRect(x: 0, y: 0, width: 203, height: 150), of: small))
        #expect(!tolerance.isWithin(CGRect(x: 0, y: 0, width: 203.5, height: 150), of: small))
    }

    @Test("Окно попадает в профили, только если оно обычное и не меньше 120×80")
    func trackedWindows() {
        let big = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(Fixture.live(1, frame: big).isTracked)
        #expect(Fixture.live(2, frame: CGRect(x: 0, y: 0, width: 120, height: 80)).isTracked)
        #expect(!Fixture.live(3, frame: CGRect(x: 0, y: 0, width: 119, height: 80)).isTracked)
        #expect(!Fixture.live(4, frame: CGRect(x: 0, y: 0, width: 120, height: 79)).isTracked)
        #expect(!Fixture.live(5, frame: big, subrole: "AXDialog").isTracked)
        #expect(!Fixture.live(6, frame: big, subrole: "AXFloatingWindow").isStandard)
    }

    @Test("Сводка снимка не зависит от порядка окон и меняется при сдвиге окна")
    func digestIsOrderIndependent() {
        let a = CGWindowEntry(number: 1, pid: 10, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        let b = CGWindowEntry(number: 2, pid: 11, bounds: CGRect(x: 900, y: 0, width: 800, height: 600))
        #expect(CGWindowSnapshot(entries: [a, b]).digest == CGWindowSnapshot(entries: [b, a]).digest)
        var moved = b
        moved.bounds.origin.x += 1
        #expect(CGWindowSnapshot(entries: [a, b]).digest != CGWindowSnapshot(entries: [a, moved]).digest)
        #expect(CGWindowSnapshot(entries: [a]).digest != CGWindowSnapshot(entries: [a, b]).digest)
        #expect(CGWindowSnapshot().digest == CGWindowSnapshot(entries: []).digest)
    }

    @Test("Запись окна читается обратно; недостающие необязательные поля получают запасные значения")
    func recordCodable() throws {
        let record = Fixture.record(
            "ru.keepcoder.Telegram", title: "Чат", volatile: true, docURL: "file:///a.txt", ordinal: 2,
            slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 0, y: 0, width: 1280, height: 785)
        )
        let data = try JSONEncoder().encode(record)
        #expect(try JSONDecoder().decode(WindowRecord.self, from: data) == record)

        let minimal = """
        {"id":"\(record.id.uuidString)","bundleID":"a.b","placement":\(String(decoding: try JSONEncoder().encode(record.placement), as: UTF8.self))}
        """
        let decoded = try JSONDecoder().decode(WindowRecord.self, from: Data(minimal.utf8))
        #expect(decoded.title == "" && !decoded.titleVolatile && decoded.docURL == nil && !decoded.isMinimized && decoded.ordinal == 0)
    }
}
