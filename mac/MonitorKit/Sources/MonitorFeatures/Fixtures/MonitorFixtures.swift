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

    /// Четыре экрана владельца. `right` — как выглядит правая панель; остальные подключены и включены. Левая (USB-C), средняя (HDMI)
    /// и встроенный — напрямую, правая — через DisplayLink (по USB-C, драйвер от производителя адаптера).
    public static func monitors(right presence: CanvasMonitor.Presence = .active) -> [CanvasMonitor] {
        [
            CanvasMonitor(slot: left, name: "TriFold-L", bounds: leftBounds, presence: .active, link: .direct),
            CanvasMonitor(slot: middle, name: "TriFold-M", bounds: middleBounds, presence: .active, link: .direct),
            CanvasMonitor(slot: laptop, name: "Экран ноутбука", bounds: laptopBounds, presence: .active, isBuiltIn: true, link: .direct),
            CanvasMonitor(slot: right, name: "TriFold-R", bounds: rightBounds, presence: presence, link: .displayLink),
        ]
    }

    /// DisplayLink Manager установлен, запущен, адаптер подключён (как у владельца 21.10.2026).
    public static let displayLinkOn = DisplayLinkState(installed: true, running: true, adapterConnected: true)
    /// Владелец вышел из DisplayLink Manager: адаптер подключён, а правой панели нет.
    public static let displayLinkOff = DisplayLinkState(installed: true, running: false, adapterConnected: true)

    /// Полный набор, окон на холсте нет.
    public static var completeSet: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(), displayLink: displayLinkOn)
    }

    /// Правой панели нет: погасший корпус на её месте.
    public static var missingRight: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: nil)), displayLink: displayLinkOn)
    }

    /// Правая панель DisplayLink собирается позже остальных: ждём её уже `seconds` секунд.
    public static func lateRight(waitingFor seconds: TimeInterval = 7) -> MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: ago(seconds))), displayLink: displayLinkOn)
    }

    /// DisplayLink Manager выключен: правой панели нет, ждём её уже `seconds` секунд.
    public static func rightWithDisplayLinkOff(waitingFor seconds: TimeInterval = 7) -> MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: ago(seconds))), displayLink: displayLinkOff)
    }

    /// После перезагрузки 24.10.2026: средняя по HDMI прислала macOS запасной паспорт без имени — система показывает её безымянным
    /// «Монитором» 1920×1080 над ноутбуком, а TriFold-M ждём погасшим корпусом. Её сохранённое место занято безымянным, и корпус стоит рядом,
    /// как его ставит мост (`AbsentMonitorLayout`), а не под ним.
    public static func middleNotRecognized(waitingFor seconds: TimeInterval = 7) -> MonitorsCanvasModel {
        var screens = monitors()
        screens[1].presence = .ghost(waitingSince: ago(seconds))
        screens.append(CanvasMonitor(
            slot: SlotID("монитор"), name: "Монитор", bounds: CGRect(x: 68, y: -1080, width: 1920, height: 1080), presence: .active,
            link: .direct, nameless: true))
        return MonitorsCanvasModel(monitors: placedAway(screens), displayLink: displayLinkOn)
    }

    /// Места отсутствующих и выключенных — как их расставляет мост: сохранённая раскладка заготовок совпадает с `monitors()`, общие
    /// мониторы — подключённые с прежними границами (сдвиг — по тем, кого macOS не двигала), место под плиткой выталкивается рядом.
    static func placedAway(_ screens: [CanvasMonitor]) -> [CanvasMonitor] {
        let saved = Dictionary(uniqueKeysWithValues: monitors().map { ($0.slot, $0.bounds) })
        let live = screens.filter { $0.presence == .active }
        let anchors = live.compactMap { monitor in saved[monitor.slot].map { (saved: $0, live: monitor.bounds) } }
        let away = screens.filter { $0.presence != .active }.map { (id: $0.slot, saved: $0.bounds) }
        let placed = AbsentMonitorLayout.place(away, live: live.map(\.bounds), anchors: anchors)
        return screens.map { monitor in
            var copy = monitor
            if monitor.presence != .active, let rect = placed[monitor.slot] { copy.bounds = rect }
            return copy
        }
    }

    /// Место второго входа средней на холсте (предложено по имени: «средняя» занята настоящей).
    public static let middleDuplicate = SlotID("средняя 2")

    /// Новый тройной монитор владельца (замер 07.11.2026): левая, средняя и правая 2560×1440 над ноутбуком (правая — через DisplayLink);
    /// второй вход средней через DisplayLink («TriFold-M», 1280×720) — невидимый, слева сверху, касается левой только углом. Владелец о нём
    /// ещё не решил: плитка помечена `duplicateOf: средняя`.
    public static var duplicateSet: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: [
            CanvasMonitor(
                slot: middleDuplicate, name: "TriFold-M", bounds: CGRect(x: -4152, y: -2160, width: 1280, height: 720), presence: .active,
                link: .displayLink, duplicateOf: middle),
            CanvasMonitor(slot: left, name: "TriFold-L", bounds: CGRect(x: -2872, y: -1440, width: 2560, height: 1440), presence: .active, link: .direct),
            CanvasMonitor(slot: middle, name: "TriFold-M", bounds: CGRect(x: -312, y: -1440, width: 2560, height: 1440), presence: .active, link: .direct),
            CanvasMonitor(slot: laptop, name: "Экран ноутбука", bounds: laptopBounds, presence: .active, isBuiltIn: true, link: .direct),
            CanvasMonitor(slot: right, name: "TriFold-R", bounds: CGRect(x: 2248, y: -1440, width: 2560, height: 1440), presence: .active, link: .displayLink),
        ], displayLink: displayLinkOn)
    }

    // MARK: Окна

    /// Девять окон, которые Accessibility видел 19.10: четыре на правой сеткой 2×2 (1280×785), два на средней,
    /// два на левой, одно на встроенном.
    public static func windowGhosts(rightState: WindowGhost.State = .inPlace) -> [WindowGhost] {
        let cellHeight = 785.0 / 1600.0
        // Идентификаторы пакетов — системные программы, которые есть на каждом Mac: листы получают настоящие значки.
        return [
            WindowGhost(id: "w1", slot: right, fraction: CGRect(x: 0, y: 0, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.messages, desktopID: Desks.right1),
            WindowGhost(id: "w2", slot: right, fraction: CGRect(x: 0.5, y: 0, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.messages, desktopID: Desks.right1),
            WindowGhost(id: "w3", slot: right, fraction: CGRect(x: 0, y: cellHeight, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.notes, desktopID: Desks.right1),
            WindowGhost(id: "w4", slot: right, fraction: CGRect(x: 0.5, y: cellHeight, width: 0.5, height: cellHeight), state: rightState, isPinned: true, bundleID: Apps.mail, desktopID: Desks.right1),
            WindowGhost(id: "w5", slot: middle, fraction: CGRect(x: 0.05, y: 0.08, width: 0.62, height: 0.84), state: .inPlace, isPinned: true, bundleID: Apps.safari, desktopID: Desks.middle1),
            WindowGhost(id: "w6", slot: middle, fraction: CGRect(x: 0.70, y: 0.08, width: 0.26, height: 0.5), state: .willMove, isPinned: true, bundleID: Apps.calendar, desktopID: Desks.middle1),
            WindowGhost(id: "w7", slot: left, fraction: CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88), state: .inPlace, isPinned: true, bundleID: Apps.terminal, desktopID: Desks.left1),
            WindowGhost(id: "w8", slot: left, fraction: CGRect(x: 0.66, y: 0.06, width: 0.30, height: 0.6), state: .willMove, isPinned: true, bundleID: Apps.preview, desktopID: Desks.left1),
            WindowGhost(id: "w9", slot: laptop, fraction: CGRect(x: 0.12, y: 0.1, width: 0.7, height: 0.78), state: .inPlace, isPinned: true, bundleID: Apps.finder, desktopID: Desks.laptop1),
        ]
    }

    /// Идентификаторы пакетов программ для заготовок (значки и имена берутся у системы): системные есть на каждом Mac, остальные —
    /// программы владельца (настоящие идентификаторы: Telegram, WhatsApp, Zalo, Figma, Chrome у него стоят, Slack — известный).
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
        public static let telegram = "ru.keepcoder.Telegram"
        public static let whatsApp = "net.whatsapp.WhatsApp"
        public static let zalo = "com.vng.zalo"
        public static let slack = "com.tinyspeck.slackmacgap"
        public static let figma = "com.figma.Desktop"
        public static let chrome = "com.google.Chrome"
    }

    /// Имена программ заготовок, как их показывает Finder на русском (для `FixtureAppIcons`): «Почта», а не идентификатор.
    public static let appNames: [String: String] = [
        Apps.messages: "Сообщения", Apps.notes: "Заметки", Apps.mail: "Почта", Apps.safari: "Safari", Apps.calendar: "Календарь",
        Apps.terminal: "Терминал", Apps.preview: "Просмотр", Apps.finder: "Finder", Apps.music: "Музыка", Apps.textEdit: "TextEdit",
        Apps.telegram: "Telegram", Apps.whatsApp: "WhatsApp", Apps.zalo: "Zalo", Apps.slack: "Slack", Apps.figma: "Figma",
        Apps.chrome: "Google Chrome",
    ]

    /// Непрозрачные номера рабочих столов заготовок (как номера столов системы: ни имён, ни заголовков).
    public enum Desks {
        public static let left1 = "101"
        public static let left2 = "102"
        public static let middle1 = "201"
        public static let middle2 = "202"
        public static let middle3 = "203"
        public static let right1 = "301"
        public static let right2 = "302"
        public static let laptop1 = "401"
        public static let laptop2 = "402"
        public static let laptop3 = "403"
        public static let laptopFullScreen = "404"
    }

    /// Рамка в общих точках по долям экрана.
    static func frame(_ bounds: CGRect, _ fraction: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + fraction.minX * bounds.width, y: bounds.minY + fraction.minY * bounds.height,
            width: fraction.width * bounds.width, height: fraction.height * bounds.height
        )
    }

    /// Рабочие столы владельца, как их видит система: у каждой панели свои столы, у встроенного — четыре (третий пуст,
    /// четвёртый — программа во весь экран). Открыты первые. Два окна стоят не на своих местах (Календарь на средней,
    /// Просмотр на левой) — их записи (`w6`, `w8`) хотят их в другом месте.
    public static func desks(source: DesktopsSource = .exact) -> DesksSnapshot {
        let cellHeight = 785.0 / 1600.0
        let screens = [
            ScreenDesktops(slot: left, desktops: [
                DesktopOnScreen(id: Desks.left1, kind: .regular(number: 1), isCurrent: true,
                                apps: [AppOnScreen(bundleID: Apps.terminal), AppOnScreen(bundleID: Apps.preview)]),
                DesktopOnScreen(id: Desks.left2, kind: .regular(number: 2), isCurrent: false,
                                apps: [AppOnScreen(bundleID: Apps.textEdit, windows: 2)]),
            ]),
            ScreenDesktops(slot: middle, desktops: [
                DesktopOnScreen(id: Desks.middle1, kind: .regular(number: 1), isCurrent: true,
                                apps: [AppOnScreen(bundleID: Apps.safari), AppOnScreen(bundleID: Apps.calendar)]),
                DesktopOnScreen(id: Desks.middle2, kind: .regular(number: 2), isCurrent: false,
                                apps: [AppOnScreen(bundleID: Apps.safari, windows: 2)]),
                DesktopOnScreen(id: Desks.middle3, kind: .regular(number: 3), isCurrent: false,
                                apps: [AppOnScreen(bundleID: Apps.music)]),
            ]),
            ScreenDesktops(slot: right, desktops: [
                DesktopOnScreen(id: Desks.right1, kind: .regular(number: 1), isCurrent: true, apps: [
                    AppOnScreen(bundleID: Apps.messages, windows: 2), AppOnScreen(bundleID: Apps.notes), AppOnScreen(bundleID: Apps.mail),
                ]),
                DesktopOnScreen(id: Desks.right2, kind: .regular(number: 2), isCurrent: false),
            ]),
            ScreenDesktops(slot: laptop, desktops: [
                DesktopOnScreen(id: Desks.laptop1, kind: .regular(number: 1), isCurrent: true, apps: [AppOnScreen(bundleID: Apps.finder)]),
                DesktopOnScreen(id: Desks.laptop2, kind: .regular(number: 2), isCurrent: false, apps: [AppOnScreen(bundleID: Apps.notes)]),
                DesktopOnScreen(id: Desks.laptop3, kind: .regular(number: 3), isCurrent: false),
                DesktopOnScreen(id: Desks.laptopFullScreen, kind: .fullScreen, isCurrent: false, apps: [AppOnScreen(bundleID: Apps.safari)]),
            ]),
        ]
        let windows = [
            // Левая, стол 1: Терминал на месте, Просмотр сдвинут (запись w8 хочет его правее и выше).
            DeskWindow(id: "9007", slot: left, frame: frame(leftBounds, CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88)),
                       desktopID: Desks.left1, bundleID: Apps.terminal, order: 1),
            DeskWindow(id: "9008", slot: left, frame: frame(leftBounds, CGRect(x: 0.56, y: 0.30, width: 0.30, height: 0.6)),
                       desktopID: Desks.left1, bundleID: Apps.preview, order: 0, misplacedGhostID: "w8"),
            // Левая, стол 2: два окна TextEdit.
            DeskWindow(id: "9011", slot: left, frame: frame(leftBounds, CGRect(x: 0.08, y: 0.1, width: 0.42, height: 0.7)),
                       desktopID: Desks.left2, bundleID: Apps.textEdit, order: 1),
            DeskWindow(id: "9012", slot: left, frame: frame(leftBounds, CGRect(x: 0.52, y: 0.14, width: 0.42, height: 0.7)),
                       desktopID: Desks.left2, bundleID: Apps.textEdit, order: 0),
            // Средняя, стол 1: Safari на месте, Календарь не там (запись w6 хочет его справа сверху).
            DeskWindow(id: "9005", slot: middle, frame: frame(middleBounds, CGRect(x: 0.05, y: 0.08, width: 0.62, height: 0.84)),
                       desktopID: Desks.middle1, bundleID: Apps.safari, order: 1),
            DeskWindow(id: "9006", slot: middle, frame: frame(middleBounds, CGRect(x: 0.52, y: 0.42, width: 0.26, height: 0.5)),
                       desktopID: Desks.middle1, bundleID: Apps.calendar, order: 0, misplacedGhostID: "w6"),
            // Средняя, столы 2 и 3.
            DeskWindow(id: "9021", slot: middle, frame: frame(middleBounds, CGRect(x: 0.04, y: 0.05, width: 0.46, height: 0.9)),
                       desktopID: Desks.middle2, bundleID: Apps.safari, order: 1),
            DeskWindow(id: "9022", slot: middle, frame: frame(middleBounds, CGRect(x: 0.5, y: 0.05, width: 0.46, height: 0.9)),
                       desktopID: Desks.middle2, bundleID: Apps.safari, order: 0),
            DeskWindow(id: "9031", slot: middle, frame: frame(middleBounds, CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7)),
                       desktopID: Desks.middle3, bundleID: Apps.music, order: 0),
            // Правая, стол 1: сетка 2×2.
            DeskWindow(id: "9001", slot: right, frame: frame(rightBounds, CGRect(x: 0, y: 0, width: 0.5, height: cellHeight)),
                       desktopID: Desks.right1, bundleID: Apps.messages, order: 0),
            DeskWindow(id: "9002", slot: right, frame: frame(rightBounds, CGRect(x: 0.5, y: 0, width: 0.5, height: cellHeight)),
                       desktopID: Desks.right1, bundleID: Apps.messages, order: 1),
            DeskWindow(id: "9003", slot: right, frame: frame(rightBounds, CGRect(x: 0, y: cellHeight, width: 0.5, height: cellHeight)),
                       desktopID: Desks.right1, bundleID: Apps.notes, order: 2),
            DeskWindow(id: "9004", slot: right, frame: frame(rightBounds, CGRect(x: 0.5, y: cellHeight, width: 0.5, height: cellHeight)),
                       desktopID: Desks.right1, bundleID: Apps.mail, order: 3),
            // Встроенный: Finder на столе 1, Заметки на столе 2, Safari во весь экран.
            DeskWindow(id: "9009", slot: laptop, frame: frame(laptopBounds, CGRect(x: 0.12, y: 0.1, width: 0.7, height: 0.78)),
                       desktopID: Desks.laptop1, bundleID: Apps.finder, order: 0),
            DeskWindow(id: "9041", slot: laptop, frame: frame(laptopBounds, CGRect(x: 0.18, y: 0.12, width: 0.5, height: 0.7)),
                       desktopID: Desks.laptop2, bundleID: Apps.notes, order: 0),
            DeskWindow(id: "9051", slot: laptop, frame: laptopBounds,
                       desktopID: Desks.laptopFullScreen, bundleID: Apps.safari, order: 0),
        ]
        return DesksSnapshot(source: source, screens: screens, windows: windows)
    }

    /// Полный набор и все девять призраков окон.
    public static var withWindows: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(), ghosts: windowGhosts(), desks: desks(), displayLink: displayLinkOn)
    }

    /// Правой нет, её четыре окна ждут на погасшем экране.
    public static var missingRightWithWindows: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: monitors(right: .ghost(waitingSince: nil)), ghosts: windowGhosts(rightState: .waiting), displayLink: displayLinkOn)
    }

    // MARK: Мониторов нет на месте (07.11.2026)

    /// Ноутбук без панелей (в дороге): левая, средняя и правая — погасшие, на своих местах, их окна ждут (у левой и средней по два, у
    /// правой четыре), столы — только у ноутбука. Адаптера DisplayLink нет; `displayLinkOff` — DisplayLink Manager к тому же выключен:
    /// у правой (через DisplayLink) карточка говорит «Выключен DisplayLink Manager».
    public static func missingThree(displayLinkOff: Bool = false) -> MonitorsCanvasModel {
        var screens = monitors()
        for index in screens.indices where !screens[index].isBuiltIn {
            screens[index].presence = .ghost(waitingSince: nil)
        }
        let ghosts = windowGhosts().map { ghost -> WindowGhost in
            var copy = ghost
            if copy.slot != laptop { copy.state = .waiting }
            return copy
        }
        var desks = desks()
        desks.screens = desks.screens.filter { $0.slot == laptop }
        desks.windows = desks.windows.filter { $0.slot == laptop }
        return MonitorsCanvasModel(
            monitors: placedAway(screens), ghosts: ghosts, desks: desks,
            displayLink: DisplayLinkState(installed: true, running: !displayLinkOff, adapterConnected: false))
    }

    /// После сна macOS поставила левую на место средней, а средняя ещё не пришла (её ждут 7 с): сохранённое место средней занято левой, и
    /// погасший корпус средней стоит рядом (вытолкнут из-под плитки), как его ставит мост. Окна левой — на её новом месте.
    public static var ghostShifted: MonitorsCanvasModel {
        var screens = monitors()
        screens[0].bounds.origin = middleBounds.origin
        screens[1].presence = .ghost(waitingSince: ago(7))
        let shift = middleBounds.minX - leftBounds.minX
        var desks = desks()
        desks.screens = desks.screens.filter { $0.slot != middle }
        desks.windows = desks.windows.compactMap { window -> DeskWindow? in
            guard window.slot != middle else { return nil }
            var copy = window
            if copy.slot == left { copy.frame = copy.frame.offsetBy(dx: shift, dy: 0) }
            return copy
        }
        let ghosts = windowGhosts().map { ghost -> WindowGhost in
            var copy = ghost
            if copy.slot == middle { copy.state = .waiting }
            return copy
        }
        return MonitorsCanvasModel(monitors: placedAway(screens), ghosts: ghosts, desks: desks, displayLink: displayLinkOn)
    }

    // MARK: Профили

    /// Мониторы полного набора владельца, как их запомнил слой экранов (места и разрешения — те же, что у `monitors()`). Слой экранов
    /// отдаёт ноутбук первым.
    public static func savedScreens() -> [DisplayProfileSummary.Screen] {
        [
            .init(slot: laptop, name: "Экран ноутбука", frame: laptopBounds, isBuiltIn: true),
            .init(slot: left, name: "TriFold-L", frame: leftBounds),
            .init(slot: middle, name: "TriFold-M", frame: middleBounds),
            .init(slot: right, name: "TriFold-R", frame: rightBounds),
        ]
    }

    /// Сохранённые профили: полный набор владельца (сейчас подключён), только ноутбук и без правой панели. Меньшие наборы на полном
    /// тоже «подходят» (все их экраны подключены) — так отвечает и настоящий мост; подключён сейчас — полный (его отмечает слой окон).
    public static func profiles() -> [DisplayProfileSummary] {
        let full = savedScreens()
        return [
            DisplayProfileSummary(id: "9f3ac01b27d4", screens: full, savedAt: ago(120), isCurrent: true),
            DisplayProfileSummary(id: "2be8d5a90c11", screens: Array(full.prefix(3)), savedAt: ago(86_400 + 3_600 * 4), isCurrent: true),
            DisplayProfileSummary(id: "c4417e6d9a03", screens: [full[0]], savedAt: ago(86_400 * 2 + 3_600 * 7), isCurrent: true),
        ]
    }

    /// Высота клетки сетки 2×2 на правой (окна 1280×785 на 2560×1600).
    static let rightCell = 785.0 / 1600.0

    /// Окно профиля по месту и долям экрана; номер — `<префикс>-<n>`.
    static func window(
        _ prefix: String, _ index: Int, _ slot: SlotID, _ fraction: CGRect, _ bundleID: String, desktop: String?,
        fullScreen: Bool = false, minimized: Bool = false
    ) -> ArrangementWindow {
        ArrangementWindow(
            id: "\(prefix)-\(index)", slot: slot, fraction: fraction, bundleID: bundleID, isFullScreen: fullScreen, isMinimized: minimized,
            desktopID: desktop)
    }

    /// «Работа»: 9 окон на четырёх мониторах и четырёх столах (как в макете владельца) — слева Slack и Chrome, посередине Safari и Почта,
    /// на правой сеткой 2×2 два окна Telegram, WhatsApp и Zalo, на ноутбуке Figma.
    public static func workWindows(prefix: String = "work") -> [ArrangementWindow] {
        let cell = rightCell
        return [
            window(prefix, 1, left, CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88), Apps.slack, desktop: Desks.left1),
            window(prefix, 2, left, CGRect(x: 0.66, y: 0.06, width: 0.30, height: 0.6), Apps.chrome, desktop: Desks.left1),
            window(prefix, 3, middle, CGRect(x: 0.05, y: 0.08, width: 0.62, height: 0.84), Apps.safari, desktop: Desks.middle1),
            window(prefix, 4, middle, CGRect(x: 0.70, y: 0.08, width: 0.26, height: 0.5), Apps.mail, desktop: Desks.middle1),
            window(prefix, 5, right, CGRect(x: 0, y: 0, width: 0.5, height: cell), Apps.telegram, desktop: Desks.right1),
            window(prefix, 6, right, CGRect(x: 0.5, y: 0, width: 0.5, height: cell), Apps.telegram, desktop: Desks.right1),
            window(prefix, 7, right, CGRect(x: 0, y: cell, width: 0.5, height: cell), Apps.whatsApp, desktop: Desks.right1),
            window(prefix, 8, right, CGRect(x: 0.5, y: cell, width: 0.5, height: cell), Apps.zalo, desktop: Desks.right1),
            window(prefix, 9, laptop, CGRect(x: 0.12, y: 0.1, width: 0.7, height: 0.78), Apps.figma, desktop: Desks.laptop1),
        ]
    }

    /// «Монтаж»: 6 окон на двух столах — на средней Figma, Chrome и Telegram, на правой Safari, Finder и свёрнутый WhatsApp (на картинке
    /// его нет).
    public static func editWindows(prefix: String = "edit") -> [ArrangementWindow] {
        [
            window(prefix, 1, middle, CGRect(x: 0.04, y: 0.05, width: 0.62, height: 0.9), Apps.figma, desktop: Desks.middle2),
            window(prefix, 2, middle, CGRect(x: 0.68, y: 0.05, width: 0.28, height: 0.6), Apps.chrome, desktop: Desks.middle2),
            window(prefix, 3, middle, CGRect(x: 0.68, y: 0.68, width: 0.28, height: 0.27), Apps.telegram, desktop: Desks.middle2),
            window(prefix, 4, right, CGRect(x: 0.05, y: 0.05, width: 0.6, height: 0.85), Apps.safari, desktop: Desks.right2),
            window(prefix, 5, right, CGRect(x: 0.68, y: 0.05, width: 0.28, height: 0.4), Apps.finder, desktop: Desks.right2),
            window(prefix, 6, right, CGRect(x: 0.68, y: 0.5, width: 0.28, height: 0.4), Apps.whatsApp, desktop: Desks.right2, minimized: true),
        ]
    }

    /// «Вечер»: 3 окна — Safari во весь экран на ноутбуке (на картинке — весь экран), Telegram на правой, Музыка на средней.
    public static func eveningWindows(prefix: String = "evening") -> [ArrangementWindow] {
        [
            window(prefix, 1, laptop, CGRect(x: 0, y: 0, width: 1, height: 1), Apps.safari, desktop: nil, fullScreen: true),
            window(prefix, 2, right, CGRect(x: 0.1, y: 0.1, width: 0.5, height: rightCell), Apps.telegram, desktop: Desks.right1),
            window(prefix, 3, middle, CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7), Apps.music, desktop: Desks.middle1),
        ]
    }

    /// `count` окон для заготовок, где важно только число: программы и места по кругу (каждое окно — своё место на своём мониторе).
    public static func sampleWindows(_ count: Int, prefix: String) -> [ArrangementWindow] {
        let places = workWindows(prefix: prefix) + editWindows(prefix: prefix).filter { !$0.isMinimized }
        return (0..<count).map { index in
            var copy = places[index % places.count]
            copy.id = "\(prefix)-\(index + 1)"
            return copy
        }
    }

    /// Две расстановки полного набора: «Работа» выбрана, «Монтаж» — запасная.
    public static func arrangements() -> [ArrangementInfo] {
        [
            ArrangementInfo(id: "arr-work", name: "Работа", windows: workWindows(), desktops: 4, savedAt: ago(60), isActive: true),
            ArrangementInfo(id: "arr-edit", name: "Монтаж", windows: editWindows(), desktops: 2, savedAt: ago(86_400 + 3_600 * 2)),
        ]
    }

    /// «Работа» ровно из тех окон, что на макете заготовок (`desks()`): карточка — уменьшенный макет, и снимок стола, улетевший в неё после
    /// «Запомнить», ложится на такую же картинку. Для картинок страницы проекта и раскадровки движения.
    public static func stageWindows() -> [ArrangementWindow] {
        windowGhosts().map {
            ArrangementWindow(id: "stage-\($0.id)", slot: $0.slot, fraction: $0.fraction, bundleID: $0.bundleID, desktopID: $0.desktopID)
        }
    }

    /// Три профиля полного набора; «Работа» — из окон макета (`stageWindows`).
    public static func stageWindowProfiles() -> [WindowProfileInfo] {
        var infos = threeProfileWindowProfiles()
        infos[0].arrangements[0].windows = stageWindows()
        return infos
    }

    /// Три профиля полного набора, как в макете владельца (09.11.2026): «Работа» (выбран), «Вечер», «Монтаж».
    public static func threeArrangements() -> [ArrangementInfo] {
        [
            ArrangementInfo(id: "arr-work", name: "Работа", windows: workWindows(), desktops: 4, savedAt: ago(60), isActive: true),
            ArrangementInfo(id: "arr-evening", name: "Вечер", windows: eveningWindows(), desktops: 2, savedAt: ago(3_600 * 5)),
            ArrangementInfo(id: "arr-edit", name: "Монтаж", windows: editWindows(), desktops: 2, savedAt: ago(86_400 + 3_600 * 2)),
        ]
    }

    /// Окна по наборам, у подключённого — три профиля (`threeArrangements`).
    public static func threeProfileWindowProfiles() -> [WindowProfileInfo] {
        var infos = windowProfiles()
        infos[0].arrangements = threeArrangements()
        return infos
    }

    /// Пять окон, которые «Вернуть» не поставил (как в макете владельца): Telegram и Zalo закрыты, Safari — на рабочем столе 2, Figma — на
    /// столе 3, окна Почты нет.
    public static func fiveMissing() -> [MissingWindow] {
        [
            MissingWindow(id: "m1", bundleID: Apps.telegram, kind: .appNotRunning),
            MissingWindow(id: "m2", bundleID: Apps.zalo, kind: .appNotRunning),
            MissingWindow(id: "m3", bundleID: Apps.safari, kind: .otherSpace, desktop: 2),
            MissingWindow(id: "m4", bundleID: Apps.figma, kind: .otherSpace, desktop: 3),
            MissingWindow(id: "m5", bundleID: Apps.mail, kind: .windowNotFound),
        ]
    }

    /// Разрешения экранов, как их отдаёт система владельца (замер 21.10.2026, сокращённо): сейчас у панелей TriFold-L/M — 2048×1280,
    /// у правой — 2560×1600, у встроенного — чёткий 2056×1329; «по умолчанию» у системы — чёткий 1280×800 у панелей и чёткий
    /// 1728×1117 у встроенного.
    public static func modeOptions() -> [SlotID: [DisplayModeOption]] {
        func panel(_ prefix: String) -> [DisplayModeOption] {
            [
                DisplayModeOption(id: "\(prefix)-2560", width: 2560, height: 1600, hz: 60),
                DisplayModeOption(id: "\(prefix)-2048", width: 2048, height: 1280, hz: 60, isCurrent: true),
                DisplayModeOption(id: "\(prefix)-1920", width: 1920, height: 1200, hz: 60),
                DisplayModeOption(id: "\(prefix)-1920x1080", width: 1920, height: 1080, hz: 60),
                DisplayModeOption(id: "\(prefix)-1600", width: 1600, height: 1000, hz: 60),
                DisplayModeOption(id: "\(prefix)-1280r", width: 1280, height: 800, isHiDPI: true, hz: 60, isDefault: true),
                DisplayModeOption(id: "\(prefix)-1024r", width: 1024, height: 640, isHiDPI: true, hz: 60),
            ]
        }
        return [
            left: panel("L"),
            middle: panel("M"),
            right: [
                DisplayModeOption(id: "R-2560", width: 2560, height: 1600, hz: 60, isCurrent: true),
                DisplayModeOption(id: "R-2560x1440", width: 2560, height: 1440, hz: 60),
                DisplayModeOption(id: "R-1920", width: 1920, height: 1200, hz: 60),
                DisplayModeOption(id: "R-1280r", width: 1280, height: 800, isHiDPI: true, hz: 60, isDefault: true),
            ],
            laptop: [
                DisplayModeOption(id: "B-3456", width: 3456, height: 2234, hz: 120),
                DisplayModeOption(id: "B-2056r", width: 2056, height: 1329, isHiDPI: true, hz: 120, isCurrent: true),
                DisplayModeOption(id: "B-1728r", width: 1728, height: 1117, isHiDPI: true, hz: 120, isDefault: true),
                DisplayModeOption(id: "B-1496r", width: 1496, height: 967, isHiDPI: true, hz: 120),
                DisplayModeOption(id: "B-1312r", width: 1312, height: 848, isHiDPI: true, hz: 120),
            ],
        ]
    }

    public static func windowProfiles() -> [WindowProfileInfo] {
        [
            WindowProfileInfo(
                setID: "9f3ac01b27d4", pinnedCount: 9, pinnedAt: ago(60), lastGoodCount: 9, lastGoodAt: ago(45), pinnedDesktops: 4,
                arrangements: arrangements(), isCurrent: true, slots: [left, laptop, right, middle]),
            WindowProfileInfo(setID: "2be8d5a90c11", pinnedCount: 5, pinnedAt: ago(86_400 + 3_600 * 4), lastGoodCount: 6, lastGoodAt: ago(86_400 + 3_600 * 3)),
            WindowProfileInfo(setID: "c4417e6d9a03", pinnedCount: nil, pinnedAt: nil, lastGoodCount: 4, lastGoodAt: ago(86_400 * 2 + 3_600 * 7)),
        ]
    }

    // MARK: Новые мониторы вместо прежних (07.11.2026)

    /// Отпечаток прежнего набора владельца (ноутбук и прежние панели) — тот же, что у полного набора в `profiles()`.
    public static let oldSetID = "9f3ac01b27d4"
    /// Отпечаток нового набора: ноутбук и новый тройной монитор (те же имена панелей, другой производитель).
    public static let newSetID = "7d1e5f0a3b88"

    /// Новый тройной монитор, второй вход средней уже спрятан («Спрятать»): левая, средняя и правая 2560×1440 над ноутбуком, места —
    /// прежние («левая / средняя / правая»).
    public static var replacedSet: MonitorsCanvasModel {
        MonitorsCanvasModel(monitors: [
            CanvasMonitor(slot: left, name: "TriFold-L", bounds: CGRect(x: -2872, y: -1440, width: 2560, height: 1440), presence: .active, link: .direct),
            CanvasMonitor(
                slot: middle, name: "TriFold-M", bounds: CGRect(x: -312, y: -1440, width: 2560, height: 1440), presence: .active, link: .direct,
                hiddenDuplicate: true),
            CanvasMonitor(slot: laptop, name: "Экран ноутбука", bounds: laptopBounds, presence: .active, isBuiltIn: true, link: .direct),
            CanvasMonitor(slot: right, name: "TriFold-R", bounds: CGRect(x: 2248, y: -1440, width: 2560, height: 1440), presence: .active, link: .displayLink),
        ], displayLink: displayLinkOn)
    }

    /// Мониторы нового набора ещё не запомнены («Мониторы ещё не запомнены»): набор не подтверждён.
    public static let replacedSetDisplay = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)

    /// Слой окон при новых мониторах: набор не подтверждён, окон для него нет.
    public static let replacedSetWindowState = WindowLayerState(
        status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false)

    /// Сохранённые наборы при новых мониторах: прежний (его панелей нет — не подходит) и «только ноутбук» (подходит: ноутбук подключён).
    public static func replacedSetProfiles() -> [DisplayProfileSummary] {
        let all = profiles()
        return [
            DisplayProfileSummary(id: oldSetID, screens: all[0].screens, savedAt: all[0].savedAt, isCurrent: false),
            DisplayProfileSummary(id: all[2].id, screens: all[2].screens, savedAt: all[2].savedAt, isCurrent: true),
        ]
    }

    /// Мониторы нового набора, как их запомнит слой экранов: ноутбук и новый тройной (те же имена панелей, 2560×1440 — места `replacedSet`).
    public static func newTripleScreens() -> [DisplayProfileSummary.Screen] {
        let bounds = Dictionary(uniqueKeysWithValues: replacedSet.monitors.map { ($0.slot, $0.bounds) })
        return savedScreens().map { screen in
            var copy = screen
            copy.frame = bounds[screen.slot]
            return copy
        }
    }

    /// Расстановки прежнего набора: «Первая» выбрана, «Вторая» — запасная (имена — как давали до профилей).
    public static func predecessorArrangements() -> [ArrangementInfo] {
        [
            ArrangementInfo(
                id: "arr-first", name: "Первая", windows: workWindows(prefix: "first"), desktops: 4, savedAt: ago(86_400 * 16), isActive: true),
            ArrangementInfo(id: "arr-second", name: "Вторая", windows: editWindows(prefix: "second"), desktops: 2, savedAt: ago(86_400 * 14)),
        ]
    }

    /// Окна по наборам при новых мониторах: у прежнего — «Первая» и «Вторая» на левой, средней, правой и ноутбуке; у «только ноутбук» —
    /// окна, запомненные самой программой. Слой окон новый набор ещё не подтвердил: текущего нет.
    public static func replacedSetWindowProfiles() -> [WindowProfileInfo] {
        [
            WindowProfileInfo(
                setID: oldSetID, pinnedCount: 9, pinnedAt: ago(86_400 * 16), lastGoodCount: 9, lastGoodAt: ago(86_400 * 14), pinnedDesktops: 4,
                arrangements: predecessorArrangements(), slots: [left, laptop, right, middle]),
            WindowProfileInfo(setID: profiles()[2].id, lastGoodCount: 4, lastGoodAt: ago(86_400 * 2 + 3_600 * 7)),
        ]
    }

    /// Те же окна и столы на мониторах `canvas`: каждое окно — в тех же долях своего монитора на его новом месте (у нового тройного
    /// монитора другие размеры и места, и окна прежних координат легли бы мимо плиток). Окна мониторов, которых на холсте нет, пропадают.
    public static func desks(_ desks: DesksSnapshot, movedTo canvas: MonitorsCanvasModel) -> DesksSnapshot {
        let old = Dictionary(uniqueKeysWithValues: monitors().map { ($0.slot, $0.bounds) })
        var copy = desks
        copy.windows = desks.windows.compactMap { window in
            guard let from = old[window.slot], let to = canvas.monitor(for: window.slot)?.bounds else { return nil }
            var moved = window
            moved.frame = CGRect(
                x: to.minX + (window.frame.minX - from.minX) / from.width * to.width,
                y: to.minY + (window.frame.minY - from.minY) / from.height * to.height,
                width: window.frame.width / from.width * to.width, height: window.frame.height / from.height * to.height)
            return moved
        }
        return copy
    }

    /// Разрешения нового тройного монитора: у панелей сейчас 2560×1440 (как их плитки в `replacedSet`), «по умолчанию» — чёткий вдвое
    /// меньший, по образцу прежних панелей (не замер); у встроенного — как в `modeOptions()`. У второго входа своего списка нет: его
    /// маленькая карточка разрешения не показывает.
    public static func newTripleModeOptions() -> [SlotID: [DisplayModeOption]] {
        func panel(_ prefix: String) -> [DisplayModeOption] {
            [
                DisplayModeOption(id: "\(prefix)-2560x1440", width: 2560, height: 1440, hz: 60, isCurrent: true),
                DisplayModeOption(id: "\(prefix)-1920x1080", width: 1920, height: 1080, hz: 60),
                DisplayModeOption(id: "\(prefix)-1600x900", width: 1600, height: 900, hz: 60),
                DisplayModeOption(id: "\(prefix)-1280x720r", width: 1280, height: 720, isHiDPI: true, hz: 60, isDefault: true),
            ]
        }
        var options = modeOptions()
        options[left] = panel("L")
        options[middle] = panel("M")
        options[right] = panel("R")
        return options
    }

    /// Окна и столы владельца на новом тройном мониторе: те же окна в тех же долях своих панелей. Рамок «не на месте» нет — для нового
    /// набора ещё ничего не запомнено, а после переноса окна стоят ровно как в расстановке.
    public static func newTripleDesks() -> DesksSnapshot {
        var moved = desks(desks(), movedTo: replacedSet)
        moved.windows = moved.windows.map { window in
            var copy = window
            copy.misplacedGhostID = nil
            return copy
        }
        return moved
    }

    // MARK: Расстановки перенесены (07.11.2026)

    /// Расстановки нового набора после «Перенести»: копии «Первая» (выбрана) и «Вторая» под своими номерами — как их делает слой окон
    /// (имена, время и окна — как были; номера — как у подставного слоя окон).
    public static func carriedArrangements() -> [ArrangementInfo] {
        predecessorArrangements().enumerated().map { index, item in
            var copy = item
            copy.id = "adopted-\(index + 1)"
            return copy
        }
    }

    /// Слой окон после переноса: новый набор подтверждён, окна для него есть.
    public static let carriedSetWindowState = WindowLayerState(
        status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false, confirmedSetID: newSetID)

    /// Наборы мониторов после переноса: новый запомнен (его запомнил сам перенос) и подключён; прежний остался, его панелей нет; «только
    /// ноутбук» подходит.
    public static func carriedSetProfiles() -> [DisplayProfileSummary] {
        [DisplayProfileSummary(id: newSetID, screens: newTripleScreens(), savedAt: ago(30), isCurrent: true)] + replacedSetProfiles()
    }

    /// Окна по наборам после переноса: у нового (по нему работает слой окон) — копии «Первая» и «Вторая» на тех же местах; прежний со
    /// своими расстановками остался.
    public static func carriedSetWindowProfiles() -> [WindowProfileInfo] {
        let copies = carriedArrangements()
        let active = copies.first(where: \.isActive)
        return [
            WindowProfileInfo(
                setID: newSetID, pinnedCount: active?.windowCount, pinnedAt: active?.savedAt, pinnedDesktops: active?.desktops,
                arrangements: copies, isCurrent: true, slots: [left, laptop, right, middle]),
        ] + replacedSetWindowProfiles()
    }

    // MARK: Состояния от подключённых мониторов

    /// Второй вход TriFold-M, о котором владелец не решил (`StatusPresenter.present(…, duplicate:)`).
    public static let undecidedDuplicateScreen = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: middleDuplicate)

    /// Профили прежнего набора для «Новые мониторы · Взять профили «Первая» и «Вторая»?» (`present(…, carryOver:)`).
    public static var carryOverOffer: StatusPresenter.CarryOverOffer {
        StatusPresenter.CarryOverOffer(setID: oldSetID, names: predecessorArrangements().map(\.name))
    }

    /// Два состояния, которые выводит не `RestoreStatus`, а подключённые мониторы: второй вход монитора и новые мониторы с расстановками
    /// прежних (оба — поверх «Мониторы ещё не запомнены»). Для листа значков и тестов «каждый значок рисуется».
    public static func monitorOffers(now: Date = referenceNow) -> [(name: String, presentation: StatusPresentation)] {
        [
            ("duplicate", StatusPresenter.present(.noProfile, now: now, timeZone: timeZone, duplicate: undecidedDuplicateScreen)),
            ("carryOver", StatusPresenter.present(.noProfile, now: now, timeZone: timeZone, carryOver: carryOverOffer)),
        ]
    }

    // MARK: Состояния

    /// По одному примеру каждого состояния (для листов, меню-макетов и тестов «каждое состояние рисуется»).
    /// Ждём монитор — 3 из 4 уже 7 секунд (как в «Ждём ещё 1 монитор · 7 с»).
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
            ("failed-displayLayer", .failed(.displayLayer(reason: NotConnected.displaysReason))),
            ("failed-displayApply", .failed(.displayApplyFailed(reason: "macOS вернула своё положение мониторов"))),
            ("failed-windowLayer", .failed(.windowLayer(reason: NotConnected.windowsReason))),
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
