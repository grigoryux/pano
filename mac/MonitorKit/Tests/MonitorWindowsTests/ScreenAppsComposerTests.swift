import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Приложения по экранам: сводка из опроса окон и границ экранов")
struct ScreenAppsComposerTests {
    private let mail = "com.example.mail"
    private let chat = "com.example.chat"
    private let notes = "com.example.notes"

    /// Обычное окно приложения 800×600 на экране `slot`; по умолчанию стоит в 100 пт от угла экрана.
    private func window(
        _ token: UInt64, _ bundleID: String, on slot: SlotID, x: CGFloat = 100, y: CGFloat = 100,
        minimized: Bool = false, fullScreen: Bool = false, subrole: String = WindowRole.standardSubrole
    ) -> LiveWindow {
        Fixture.live(
            token, bundleID, frame: Fixture.frame(on: slot, x: x, y: y, width: 800, height: 600),
            minimized: minimized, fullScreen: fullScreen, subrole: subrole)
    }

    /// Окно, которое знает только оконный сервер, на экране `slot`.
    private func server(
        _ number: Int, _ bundleID: String?, on slot: SlotID, _ classification: CGOnlyClassification = .otherSpace
    ) -> CGOnlyWindow {
        CGOnlyWindow(
            number: number, pid: Int32(number), bundleID: bundleID,
            bounds: Fixture.frame(on: slot, x: 200, y: 150, width: 900, height: 700), classification: classification)
    }

    private func compose(_ windows: [LiveWindow] = [], _ cgOnly: [CGOnlyWindow] = [], slots: [SlotID]? = nil) -> [ScreenAppsSummary] {
        ScreenAppsComposer.compose(scan: WindowScan(windows: windows, cgOnly: cgOnly), slotBounds: Fixture.slotBounds(slots: slots))
    }

    /// Список приложений в заданном порядке.
    private func apps(_ pairs: KeyValuePairs<String, Int>) -> [AppCount] {
        pairs.map { AppCount(bundleID: $0.key, windows: $0.value) }
    }

