import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Заготовки для листов состояний и тестов: расстановка владельца, как её замерили 19.10.2026
// (`.context/notes/displays-research.md`): встроенный (0, 0) 2056×1329; средняя (0, −1280) 2048×1280;
// левая (−2048, −1280) 2048×1280; правая через DisplayLink (2056, −1421) 2560×1600. Окна на правой лежат
// сеткой 2×2 по 1280×785. Время «сейчас» зафиксировано, чтобы листы и тексты не менялись от запуска к запуску.
// ═══════════════════════════════════════════════════════════════════════════════

public enum MonitorFixtures {
    public static let laptop = SlotID("ноутбук")
    public static let left = SlotID("левая")
    public static let middle = SlotID("средняя")
    public static let right = SlotID("правая")

    /// 19.10.2026, 15:32 (UTC+7): сразу после того, как владелец сохранил раскладку.
    public static let referenceNow: Date = {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: "2026-10-19T08:32:00Z") ?? Date(timeIntervalSince1970: 1_792_398_720)
    }()

    /// Часовой пояс владельца (UTC+7): по нему листы показывают «15:32».
    public static let timeZone = TimeZone(secondsFromGMT: 7 * 3600) ?? .gmt

    public static func ago(_ seconds: TimeInterval) -> Date {
        referenceNow.addingTimeInterval(-seconds)
    }

    // MARK: Экраны

    public static let laptopBounds = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    public static let middleBounds = CGRect(x: 0, y: -1280, width: 2048, height: 1280)
    public static let leftBounds = CGRect(x: -2048, y: -1280, width: 2048, height: 1280)
    public static let rightBounds = CGRect(x: 2056, y: -1421, width: 2560, height: 1600)

    /// Четыре экрана владельца. `right` — как выглядит правая панель; остальные подключены и включены.
    public static func monitors(right presence: CanvasMonitor.Presence = .active) -> [CanvasMonitor] {
        [
            CanvasMonitor(slot: left, name: "TriFold-L", bounds: leftBounds, presence: .active),
            CanvasMonitor(slot: middle, name: "TriFold-M", bounds: middleBounds, presence: .active),
            CanvasMonitor(slot: laptop, name: "Встроенный дисплей", bounds: laptopBounds, presence: .active, isBuiltIn: true),
            CanvasMonitor(slot: right, name: "TriFold-R", bounds: rightBounds, presence: presence),
        ]
    }

    /// Полный набор, окон на холсте нет.
    public static var completeSet: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors())
    }

    /// Правой панели нет: пунктиром на её месте.
    public static var missingRight: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: nil)))
    }

    /// Правая панель DisplayLink собирается позже остальных: ждём её уже `seconds` секунд.
    public static func lateRight(waitingFor seconds: TimeInterval = 7) -> MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: ago(seconds))))
    }

    // MARK: Окна

    /// Девять окон, которые Accessibility видел 19.10: четыре на правой сеткой 2×2 (1280×785), два на средней,
    /// два на левой, одно на встроенном.
    public static func windowGhosts(rightState: WindowGhost.State = .inPlace) -> [WindowGhost] {
        let cellHeight = 785.0 / 1600.0
        // Идентификаторы пакетов — системные программы, которые есть на каждом Mac: листы получают настоящие значки.
        return [
            WindowGhost(id: "w1", slot: right, fraction: CGRect(x: 0, y: 0, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.messages),
            WindowGhost(id: "w2", slot: right, fraction: CGRect(x: 0.5, y: 0, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.messages),
            WindowGhost(id: "w3", slot: right, fraction: CGRect(x: 0, y: cellHeight, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.notes),
            WindowGhost(id: "w4", slot: right, fraction: CGRect(x: 0.5, y: cellHeight, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.mail),
            WindowGhost(id: "w5", slot: middle, fraction: CGRect(x: 0.05, y: 0.08, width: 0.62, height: 0.84), state: .inPlace, isPinned: true, bundleID: Apps.safari),
            WindowGhost(id: "w6", slot: middle, fraction: CGRect(x: 0.70, y: 0.08, width: 0.26, height: 0.5), state: .willMove, isPinned: true, bundleID: Apps.calendar),
            WindowGhost(id: "w7", slot: left, fraction: CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88), state: .inPlace, isPinned: true, bundleID: Apps.terminal),
            WindowGhost(id: "w8", slot: left, fraction: CGRect(x: 0.66, y: 0.06, width: 0.30, height: 0.6), state: .willMove, isPinned: true, bundleID: Apps.preview),
            WindowGhost(id: "w9", slot: laptop, fraction: CGRect(x: 0.12, y: 0.1, width: 0.7, height: 0.78), state: .inPlace, isPinned: true, bundleID: Apps.finder),
        ]
    }

    /// Идентификаторы пакетов системных программ для заготовок (значки берутся у системы).
    public enum Apps {
        public static let messages = "com.apple.MobileSMS"
        public static let notes = "com.apple.Notes"
        public static let mail = "com.apple.mail"
        public static let safari = "com.apple.Safari"
        public static let calendar = "com.apple.iCal"
        public static let terminal = "com.apple.Terminal"
        public static let preview = "com.apple.Preview"
        public static let finder = "com.apple.finder"
        public static let music = "com.apple.Music"
        public static let textEdit = "com.apple.TextEdit"
    }

    /// Приложения по экранам: что на нынешнем столе и что на других столах этого же экрана.
    public static func screenApps() -> [ScreenApps] {
        [
            ScreenApps(
                slot: left,
                here: [AppOnScreen(bundleID: Apps.terminal), AppOnScreen(bundleID: Apps.preview)],
                otherDesktops: [AppOnScreen(bundleID: Apps.textEdit, windows: 2)]),
            ScreenApps(
                slot: middle,
                here: [AppOnScreen(bundleID: Apps.safari), AppOnScreen(bundleID: Apps.calendar)],
                otherDesktops: [AppOnScreen(bundleID: Apps.safari, windows: 2), AppOnScreen(bundleID: Apps.music)]),
            ScreenApps(
                slot: right,
                here: [AppOnScreen(bundleID: Apps.messages, windows: 2), AppOnScreen(bundleID: Apps.notes), AppOnScreen(bundleID: Apps.mail)],
                otherDesktops: []),
            ScreenApps(slot: laptop, here: [AppOnScreen(bundleID: Apps.finder)], otherDesktops: []),
        ]
    }

    /// Полный набор и все девять призраков окон.
    public static var withWindows: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(), ghosts: windowGhosts(), apps: screenApps())
    }

    /// Правой нет, её четыре окна ждут на пунктирном экране.
    public static var missingRightWithWindows: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: nil)), ghosts: windowGhosts(rightState: .waiting))
    }

    // MARK: Профили

    /// Сохранённые профили: полный набор владельца (сейчас подключён), только ноутбук и без правой панели.
    public static func profiles() -> [DisplayProfileSummary] {
        [
            DisplayProfileSummary(
                id: "9f3ac01b27d4",
                screens: [
                    .init(slot: laptop, name: "Встроенный дисплей"),
                    .init(slot: left, name: "TriFold-L"),
                    .init(slot: middle, name: "TriFold-M"),
                    .init(slot: right, name: "TriFold-R"),
                ],
                savedAt: ago(120),
                isCurrent: true
            ),
            DisplayProfileSummary(
                id: "2be8d5a90c11",
                screens: [
                    .init(slot: laptop, name: "Встроенный дисплей"),
                    .init(slot: left, name: "TriFold-L"),
                    .init(slot: middle, name: "TriFold-M"),
                ],
                savedAt: ago(86_400 + 3_600 * 4),
                isCurrent: false
            ),
            DisplayProfileSummary(
                id: "c4417e6d9a03",
                screens: [.init(slot: laptop, name: "Встроенный дисплей")],
                savedAt: ago(86_400 * 2 + 3_600 * 7),
                isCurrent: false
            ),
        ]
    }

    public static func windowProfiles() -> [WindowProfileInfo] {
        [
            WindowProfileInfo(setID: "9f3ac01b27d4", pinnedCount: 9, pinnedAt: ago(60), lastGoodCount: 9, lastGoodAt: ago(45)),
            WindowProfileInfo(setID: "2be8d5a90c11", pinnedCount: 5, pinnedAt: ago(86_400 + 3_600 * 4), lastGoodCount: 6, lastGoodAt: ago(86_400 + 3_600 * 3)),
            WindowProfileInfo(setID: "c4417e6d9a03", pinnedCount: nil, pinnedAt: nil, lastGoodCount: 4, lastGoodAt: ago(86_400 * 2 + 3_600 * 7)),
        ]
    }

    // MARK: Состояния

    /// По одному примеру каждого состояния (для листов, меню-макетов и тестов «каждое состояние рисуется»).
    /// Ждём экраны — 3 из 4 уже 7 секунд (как в «Ждём экраны 3 из 4 · 7 с»).
    public static func allStatuses(now: Date = referenceNow) -> [(name: String, status: RestoreStatus)] {
        [
            ("needsPermission", .needsPermission(.notGranted)),
            ("needsPermission-earlier-build", .needsPermission(.grantedToEarlierBuild)),
            ("idle", .idle),
            ("settling", .settling),
            ("restoring", .restoring(done: 3, total: 9)),
            ("applied", .applied(at: now.addingTimeInterval(-90))),
            ("paused", .paused),
            ("layoutDiffers", .layoutDiffers(changes: 2)),
            ("incompleteSet", .incompleteSet(have: 3, want: 4)),
            ("assembling", .assembling(have: 3, want: 4, since: now.addingTimeInterval(-7))),
            ("partial", .partial(placed: 7, total: 9, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 1)])),
            ("noProfile", .noProfile),
            ("failed-storeCorrupt", .failed(.storeCorrupt)),
            ("failed-axUnresponsive", .failed(.axUnresponsive)),
            ("failed-displayLayer", .failed(.displayLayer(reason: "слой не подключён"))),
            ("failed-displayApply", .failed(.displayApplyFailed(reason: "macOS вернула свою раскладку"))),
            ("failed-windowLayer", .failed(.windowLayer(reason: "слой не подключён"))),
        ]
    }

    // MARK: Журнал

    /// Кусок журнала в духе замеров 19.10: пробуждение после гибернации, экраны собираются по очереди, пробный прогон,
    /// применение, окна, одна неудача. Времена — до `referenceNow`.
    public static func journalEvents() -> [LogEvent] {
        func event(_ minutes: Double, _ kind: String, _ fields: [String: LogValue] = [:]) -> LogEvent {
            LogEvent(kind, fields, at: referenceNow.addingTimeInterval(-minutes * 60))
        }
        return [
            event(79, "power.wake"),
            event(79, "power.screens.wake"),
            event(78.9, "display.reconfig", ["flags": "add", "display": 2, "n": 1]),
            event(78.8, "display.reconfig", ["flags": "add,enabled", "display": 4, "n": 2]),
            event(78.7, "display.set", ["reason": "poll", "count": 2, "active": 2]),
            event(78.6, "coordinator.collecting", ["disturbances": 0, "wake": true]),
            event(78.4, "display.set", [
                "reason": "poll", "count": 4, "active": 4,
                "keys": "TriFold-L|0|2|-2048,-1280,2048x1280@60;TriFold-M|0|4|0,-1280,2048x1280@60;builtin|0|1|0,0,2056x1329@120;TriFold-R|0|10|2056,-1421,2560x1600@60",
            ]),
            event(78.2, "apply.start", ["attempt": 1, "option": "permanently", "moves": 2]),
            event(78.1, "apply.committed", ["attempt": 1]),
            event(78.0, "coordinator.verified", ["kind": "applied", "epoch": 1, "changed": 2]),
            event(77.9, "window.epoch", ["epoch": 1, "complete": true, "slots": 4]),
            event(77.5, "window.restore", ["origin": "verified", "planned": 9, "moved": 7, "pending": 2]),
            event(12, "apply.retry", ["entries": 1, "missing": 0]),
            event(11.9, "apply.failed", ["failure": "cg", "step": "origin:правая", "code": 1001, "attempt": 2]),
            event(6, "write_check.start", ["kind": "nudge", "screens": "правая", "dy": 24, "hold_s": 20]),
            event(5.6, "write_check.done", ["outcome": "lost_during_hold", "ids_changed": false, "elapsed_ms": 24_800]),
            event(2, "window.capture", ["windows": 9, "records": 9, "moved": 1]),
        ]
    }

    // MARK: Разница раскладки

    /// Левая и средняя поменялись местами (так macOS их и ставит после пробуждения): что вернёт «Применить сейчас».
    public static var swappedDiff: LayoutDiff {
        LayoutDiff(changes: [
            .init(slot: left, name: "TriFold-L", kind: .move(from: CGPoint(x: 8, y: -1280), to: CGPoint(x: -2048, y: -1280))),
            .init(slot: middle, name: "TriFold-M", kind: .move(from: CGPoint(x: -2040, y: -1280), to: CGPoint(x: 0, y: -1280))),
        ], persistence: .permanent)
    }
}
