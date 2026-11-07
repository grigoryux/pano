import CoreGraphics
import Foundation
import MonitorWindows
import Synchronization

/// Подставной рабочий стол для сквозного сценария: окна с рамками, опись, перемещение, право и рабочие столы (как их отвечает точный
/// источник). Настоящих окон не трогает.
final class PipelineDesktop: WindowSource, WindowMover, PermissionProbe, DragProbe, DesktopSource, @unchecked Sendable {
    static let app = "com.example.notes"
    static let pid: Int32 = 501

    /// Столы экранов стенда (номера экранов — как у `Screens`: встроенный 1, левая 2, средняя 4, правая 10). Ключи столов — тоже
    /// тайна: в журнал, тексты и файлы они не попадают.
    enum Desk {
        static let builtin1 = "desk-uuid-B1"
        static let left1 = "desk-uuid-L1"
        static let left2 = "desk-uuid-L2"
        static let middle1 = "desk-uuid-M1"
        static let middle2 = "desk-uuid-M2"
        static let right1 = "desk-uuid-R1"
        static let right2 = "desk-uuid-R2"
        static let all = [builtin1, left1, left2, middle1, middle2, right1, right2]
    }

    /// Экран со своими столами (рамки — по ним видимые окна относятся к открытому столу).
    typealias Screen = (runtimeID: UInt32, bounds: CGRect, desks: [String])

    /// Экраны «хорошего дня» с их столами.
    static let goodScreens: [Screen] = [
        (1, CGRect(x: 0, y: 0, width: 2056, height: 1329), [Desk.builtin1]),
        (2, CGRect(x: -2048, y: -1280, width: 2048, height: 1280), [Desk.left1, Desk.left2]),
        (4, CGRect(x: 0, y: -1280, width: 2048, height: 1280), [Desk.middle1, Desk.middle2]),
        (10, CGRect(x: 2056, y: -1421, width: 2560, height: 1600), [Desk.right1, Desk.right2]),
    ]

    /// Экраны нового тройного (номера как у `Screens.newTriple`): ноутбук, левая 3, средняя 2, правая 6. У спрятанного второго входа
    /// (видеоповтора) своих столов нет.
    static let newTripleScreens: [Screen] = [
        (1, CGRect(x: 0, y: 0, width: 2056, height: 1329), [Desk.builtin1]),
        (3, CGRect(x: -2872, y: -1440, width: 2560, height: 1440), [Desk.left1, Desk.left2]),
        (2, CGRect(x: -312, y: -1440, width: 2560, height: 1440), [Desk.middle1, Desk.middle2]),
        (6, CGRect(x: 2248, y: -1440, width: 2560, height: 1440), [Desk.right1, Desk.right2]),
    ]

    private struct State {
        /// Экраны со столами, как их отвечает источник столов; меняются, когда тест подключает другие мониторы.
        var screens: [Screen]
        var windows: [UInt64: LiveWindow]
        /// Окна, которые знает только оконный сервер (другой стол, свёрнуто): в описи Accessibility у них пары нет.
        var cgOnly: [CGOnlyWindow] = []
        var moves: [MoveRequest] = []
        /// Открытый стол экрана (номер экрана → ключ стола); по умолчанию первый.
        var current: [UInt32: String] = [:]
        /// Столы окон, заданные тестом; остальные — по умолчанию (видимое — открытый стол своего экрана, «другой стол» — второй).
        var desksOf: [Int: [String]] = [:]
    }

    private let state: Mutex<State>

    init(windows: [LiveWindow], screens: [Screen] = PipelineDesktop.goodScreens) {
        state = Mutex(State(screens: screens, windows: Dictionary(uniqueKeysWithValues: windows.map { ($0.handle.token, $0) })))
    }

    /// Подключены другие мониторы: их экраны и столы (столы отключённых macOS сливает в ноутбук — тест так и задаёт).
    func setScreens(_ screens: [Screen]) { state.withLock { $0.screens = screens } }

    /// Окно приложения заметок (или другого приложения — `bundleID` и `pid`) с рамкой `frame`.
    static func window(_ token: UInt64, _ frame: CGRect, bundleID: String = app, pid: Int32 = pid) -> LiveWindow {
        LiveWindow(
            handle: WindowHandle(pid: pid, token: token), bundleID: bundleID, title: "Заметка \(token)", frame: frame, ordinal: Int(token) - 1)
    }

    func frame(_ token: UInt64) -> CGRect? { state.withLock { $0.windows[token]?.frame } }
    func setFrame(_ token: UInt64, _ frame: CGRect) { state.withLock { $0.windows[token]?.frame = frame } }
    var moves: [MoveRequest] { state.withLock { $0.moves } }