    @Test("Два экрана, окна на каждом: приложения считаются по своему экрану и идут по убыванию числа окон")
    func windowsOfEachScreen() {
        let result = compose(
            [window(1, mail, on: Fixture.left), window(2, chat, on: Fixture.left), window(3, chat, on: Fixture.left), window(4, mail, on: Fixture.middle)],
            slots: [Fixture.left, Fixture.middle])
        #expect(result == [
            ScreenAppsSummary(slot: Fixture.left, here: apps([chat: 2, mail: 1])),
            ScreenAppsSummary(slot: Fixture.middle, here: apps([mail: 1])),
        ])
    }

    @Test("Свёрнутые и служебные окна (диалог, панель, лист) не считаются; окно на весь экран на виду, оно считается")
    func minimizedAndServiceWindowsDoNotCount() {
        let frame = Fixture.frame(on: Fixture.middle, x: 100, y: 100, width: 800, height: 600)
        let service = [
            Fixture.live(10, chat, frame: frame, subrole: "AXDialog"),
            Fixture.live(11, chat, frame: frame, subrole: "AXFloatingWindow"),
            LiveWindow(handle: Fixture.handle(12), bundleID: chat, role: "AXSheet", subrole: "", frame: frame),
        ]
        let result = compose(
            service + [
                window(1, mail, on: Fixture.middle),
                window(2, mail, on: Fixture.middle, minimized: true),
                window(3, notes, on: Fixture.middle, fullScreen: true),
            ],
            slots: [Fixture.middle])
        #expect(result == [ScreenAppsSummary(slot: Fixture.middle, here: apps([mail: 1, notes: 1]))])
    }

    @Test("На других столах — только окна оконного сервера с пометкой «другой стол» и известным приложением; экран — по центру границ; «на виду» и «на других столах» не смешиваются")
    func otherDesktops() {
        let cgOnly = [
            server(1, chat, on: Fixture.left), server(2, chat, on: Fixture.middle), server(3, chat, on: Fixture.middle),
            server(4, mail, on: Fixture.middle),
            server(5, mail, on: Fixture.left, .minimized), server(6, mail, on: Fixture.left, .hidden),
            server(7, mail, on: Fixture.left, .nonStandard), server(8, mail, on: Fixture.left, .notExposed),
            server(9, nil, on: Fixture.left),  // другой стол, но приложение неизвестно: значка не будет
        ]
        let result = compose([window(20, chat, on: Fixture.middle)], cgOnly, slots: [Fixture.left, Fixture.middle])
        #expect(result == [
            ScreenAppsSummary(slot: Fixture.left, otherDesktops: apps([chat: 1])),
            ScreenAppsSummary(slot: Fixture.middle, here: apps([chat: 1]), otherDesktops: apps([chat: 2, mail: 1])),
        ])
    }

    @Test("Окно вне экранов набора пропускается — и на виду, и на другом столе; решает центр рамки: окно, висящее за краем экрана, но с центром на нём, считается")
    func windowsOutsideTheScreensAreSkipped() {
        // Правой панели и ноутбука в наборе нет: их окна «никуда не попали».
        let hanging = Fixture.live(1, mail, frame: CGRect(x: -2048 - 600, y: -1280 + 300, width: 1400, height: 600))  // центр на левой, большая часть за её краем
        let onAbsentScreen = window(2, chat, on: Fixture.right)
        let farAway = Fixture.live(3, chat, frame: CGRect(x: 9000, y: 9000, width: 800, height: 600))
        let result = compose(
            [hanging, onAbsentScreen, farAway], [server(4, chat, on: Fixture.right), server(5, notes, on: Fixture.laptop)],
            slots: [Fixture.left, Fixture.middle])
        #expect(result == [
            ScreenAppsSummary(slot: Fixture.left, here: apps([mail: 1])),
            ScreenAppsSummary(slot: Fixture.middle),
        ])
    }

    @Test("Экран окна определяется той же арифметикой, что у планировщика и профиля: сетка центров по всем экранам, стыки между экранами и зазор")
    func usesTheSameScreenLookupAsThePlanner() {
        let bounds = Fixture.slotBounds()
        var centers: [CGPoint] = []
        for x in stride(from: CGFloat(-2600), through: 5000, by: 211) {
            for y in stride(from: CGFloat(-1600), through: 1300, by: 173) { centers.append(CGPoint(x: x, y: y)) }
        }
        // Стыки и края: левая|средняя по x = 0, средняя|ноутбук по y = 0, зазор между средней и правой (2048…2056), правый край правой.
        centers += [
            CGPoint(x: 0, y: -100), CGPoint(x: -0.5, y: -100), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: -0.5),
            CGPoint(x: 2048, y: -100), CGPoint(x: 2055.5, y: -100), CGPoint(x: 2056, y: -100), CGPoint(x: 4616, y: 0), CGPoint(x: 4615.5, y: 0),
        ]
        var windows: [LiveWindow] = []
        var elsewhere: [CGOnlyWindow] = []
        var expected: [SlotID: Int] = [:]
        for (index, center) in centers.enumerated() {
            let frame = CGRect(x: center.x - 400, y: center.y - 300, width: 800, height: 600)
            windows.append(Fixture.live(UInt64(index + 1), mail, frame: frame))
            elsewhere.append(CGOnlyWindow(number: index + 1, pid: 1, bundleID: chat, bounds: frame, classification: .otherSpace))
            if let slot = SlotLookup.slot(containingCenterOf: frame, in: bounds) { expected[slot, default: 0] += 1 }
        }
        #expect(expected.count == 4, "сетка попала на все четыре экрана: \(expected)")
        let result = compose(windows, elsewhere)
        #expect(result.map(\.slot) == bounds.keys.sorted(), "сводка на каждый экран набора")
        for summary in result {
            let count = expected[summary.slot, default: 0]
            #expect(summary.here == (count == 0 ? [] : apps([mail: count])), "на виду, \(summary.slot): \(summary.here)")
            #expect(summary.otherDesktops == (count == 0 ? [] : apps([chat: count])), "на других столах, \(summary.slot): \(summary.otherDesktops)")
        }
    }

    @Test("Порядок приложений не зависит от порядка опроса: по убыванию числа окон, при равенстве — по идентификатору")
    func theOrderIsDeterministic() {
        var windows: [LiveWindow] = []
        var elsewhere: [CGOnlyWindow] = []
        var token: UInt64 = 1
        for (bundleID, count) in [("com.example.b", 2), ("com.example.a", 2), ("com.example.c", 3), ("com.example.d", 1)] {
            for _ in 0..<count {
                windows.append(window(token, bundleID, on: Fixture.middle))
                elsewhere.append(server(Int(token), bundleID, on: Fixture.middle))
                token += 1
            }
        }
        let expected = ScreenAppsSummary(
            slot: Fixture.middle,
            here: apps(["com.example.c": 3, "com.example.a": 2, "com.example.b": 2, "com.example.d": 1]),
            otherDesktops: apps(["com.example.c": 3, "com.example.a": 2, "com.example.b": 2, "com.example.d": 1]))
        func shuffled<T>(_ items: [T]) -> [T] {
            items.enumerated().sorted { ($0.offset % 3, $0.offset) < ($1.offset % 3, $1.offset) }.map(\.element)
        }
        let orders: [(name: String, windows: [LiveWindow], server: [CGOnlyWindow])] = [
            ("как есть", windows, elsewhere),
            ("наоборот", windows.reversed(), elsewhere.reversed()),
            ("вперемешку", shuffled(windows), shuffled(elsewhere)),
        ]
        for order in orders {
            #expect(compose(order.windows, order.server, slots: [Fixture.middle]) == [expected], "порядок опроса: \(order.name)")
        }
    }

    @Test("На каждый экран набора — своя сводка, в том числе пустая, по порядку места экрана; экранов нет — сводок нет")
    func everyScreenOfTheSetHasAnEntry() {
        let result = compose([window(1, mail, on: Fixture.right)])
        #expect(result.map(\.slot) == [Fixture.laptop, Fixture.left, Fixture.middle, Fixture.right].sorted())
        #expect(result.filter { !$0.isEmpty }.map(\.slot) == [Fixture.right])
        #expect(compose().allSatisfy { $0.isEmpty }, "опрос пуст — сводки пусты")
        #expect(compose([window(1, mail, on: Fixture.right)], slots: []).isEmpty, "экранов нет — сводок нет")
        #expect(ScreenAppsSummary(slot: Fixture.left, otherDesktops: apps([mail: 1])).isEmpty == false, "только другие столы — экран не пуст")
    }
}
