import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Склейка описи: ответы приложений (Accessibility) + опись оконного сервера (без заголовков) → `WindowScan`.
// Чистая функция без обращений к системе — живой слой подаёт ей готовые значения, тесты — подставные.
//
//   • окно сервера связывается с окном Accessibility по ПРОЦЕССУ и ТОЧНЫМ границам (±0,5 пт на плавающую точку) в два прохода:
//     сначала окна на экране с окнами, которые обязаны быть на экране, потом остальное; номер окна сервера остаётся у окна
//     Accessibility (`windowNumber`) — по нему узнаётся стол окна;
//   • непарные окна сервера классифицируются: приложение скрыто → `hidden`; окно на экране, а Accessibility его не
//     отдаёт, и все окна приложения, которое не ответило или не успело, → `notExposed` (нельзя сказать, «где» они: на
//     другом столе или просто не прочитаны); вне экрана → `minimized` (если у приложения есть свёрнутые окна
//     Accessibility без пары) или `otherSpace`; окно процесса, которого мы не опрашиваем, → `nonStandard`.
//   • порядковый номер считается среди ОБЫЧНЫХ окон приложения в порядке Accessibility; у необычных он −1.
// ═══════════════════════════════════════════════════════════════════════════════

/// Приложение, окна которого опрашиваются.
public struct AppTarget: Sendable, Hashable {
    public var pid: Int32
    public var bundleID: String
    public var isHidden: Bool

    public init(pid: Int32, bundleID: String, isHidden: Bool = false) {
        self.pid = pid
        self.bundleID = bundleID
        self.isHidden = isHidden
    }
}

/// Окно, как его прочитал Accessibility (до присвоения порядкового номера).
public struct RawWindow: Sendable, Equatable {
    public var token: UInt64
    public var title: String
    public var role: String
    public var subrole: String
    public var document: String?
    public var frame: CGRect
    public var isMinimized: Bool
    public var isFullScreen: Bool

    public init(
        token: UInt64, title: String = "", role: String = WindowRole.window, subrole: String = WindowRole.standardSubrole,
        document: String? = nil, frame: CGRect, isMinimized: Bool = false, isFullScreen: Bool = false
    ) {
        self.token = token
        self.title = title
        self.role = role
        self.subrole = subrole
        self.document = document
        self.frame = frame
        self.isMinimized = isMinimized
        self.isFullScreen = isFullScreen
    }
}

/// Ответ одного приложения на чтение окон.
public struct AppReading: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case ok
        /// Не отвечает (или признано не отвечающим на ближайшие секунды).
        case unresponsive
        /// Accessibility отвечает «нет права».
        case noPermission
        /// Приложение не отдаёт список окон.
        case unsupported
    }

    public var status: Status
    public var windows: [RawWindow]

    public init(status: Status, windows: [RawWindow] = []) {
        self.status = status
        self.windows = windows
    }

    /// Сколько после двух неответов подряд приложение не опрашивается (считается «молчащим»). Очередь отложенных
    /// повторяет записи молчащих приложений позже этого срока (`PendingLedger.Policy.unresponsiveDelay`): повтор внутри
    /// паузы наткнулся бы на ту же паузу и пропал впустую.
    public static let unresponsivePause: Duration = .seconds(30)
}

/// Окно в описи оконного сервера (без заголовка).
public struct ServerWindow: Sendable, Equatable {
    /// Окна меньше этого в число «известных» не входят.
    public static let minimumSide: CGFloat = 100

    public var number: Int
    public var pid: Int32
    public var layer: Int
    public var bounds: CGRect
    public var isOnScreen: Bool

    public init(number: Int, pid: Int32, layer: Int = 0, bounds: CGRect, isOnScreen: Bool) {
        self.number = number
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
        self.isOnScreen = isOnScreen
    }

    /// Обычное окно приложения: слой 0, не меньше 100 пт по каждой стороне.
    public var isKnown: Bool {
        layer == 0 && bounds.width >= Self.minimumSide && bounds.height >= Self.minimumSide
    }
}

