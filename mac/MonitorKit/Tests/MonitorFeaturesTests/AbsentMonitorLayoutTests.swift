import CoreGraphics
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Отсутствующие мониторы на холсте — рядом с подключёнными, а не поверх них (владелец 07.11.2026: пунктир прежних мониторов лежал
// на настоящих плитках, подписи налезали друг на друга). Сдвиг сохранённой раскладки по общим мониторам, выталкивание наименьшим шагом,
// крайний случай — снаружи общей рамки; порядок входа не влияет, наложений нет никогда (200 случайных раскладок).
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Отсутствующие мониторы на холсте не ложатся на подключённые")
struct AbsentMonitorLayoutTests {
    typealias Layout = AbsentMonitorLayout

    static let laptop = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    static let left = CGRect(x: -2048, y: -1280, width: 2048, height: 1280)
    static let middle = CGRect(x: 0, y: -1280, width: 2048, height: 1280)
    static let right = CGRect(x: 2056, y: -1421, width: 2560, height: 1600)

    /// Наложений нет: ни с подключёнными, ни между собой (касание краями можно).
    func expectNoOverlaps(_ placed: [SlotID: CGRect], live: [CGRect], _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        let rects = placed.sorted { $0.key < $1.key }
        for (index, (slot, rect)) in rects.enumerated() {
            for other in live {
                #expect(!Layout.overlaps(rect, other), "«\(slot)» \(rect) лежит на подключённом \(other). \(comment.map { "\($0)" } ?? "")",
                        sourceLocation: sourceLocation)
            }
            for (otherSlot, otherRect) in rects[(index + 1)...] {
                #expect(!Layout.overlaps(rect, otherRect), "«\(slot)» \(rect) лежит на «\(otherSlot)» \(otherRect). \(comment.map { "\($0)" } ?? "")",
                        sourceLocation: sourceLocation)
            }
        }
    }

    @Test("Ничего не сдвинулось и места свободны — отсутствующие стоят ровно по сохранённой раскладке (касание краями — не наложение)")
    func identity() {
        let placed = Layout.place(
            [(id: "левая", saved: Self.left), (id: "средняя", saved: Self.middle), (id: "правая", saved: Self.right)],
            live: [Self.laptop], anchors: [(saved: Self.laptop, live: Self.laptop)])
        #expect(placed == ["левая": Self.left, "средняя": Self.middle, "правая": Self.right])
        let alone = Layout.place([(id: "правая", saved: Self.right)], live: [], anchors: [])
        #expect(alone == ["правая": Self.right], "общих нет — сдвига нет")
        #expect(!Layout.overlaps(Self.middle, Self.laptop) && !Layout.overlaps(Self.left, Self.middle), "касаются краями")
        #expect(!Layout.overlaps(Self.middle, Self.middle.offsetBy(dx: 2047.6, dy: 0)), "полточки — не наложение")
        #expect(Layout.overlaps(Self.middle, Self.middle.offsetBy(dx: 2047, dy: 0)))
    }

    @Test("Сменился главный экран (закрыли крышку): все подключённые сдвинулись одинаково — отсутствующий сдвинут так же")
    func anchorShift() {
        let shift = CGVector(dx: 0, dy: 1280)
        let liveLeft = Self.left.offsetBy(dx: shift.dx, dy: shift.dy)
        let liveMiddle = Self.middle.offsetBy(dx: shift.dx, dy: shift.dy)
        let placed = Layout.place(
            [(id: "правая", saved: Self.right), (id: "ноутбук", saved: Self.laptop)],
            live: [liveLeft, liveMiddle],
            anchors: [(saved: Self.left, live: liveLeft), (saved: Self.middle, live: liveMiddle)])
        #expect(placed["правая"] == Self.right.offsetBy(dx: shift.dx, dy: shift.dy))
        #expect(placed["ноутбук"] == Self.laptop.offsetBy(dx: shift.dx, dy: shift.dy), "ноутбук под средней, как стоит на столе")
        #expect(Layout.offset([(saved: Self.left, live: Self.left.offsetBy(dx: 0.4, dy: -0.3))]) == .zero, "сдвиг округляется до точки")
    }

    @Test("Сдвиг — самый частый: один переставленный монитор остальных не тянет; поровну — у группы с большим монитором, затем меньший (dx, dy)")
    func mostCommonOffset() {
        let moved = Self.left.offsetBy(dx: 2048, dy: 0)
        let anchors = [(saved: Self.laptop, live: Self.laptop), (saved: Self.left, live: moved), (saved: Self.right, live: Self.right)]
        #expect(Layout.offset(anchors) == .zero)
        let placed = Layout.place([(id: "средняя", saved: Self.middle)], live: [Self.laptop, moved, Self.right], anchors: anchors)
        #expect(placed["средняя"] != Self.middle.offsetBy(dx: 2048, dy: 0), "не за левой")
        // Поровну по одному: побеждает группа с большим монитором (правая 2560×1600 больше ноутбука).
        let tie = [(saved: Self.laptop, live: Self.laptop.offsetBy(dx: 10, dy: 0)), (saved: Self.right, live: Self.right.offsetBy(dx: 0, dy: 20))]
        #expect(Layout.offset(tie) == CGVector(dx: 0, dy: 20))
        // Те же мониторы — меньший (dx, dy).
        let twins = [(saved: Self.left, live: Self.left.offsetBy(dx: 30, dy: 0)), (saved: Self.middle, live: Self.middle.offsetBy(dx: -30, dy: 5))]
        #expect(Layout.offset(twins) == CGVector(dx: -30, dy: 5))
        #expect(Layout.offset([]) == .zero)
    }

    @Test("Лёг на плитку, и ближе всего выйти вбок — выталкивается вбок, вплотную")
    func horizontalPush() {
        let live = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let placed = Layout.place([(id: "a", saved: CGRect(x: 800, y: 100, width: 600, height: 600))], live: [live], anchors: [])
        #expect(placed["a"] == CGRect(x: 1000, y: 100, width: 600, height: 600), "вправо на 200 — ближе всего")
        let fromLeft = Layout.place([(id: "b", saved: CGRect(x: -400, y: 300, width: 600, height: 300))], live: [live], anchors: [])
        #expect(fromLeft["b"] == CGRect(x: -600, y: 300, width: 600, height: 300), "влево на 200")
    }

    @Test("Лёг на плитку, и ближе всего выйти вверх или вниз — выталкивается по вертикали; поровну — от центра препятствия, затем по порядку")
    func verticalPush() {
        let live = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let up = Layout.place([(id: "a", saved: CGRect(x: 100, y: -500, width: 800, height: 600))], live: [live], anchors: [])
        #expect(up["a"] == CGRect(x: 100, y: -600, width: 800, height: 600))
        let down = Layout.place([(id: "b", saved: CGRect(x: 100, y: 900, width: 800, height: 600))], live: [live], anchors: [])
        #expect(down["b"] == CGRect(x: 100, y: 1000, width: 800, height: 600))
        // Ровно поверх (как левая, вставшая на место средней): поровну вверх и вниз, центры совпадают — по порядку, вверх.
        let same = Layout.place([(id: "средняя", saved: Self.middle)], live: [Self.middle], anchors: [])
        #expect(same["средняя"] == Self.middle.offsetBy(dx: 0, dy: -1280))
        // Поровну вправо и вниз, центр места правее и ниже центра плитки: оба шага «от центра» — по порядку, вправо.
        let corner = Layout.place([(id: "c", saved: CGRect(x: 900, y: 900, width: 200, height: 200))], live: [live], anchors: [])
        #expect(corner["c"] == CGRect(x: 1000, y: 900, width: 200, height: 200))
        // Поровну вправо, влево и вверх (по 600): по горизонтали центры совпадают, а место выше центра плитки — вверх («от центра»),
        // хотя по порядку первым шёл бы «вправо».
        let away = Layout.place([(id: "d", saved: CGRect(x: 400, y: -200, width: 200, height: 800))], live: [live], anchors: [])
        #expect(away["d"] == CGRect(x: 400, y: -800, width: 200, height: 800), "\(String(describing: away["d"]))")
    }

    @Test("Два отсутствующих на одном месте не ложатся друг на друга: второй выталкивается из-под первого")
    func twoGhostsDoNotOverlap() {
        let live = [Self.laptop]
        let placed = Layout.place(
            [(id: "средняя", saved: Self.middle), (id: "средняя 2", saved: Self.middle.offsetBy(dx: 300, dy: 200))],
            live: live, anchors: [])
        #expect(placed["средняя"] == Self.middle, "первый (левее) — на своём месте")
        expectNoOverlaps(placed, live: live)
    }

    @Test("Вытолкнутое ложится на соседнюю плитку — выталкивается дальше, шаг за шагом")
    func pushesThroughSeveralTiles() throws {
        // Сетка 3×3 плиток 100×100 без зазоров, место 150×150 посередине: вверх из-под центральной, затем ещё вверх из-под верхней.
        var live: [CGRect] = []
        for row in 0..<3 {
            for column in 0..<3 { live.append(CGRect(x: column * 100, y: row * 100, width: 100, height: 100)) }
        }
        let start = CGRect(x: 75, y: 60, width: 150, height: 150)
        let placed = try #require(Layout.place([(id: "a", saved: start)], live: live, anchors: [])["a"])
        expectNoOverlaps(["a": placed], live: live)
        #expect(placed == CGRect(x: 75, y: -150, width: 150, height: 150), "\(placed)")
    }

    @Test("Вытолкнуть некуда (место шире щели между плитками, шаги ходят по кругу) — встаёт вплотную снаружи общей рамки, с ближней стороны")
    func fallbackOutsideTheBoundingBox() throws {
        // Две высокие плитки и щель 50 между ними; место шириной 70 в щели: из-под левой — вправо на правую, из-под правой — влево на
        // левую, и так все 8 шагов.
        let live = [CGRect(x: 0, y: 0, width: 100, height: 1000), CGRect(x: 150, y: 0, width: 100, height: 1000)]
        let start = CGRect(x: 90, y: 0, width: 70, height: 1000)
        let placed = try #require(Layout.place([(id: "a", saved: start)], live: live, anchors: [])["a"])
        let box = live.reduce(CGRect.null) { $0.union($1) }
        expectNoOverlaps(["a": placed], live: live)
        #expect(placed.size == start.size)
        // До краёв рамки: вправо и влево по 160, вверх и вниз по 1000 — вправо (центры по горизонтали совпадают, по порядку).
        #expect(placed == CGRect(x: 250, y: 0, width: 70, height: 1000), "\(placed)")
        #expect(placed.minX == box.maxX, "касается рамки снаружи")
    }

    @Test("Порядок отсутствующих, плиток и общих мониторов на итог не влияет")
    func orderIndependence() {
        let live = [Self.laptop, Self.left.offsetBy(dx: 2048, dy: 0), Self.right]
        let anchors = [(saved: Self.laptop, live: live[0]), (saved: Self.left, live: live[1]), (saved: Self.right, live: live[2])]
        let absent: [(id: SlotID, saved: CGRect)] = [
            (id: "средняя", saved: Self.middle), (id: "средняя 2", saved: Self.middle), (id: "верх", saved: CGRect(x: 0, y: -2000, width: 2048, height: 900)),
        ]
        let reference = Layout.place(absent, live: live, anchors: anchors)
        expectNoOverlaps(reference, live: live)
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<20 {
            let shuffled = Layout.place(
                absent.shuffled(using: &generator), live: live.shuffled(using: &generator), anchors: anchors.shuffled(using: &generator))
            #expect(shuffled == reference)
        }
    }

    @Test("200 случайных раскладок: отсутствующие не ложатся ни на подключённые, ни друг на друга, размеры сохранены")
    func randomLayoutsNeverOverlap() {
        var generator = SeededGenerator(seed: 20_261_107)
        func value(_ range: ClosedRange<Int>) -> CGFloat { CGFloat(Int.random(in: range, using: &generator)) }
        func screen() -> CGRect {
            CGRect(x: value(-5000...5000), y: value(-3000...3000), width: value(800...3000), height: value(500...2000))
        }
        for round in 0..<200 {
            let live = (0..<Int.random(in: 1...6, using: &generator)).map { _ in screen() }
            let absent = (0..<Int.random(in: 1...5, using: &generator)).map { (id: SlotID("место \($0)"), saved: screen()) }
            // Общие мониторы — часть подключённых, с разными сдвигами (иногда все одинаковые).
            let anchors = live.prefix(Int.random(in: 0...live.count, using: &generator)).map { rect in
                (saved: rect.offsetBy(dx: -value(-300...300), dy: -value(-300...300)), live: rect)
            }
            let placed = Layout.place(absent, live: live, anchors: Array(anchors))
            #expect(placed.count == absent.count)
            for item in absent { #expect(placed[item.id]?.size == item.saved.size) }
            expectNoOverlaps(placed, live: live, "раскладка \(round)")
        }
    }
}

/// Повторяемые «случайные» числа (SplitMix64): тот же прогон на каждом запуске.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