    /// Появилось окно, которое видит Accessibility.
    func add(_ window: LiveWindow) { state.withLock { $0.windows[window.handle.token] = window } }
    /// Окно пропало из описи Accessibility (закрыто, ушло на другой стол…).
    func remove(_ token: UInt64) { state.withLock { $0.windows[token] = nil } }
    /// Окна, которые знает только оконный сервер: другой стол, свёрнутые. Заменяет прежний список.
    func setCGOnly(_ windows: [CGOnlyWindow]) { state.withLock { $0.cgOnly = windows } }
    /// Владелец открыл другой стол экрана (номер экрана как у `Screens`).
    func openDesktop(_ desk: String, onDisplay runtimeID: UInt32) { state.withLock { $0.current[runtimeID] = desk } }
    /// Стол окна по ответу системы (номер окна — как у оконного сервера: у окон Accessibility это их номер в стенде).
    func setDesktops(_ number: Int, _ desks: [String]) { state.withLock { $0.desksOf[number] = desks } }

    // MARK: WindowSource

    func cgSnapshot() async -> CGWindowSnapshot {
        state.withLock { state in
            CGWindowSnapshot(entries: state.windows.values.sorted { $0.handle.token < $1.handle.token }.map {
                CGWindowEntry(number: Int($0.handle.token), pid: $0.handle.pid, bounds: $0.frame)
            })
        }
    }

    /// Полная опись: окна Accessibility — на экране, окна «только сервера» — не на экране.
    func inventory() async -> [CGWindowEntry] {
        state.withLock { state in
            state.windows.values.sorted { $0.handle.token < $1.handle.token }.map {
                CGWindowEntry(number: Int($0.handle.token), pid: $0.handle.pid, bounds: $0.frame, bundleID: $0.bundleID, isOnScreen: true)
            } + state.cgOnly.map {
                CGWindowEntry(number: $0.number, pid: $0.pid, bounds: $0.bounds, bundleID: $0.bundleID, isOnScreen: false)
            }
        }
    }

    func scan() async -> WindowScan {
        state.withLock { state in
            let windows = state.windows.values.sorted { $0.handle.token < $1.handle.token }
            return WindowScan(
                windows: windows,
                cgOnly: state.cgOnly,
                runningBundleIDs: Set([Self.app] + windows.map(\.bundleID) + state.cgOnly.compactMap(\.bundleID)),
                runningPIDs: Set([Self.pid] + windows.map(\.handle.pid) + state.cgOnly.map(\.pid)),
                appsScanned: 1, windowServerCount: windows.count + state.cgOnly.count)
        }
    }

    // MARK: DesktopSource

    func reading() async -> DesktopReading {
        state.withLock { state in
            DesktopReading(source: .exact, monitors: state.screens.map { screen in
                MonitorDesktops(
                    display: DisplayRef(runtimeID: screen.runtimeID, bounds: screen.bounds),
                    spaces: screen.desks.map { SpaceEntry(uuid: $0) },
                    current: state.current[screen.runtimeID] ?? screen.desks.first)
            })
        }
    }

    func desktops(of windows: [Int]) async -> [Int: [String]] {
        state.withLock { state in
            var answers: [Int: [String]] = [:]
            for number in windows {
                if let explicit = state.desksOf[number] {
                    answers[number] = explicit
                } else if let window = state.windows[UInt64(number)], let screen = Self.screen(containing: window.frame, in: state.screens) {
                    answers[number] = [state.current[screen.runtimeID] ?? screen.desks[0]]
                } else if let window = state.cgOnly.first(where: { $0.number == number }), window.classification == .otherSpace,
                          let screen = Self.screen(containing: window.bounds, in: state.screens) {
                    let open = state.current[screen.runtimeID] ?? screen.desks[0]
                    if let other = screen.desks.first(where: { $0 != open }) { answers[number] = [other] }
                }
            }
            return answers
        }
    }

    private static func screen(containing frame: CGRect, in screens: [Screen]) -> Screen? {
        screens.first { $0.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) }
    }

    // MARK: WindowMover

    func move(_ request: MoveRequest) async -> MoveResult {
        state.withLock { state in
            state.moves.append(request)
            guard var window = state.windows[request.handle.token] else { return MoveResult(outcome: .refused) }
            window.frame = request.target
            state.windows[request.handle.token] = window
            return MoveResult(outcome: .moved, finalFrame: request.target)
        }
    }

    // MARK: Остальные порты

    func isTrusted() async -> Bool { true }
    func secondsSinceLastDrag() -> Double { 1_000 }
}