public enum ScanComposer {
    public static func compose(
        targets: [AppTarget],
        reads: [(target: AppTarget, reading: AppReading)],
        timedOut: [AppTarget],
        server: [ServerWindow]
    ) -> WindowScan {
        let known = server.filter(\.isKnown)
        var windows: [LiveWindow] = []
        var unresponsive = Set<String>()
        var ordinalByBundle: [String: Int] = [:]
        var axByPID: [Int32: [Candidate]] = [:]

        let ordered = reads.sorted { ($0.target.bundleID, $0.target.pid) < ($1.target.bundleID, $1.target.pid) }
        for (target, reading) in ordered {
            if reading.status == .unresponsive { unresponsive.insert(target.bundleID) }
            for raw in reading.windows {
                let isStandard = raw.role == WindowRole.window && raw.subrole == WindowRole.standardSubrole
                var ordinal = -1
                if isStandard {
                    ordinal = ordinalByBundle[target.bundleID, default: 0]
                    ordinalByBundle[target.bundleID] = ordinal + 1
                }
                windows.append(
                    LiveWindow(
                        handle: WindowHandle(pid: target.pid, token: raw.token),
                        bundleID: target.bundleID,
                        title: raw.title,
                        role: raw.role,
                        subrole: raw.subrole,
                        docURL: raw.document,
                        frame: raw.frame,
                        isMinimized: raw.isMinimized,
                        isFullScreen: raw.isFullScreen,
                        ordinal: ordinal
                    )
                )
                axByPID[target.pid, default: []].append(Candidate(
                    index: windows.count - 1, frame: raw.frame, isMinimized: raw.isMinimized,
                    mustBeOnScreen: !raw.isMinimized && !target.isHidden,
                    mayBeOffScreen: raw.isMinimized || raw.isFullScreen || target.isHidden))
            }
        }
        for target in timedOut { unresponsive.insert(target.bundleID) }

        // Связывание по процессу и точным границам в два прохода; каждое окно Accessibility занимается не больше одним окном сервера.
        //   1) окна сервера НА ЭКРАНЕ — с окнами Accessibility, которые обязаны быть на экране (не свёрнуты, приложение не скрыто):
        //      иначе двойник того же размера на другом столе, стоящий в описи раньше, отдал бы видимому окну свой номер и свой стол;
        //   2) остальные окна сервера — с оставшимися окнами Accessibility, которых на экране может и не быть (свёрнутые, во весь экран
        //      на другом столе, окна скрытого приложения). Видимое окно, не нашедшее пары на экране, остаётся без номера: стол его
        //      неизвестен, и это безопаснее чужого стола.
        var claimed = Set<Int>()
        var paired = Set<Int>()
        func pair(_ record: ServerWindow, eligible: (Candidate) -> Bool) {
            guard !paired.contains(record.number), let candidates = axByPID[record.pid],
                  let match = candidates.first(where: { !claimed.contains($0.index) && eligible($0) && nearlyEqual($0.frame, record.bounds) })
            else { return }
            claimed.insert(match.index)
            paired.insert(record.number)
            windows[match.index].windowNumber = record.number
        }
        for record in known where record.isOnScreen { pair(record) { $0.mustBeOnScreen } }
        for record in known { pair(record) { $0.mayBeOffScreen } }
        // Свёрнутые окна Accessibility без пары: на них «сажаем» непарные окна сервера вне экрана.
        var unpairedMinimized: [Int32: Int] = [:]
        for (pid, frames) in axByPID {
            unpairedMinimized[pid] = frames.filter { $0.isMinimized && !claimed.contains($0.index) }.count
        }

        let targetByPID = Dictionary(targets.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let unreadPIDs = Set(targets.filter { unresponsive.contains($0.bundleID) }.map(\.pid))
        var cgOnly: [CGOnlyWindow] = []
        for record in known where !paired.contains(record.number) {
            let target = targetByPID[record.pid]
            let classification: CGOnlyClassification
            if target == nil {
                classification = .nonStandard
            } else if target?.isHidden == true {
                classification = .hidden
            } else if record.isOnScreen || unreadPIDs.contains(record.pid) {
                classification = .notExposed
            } else if unpairedMinimized[record.pid, default: 0] > 0 {
                unpairedMinimized[record.pid, default: 0] -= 1
                classification = .minimized
            } else {
                classification = .otherSpace
            }
            cgOnly.append(CGOnlyWindow(number: record.number, pid: record.pid, bundleID: target?.bundleID, bounds: record.bounds, classification: classification))
        }

        return WindowScan(
            windows: windows,
            cgOnly: cgOnly,
            runningBundleIDs: Set(targets.map(\.bundleID)),
            runningPIDs: Set(targets.map(\.pid)),
            unresponsiveBundleIDs: unresponsive,
            appsScanned: targets.count,
            windowServerCount: known.count,
            deadlineHit: !timedOut.isEmpty,
            onScreenNumbers: Set(known.filter(\.isOnScreen).map(\.number))
        )
    }

    /// Окно Accessibility — кандидат в пару окну сервера.
    private struct Candidate {
        var index: Int
        var frame: CGRect
        var isMinimized: Bool
        /// Не свёрнуто, приложение не скрыто: такое окно на экране, и пара ему — окно сервера на экране.
        var mustBeOnScreen: Bool
        /// Свёрнуто, во весь экран или приложение скрыто: такого окна на экране может и не быть.
        var mayBeOffScreen: Bool
    }

    private static func nearlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 && abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5
    }
}
