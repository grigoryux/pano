import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
@testable import MonitorWindows

/// Подставной источник рабочих столов: раскладку и столы окон задаёт тест; источник считает, сколько раз и о чём его спросили.
final class FakeDesktops: DesktopSource, @unchecked Sendable {
    private struct State {
        var reading: DesktopReading
        var answers: [Int: [String]] = [:]
        var readingCount = 0
        var askCalls: [[Int]] = []
    }

    private let state: Mutex<State>
    /// Шлагбаум на чтение раскладки: тест может остановить пересчёт столов посреди ожидания.
    let readingLatch = Latch()
    /// Шлагбаум на вопрос о столах окон.
    let askLatch = Latch()

    init(_ reading: DesktopReading = DesksFixture.reading()) {
        state = Mutex(State(reading: reading))
    }

    func set(_ reading: DesktopReading) { state.withLock { $0.reading = reading } }
    /// Ответы о столах окон: номер окна → ключи столов (`[]` — ни на одном). Кого нет — «не знаю».
    func setAnswers(_ answers: [Int: [String]]) { state.withLock { $0.answers = answers } }
    func answer(_ number: Int, _ desktops: [String]?) { state.withLock { $0.answers[number] = desktops } }

    var readingCount: Int { state.withLock { $0.readingCount } }
    var askCalls: [[Int]] { state.withLock { $0.askCalls } }
    var askedNumbers: [Int] { askCalls.flatMap { $0 } }

    func reading() async -> DesktopReading {
        state.withLock { $0.readingCount += 1 }
        await readingLatch.pass()
        return state.withLock { $0.reading }
    }

    func desktops(of windows: [Int]) async -> [Int: [String]] {
        await askLatch.pass()
        return state.withLock { state in
            state.askCalls.append(windows)
            return state.answers.filter { windows.contains($0.key) }
        }
    }
}

/// Столы владельца для тестов (номера экранов — как у `Fixture.epoch()`: ноутбук 1, левая 2, средняя 3, правая 4): у ноутбука один
/// стол, у левой и правой по два, у средней два и стол программы во весь экран. Открыты первые столы.
enum DesksFixture {
    static let laptop1 = "B1-0000"
    static let left1 = "L1-0000"
    static let left2 = "L2-0000"
    static let middle1 = "M1-0000"
    static let middle2 = "M2-0000"
    static let middleFull = "MF-0000"
    static let right1 = "R1-0000"
    static let right2 = "R2-0000"

    static let runtimeIDs: [SlotID: UInt32] = [Fixture.laptop: 1, Fixture.left: 2, Fixture.middle: 3, Fixture.right: 4]

    static let spaces: [SlotID: [SpaceEntry]] = [
        Fixture.laptop: [SpaceEntry(uuid: laptop1)],
        Fixture.left: [SpaceEntry(uuid: left1), SpaceEntry(uuid: left2)],
        Fixture.middle: [SpaceEntry(uuid: middle1), SpaceEntry(uuid: middle2), SpaceEntry(uuid: middleFull, isFullScreen: true)],
        Fixture.right: [SpaceEntry(uuid: right1), SpaceEntry(uuid: right2)],
    ]

    /// Раскладка; `currents` — какой стол открыт на экране (по умолчанию первый).
    static func reading(currents: [SlotID: String] = [:], source: DesktopSourceKind = .exact) -> DesktopReading {
        let monitors = [Fixture.laptop, Fixture.left, Fixture.middle, Fixture.right].map { slot in
            MonitorDesktops(
                display: DisplayRef(runtimeID: runtimeIDs[slot], bounds: Fixture.bounds[slot]),
                spaces: spaces[slot]!, current: currents[slot] ?? spaces[slot]!.first!.uuid)
        }
        return DesktopReading(source: source, monitors: monitors)
    }

    /// Раскладка по местам `Fixture.epoch()`.
    static func layout(currents: [SlotID: String] = [:], source: DesktopSourceKind = .exact) -> DesktopLayout {
        DesktopLayout.make(reading(currents: currents, source: source), slots: Fixture.epoch().slots)
    }

    /// Окно описи оконного сервера на экране `slot` (по умолчанию на экране — `onScreen`).
    static func entry(
        _ number: Int, _ bundleID: String? = "com.example.app", on slot: SlotID, x: CGFloat = 100, y: CGFloat = 100,
        width: CGFloat = 800, height: CGFloat = 600, onScreen: Bool = true
    ) -> CGWindowEntry {
        CGWindowEntry(
            number: number, pid: 700 + Int32(number % 50), bounds: Fixture.frame(on: slot, x: x, y: y, width: width, height: height),
            bundleID: bundleID, isOnScreen: onScreen)
    }
}

/// Подставные места подключённых экранов (как их видит холст окна), пока набор не подтверждён; считает вопросы.
final class FakeScreenSlots: ScreenSlotsSource, @unchecked Sendable {
    private let state: Mutex<(slots: [SlotID: DisplayGeometry], calls: Int)>

    init(_ slots: [SlotID: DisplayGeometry] = Fixture.epoch().slots) {
        state = Mutex((slots, 0))
    }

    func set(_ slots: [SlotID: DisplayGeometry]) { state.withLock { $0.slots = slots } }
    var calls: Int { state.withLock { $0.calls } }

    func connectedSlots() async -> [SlotID: DisplayGeometry] {
        state.withLock { state in
            state.calls += 1
            return state.slots
        }
    }
}
