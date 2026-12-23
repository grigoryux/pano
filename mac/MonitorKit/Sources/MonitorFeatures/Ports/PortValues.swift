import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Значения, которыми окно разговаривает со службами через порты (`Ports.swift`). Это снимки в виде простых
// структур: `Sendable`, `Equatable`, без ссылок на слои экранов и окон. Настоящие слои переводят в них свои
// внутренние типы (адаптеры пишет тот, кто подключает службы); общие с остальной программой только `SlotID`
// и отпечаток набора (`DisplayEpoch.fingerprint`) из `MonitorCore`.
//
// ⛔ Ни одно значение не несёт имён приложений и заголовков окон: окно показывает только числа, слоты,
// имена экранов из паспорта и причины словами.
// ═══════════════════════════════════════════════════════════════════════════════

// MARK: - Права

/// Состояние права «Универсальный доступ» (Accessibility) у ЭТОЙ сборки.
public enum PermissionState: Sendable, Equatable, CaseIterable {
    /// Ещё не проверяли (или проверить нечем).
    case unknown
    /// Выдано: окна читаются по-настоящему (проба — чтение окон Finder, а не один `AXIsProcessTrusted`).
    case granted
    /// Не выдано.
    case notGranted
    /// Переключатель в настройках включён, но программа не доверена: право выдано прежней сборке
    /// (сменилось требование подписи) — его нужно выключить и включить заново.
    case grantedToEarlierBuild
}

/// Ссылки на системные настройки.
public enum PermissionLinks {
    /// Настройки → Конфиденциальность и безопасность → Универсальный доступ.
    public static let accessibilityPane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
}

// MARK: - Экраны

/// Что говорит слой экранов о себе.
public enum DisplayStatus: Sendable, Equatable {
    /// Слой не подключён или не запустился («слой не подключён»).
    case unavailable(reason: String)
    /// Раскладка верна, слежу за переподключениями.
    case idle
    /// Экраны только что менялись, жду тишины.
    case settling(since: Date)
    /// Набор неполный: есть `have` экранов из `want`, ждём остальные с момента `since`.
    case assembling(have: Int, want: Int, since: Date)
    /// Раскладка записывается: `done` экранов из `total`.
    case applying(done: Int, total: Int)
    /// Раскладку записали и подтвердили. Когда экраны и так стояли верно, слой отдаёт `.idle`, а не это.
    case applied(at: Date?)
    /// Экраны стоят не так, как в сохранённой раскладке, а автовосстановление выключено (режим тени): `changes` экранов программа
    /// сдвинула бы. Применить можно кнопкой «Применить сейчас».
    case differs(changes: Int)
    /// Набор неполный и слой больше не ждёт: подключено `have` экранов из `want` (недостающий не пришёл за срок). Слой слушает
    /// дальше; владелец может подключить экран или сохранить раскладку для этого набора.
    case incomplete(have: Int, want: Int)
    /// Набор экранов неизвестен: сохранённой раскладки для него нет, ничего не применяем.
    case noProfile
    /// Подтвердить раскладку не удалось (macOS вернула своё, ошибка записи).
    case degraded(reason: String)
    /// Файл раскладок повреждён и отложен в сторону, начат чистый лист: сохранённых раскладок нет, пока владелец не сохранит заново.
    /// Выбор «Автовосстановление» живёт в настройках окна и от порчи файла не меняется (слой получает его при запуске).
    case storeCorrupt
}

/// Снимок слоя экранов: статус плюс то, что нужно кнопкам.
public struct DisplayLayerState: Sendable, Equatable {
    public var status: DisplayStatus
    /// Для текущего набора экранов сохранена раскладка.
    public var hasProfile: Bool
    /// Все экраны текущего набора на месте.
    public var setIsComplete: Bool

    public init(status: DisplayStatus, hasProfile: Bool, setIsComplete: Bool) {
        self.status = status
        self.hasProfile = hasProfile
        self.setIsComplete = setIsComplete
    }

    /// Слой не подключён: все кнопки выключены, причина видна в статусе.
    public static func unavailable(_ reason: String) -> DisplayLayerState {
        DisplayLayerState(status: .unavailable(reason: reason), hasProfile: false, setIsComplete: false)
    }
}

/// Один экран на холсте. Границы — в общих точках (начало — левый верхний угол главного экрана, ось Y вниз;
/// экраны выше главного имеют отрицательный Y).
public struct CanvasMonitor: Sendable, Equatable, Identifiable {
    public enum Presence: Sendable, Equatable {
        /// Подключён и включён.
        case active
        /// Подключён, но выключен (например, закрытая крышка ноутбука).
        case inactive
        /// Есть в сохранённом наборе, но сейчас не подключён — погасший корпус рядом с подключёнными, не поверх них
        /// (`AbsentMonitorLayout`). `waitingSince` — ждём его с этого момента (панель DisplayLink собирается позже остальных); `nil` — не ждём.
        case ghost(waitingSince: Date?)
    }

    public var slot: SlotID
    /// Имя из паспорта экрана: `TriFold-L`.
    public var name: String
    public var bounds: CGRect
    public var presence: Presence
    public var isBuiltIn: Bool
    /// Как монитор подключён. У неподключённого — каким его видели в этом запуске программы (иначе «неизвестно»).
    public var link: MonitorLink
    /// Подключённый внешний монитор не прислал своего имени (паспорт без имени, «Монитор»): так бывает, когда macOS получила по кабелю
    /// чужой, запасной паспорт — замер 24.10.2026: после перезагрузки TriFold-M по HDMI пришёл безымянным «RGT 2013» с режимами
    /// 1920×1080. Вместе с пропавшим монитором набора это значит «не узнан», а не «не подключён».
    public var nameless: Bool
    /// Это второй вход другого монитора — место его оригинала (подозрение строгое: те же имя, производитель и модель, ровно двое, один
    /// напрямую, другой через DisplayLink). Только у подключённого. Владелец ещё не решил (`duplicateHideRemembered == false`) — «Запомнить»
    /// откажет, пока он не нажмёт «Спрятать» (`hideDuplicate`) или «Это другой монитор» (`notDuplicate`).
    public var duplicateOf: SlotID?
    /// Второй вход с решением владельца «прятать», который macOS снова показала (после сна, переподключения): PANO спрячет его сама
    /// («Возвращать после сна», «Вернуть»); вопроса к владельцу нет, «Запомнить» работает.
    public var duplicateHideRemembered: Bool
    /// У ЭТОГО монитора (оригинала) есть второй вход, спрятанный по решению владельца (видеоповтор): в «Настройках» — «Показать»
    /// (`showDuplicate(slot)`). Сам спрятанный второй вход на холсте не рисуется.
    public var hiddenDuplicate: Bool

    public var id: SlotID { slot }

    public init(
        slot: SlotID, name: String, bounds: CGRect, presence: Presence, isBuiltIn: Bool = false, link: MonitorLink = .unknown,
        nameless: Bool = false, duplicateOf: SlotID? = nil, duplicateHideRemembered: Bool = false, hiddenDuplicate: Bool = false
    ) {
        self.slot = slot
        self.name = name
        self.bounds = bounds
        self.presence = presence
        self.isBuiltIn = isBuiltIn
        self.link = link
        self.nameless = nameless
        self.duplicateOf = duplicateOf
        self.duplicateHideRemembered = duplicateHideRemembered
        self.hiddenDuplicate = hiddenDuplicate
    }

    /// Второй вход, о котором владелец ещё не решил: «Спрятать» или «Это другой монитор».
    public var isUndecidedDuplicate: Bool { duplicateOf != nil && !duplicateHideRemembered }

    public var isGhost: Bool {
        if case .ghost = presence { return true }
        return false
    }

    public var isConnected: Bool { !isGhost }
}

/// Как монитор подключён к Mac.
public enum MonitorLink: Sendable, Equatable {
    /// Напрямую: свой видеовыход Mac (встроенный, USB-C, HDMI).
    case direct
    /// Через DisplayLink: картинку сжимает и передаёт по USB программа-драйвер DisplayLink Manager. Такая панель после сна появляется
    /// позже остальных, при каждом подключении получает у системы новый номер, а список разрешений у неё — от драйвера.
    case displayLink
    /// Через другую программу-драйвер или по сети (AirPlay, Sidecar).
    case otherDriver
    /// Неизвестно: система не ответила, числа не сошлись или монитор не видели в этом запуске.
    case unknown
}

/// DisplayLink Manager на этом Mac (для пояснений в окне и кнопки «Запустить DisplayLink Manager»).
public struct DisplayLinkState: Sendable, Equatable {
    /// DisplayLink Manager установлен.
    public var installed: Bool
    /// Он запущен: без него мониторы DisplayLink не появляются вовсе.
    public var running: Bool
    /// Его USB-адаптер подключён к Mac.
    public var adapterConnected: Bool

    public init(installed: Bool, running: Bool, adapterConnected: Bool) {
        self.installed = installed
        self.running = running
        self.adapterConnected = adapterConnected
    }

    /// Установлен, но не запущен: мониторы DisplayLink не появятся, пока его не включить.
    public var isOff: Bool { installed && !running }
}

/// «Призрак» окна: сохранённое положение окна в профиле, нарисованное на своём экране.
public struct WindowGhost: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        /// Окно сейчас стоит там, где записано.
        case inPlace
        /// Окно стоит не там: при восстановлении будет сдвинуто сюда.
        case willMove
        /// Ждёт: нет экрана, приложение не запущено или окно на другом столе.
        case waiting
    }

    /// Непрозрачный номер записи в профиле (не заголовок и не имя приложения).
    public var id: String
    public var slot: SlotID
    /// Положение в долях экрана своего слота: x, y, ширина, высота от 0 до 1 (ось Y вниз).
    public var fraction: CGRect
    public var state: State
    public var isPinned: Bool
    /// Идентификатор пакета приложения окна: по нему окно берёт у системы значок. Только для значка: в журнал, в файлы и в
    /// записи для слоёв он не попадает (имён приложений и заголовков окон там по-прежнему нет).
    public var bundleID: String?
    /// На каком рабочем столе записано окно (`DesktopOnScreen.id`); `nil` — неизвестно (старая запись, стол не определён).
    /// Холст показывает призраки только открытого стола: иначе места окон с разных столов лягут друг на друга.
    public var desktopID: String?

    public init(
        id: String, slot: SlotID, fraction: CGRect, state: State, isPinned: Bool = false, bundleID: String? = nil,
        desktopID: String? = nil
    ) {
        self.id = id
        self.slot = slot
        self.fraction = fraction
        self.state = state
        self.isPinned = isPinned
        self.bundleID = bundleID
        self.desktopID = desktopID
    }
}

/// Приложение на экране: идентификатор пакета (по нему берётся значок) и сколько у него окон здесь. Идентификатор нужен только
/// для значка: в журнал и в файлы он не попадает.
public struct AppOnScreen: Sendable, Equatable, Hashable, Identifiable {
    public var bundleID: String
    public var windows: Int

    public var id: String { bundleID }

    public init(bundleID: String, windows: Int = 1) {
        self.bundleID = bundleID
        self.windows = windows
    }
}

/// Откуда программа знает рабочие столы экранов.
public enum DesktopsSource: String, Sendable, Equatable {
    /// Точно и сразу: столы и окна столов отвечает сама система (чтение, только по согласию владельца).
    case exact
    /// По файлу настроек системы: номера столов верные, но файл обновляется с задержкой (новое окно может числиться
    /// «на неизвестном столе», открытый стол определяется по окнам на экране).
    case approximate
    /// Столы неизвестны: видно лишь «сейчас на экране» и «где-то ещё».
    case none
}

/// Рабочий стол экрана (как в Mission Control) и приложения с окнами на нём.
public struct DesktopOnScreen: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Обычный стол: номер по порядку на этом экране, как «Рабочий стол 2» в Mission Control. `nil` — номер неизвестен
        /// (источник столов не знает их; тогда это просто «то, что сейчас на экране»).
        case regular(number: Int?)
        /// Стол программы во весь экран: номера у него нет, в Mission Control он подписан программой.
        case fullScreen
    }

    /// Непрозрачный устойчивый номер стола (не имя и не заголовок): по нему холст показывает окна выбранного стола.
    public var id: String
    public var kind: Kind
    /// Этот стол сейчас открыт на своём экране.
    public var isCurrent: Bool
    /// Приложения с окнами на этом столе (значки из системы), по убыванию числа окон.
    public var apps: [AppOnScreen]

    public init(id: String, kind: Kind, isCurrent: Bool, apps: [AppOnScreen] = []) {
        self.id = id
        self.kind = kind
        self.isCurrent = isCurrent
        self.apps = apps
    }

    public var number: Int? {
        if case .regular(let number) = kind { return number }
        return nil
    }

    public var windowCount: Int { apps.reduce(0) { $0 + $1.windows } }
    public var isEmpty: Bool { apps.isEmpty }
}

/// Рабочие столы одного экрана: у каждого экрана macOS свои столы (если в настройках не выбраны общие на все экраны).
public struct ScreenDesktops: Sendable, Equatable, Identifiable {
    public var slot: SlotID
    /// Столы по порядку Mission Control (и столы программ во весь экран между ними). Пусто — столы неизвестны.
    public var desktops: [DesktopOnScreen]
    /// Окна, которые лежат на всех столах этого экрана сразу.
    public var everywhere: [AppOnScreen]
    /// Окна этого экрана, чей стол определить не удалось.
    public var unknown: [AppOnScreen]
    /// Столы общие на все экраны («Мониторы с отдельными рабочими пространствами» выключено): у всех экранов один набор.
    public var sharedAcrossScreens: Bool

    public var id: SlotID { slot }

    public init(
        slot: SlotID, desktops: [DesktopOnScreen] = [], everywhere: [AppOnScreen] = [], unknown: [AppOnScreen] = [],
        sharedAcrossScreens: Bool = false
    ) {
        self.slot = slot
        self.desktops = desktops
        self.everywhere = everywhere
        self.unknown = unknown
        self.sharedAcrossScreens = sharedAcrossScreens
    }

    /// Открытый сейчас стол.
    public var current: DesktopOnScreen? { desktops.first(where: \.isCurrent) }

    public func desktop(_ id: String?) -> DesktopOnScreen? {
        id.flatMap { id in desktops.first { $0.id == id } }
    }

    /// Обычных столов (с номерами) у экрана.
    public var regularCount: Int { desktops.filter { if case .regular = $0.kind { true } else { false } }.count }
    /// Окон на открытом столе.
    public var currentWindows: Int { current?.windowCount ?? 0 }
    /// Окон где-то ещё: на других столах этого экрана и там, где стол неизвестен.
    public var elsewhereWindows: Int {
        desktops.filter { !$0.isCurrent }.reduce(0) { $0 + $1.windowCount } + unknown.reduce(0) { $0 + $1.windows }
    }

    public var isEmpty: Bool { desktops.allSatisfy(\.isEmpty) && everywhere.isEmpty && unknown.isEmpty }

    /// Приложения открытого стола.
    public var currentApps: [AppOnScreen] { current?.apps ?? [] }

    /// Приложения не на открытом столе: другие столы этого экрана и неизвестный стол, одной строкой (окна одного приложения
    /// сложены). По убыванию числа окон, при равенстве — по идентификатору: порядок не прыгает между опросами.
    public var elsewhereApps: [AppOnScreen] {
        var windows: [String: Int] = [:]
        for app in desktops.filter({ !$0.isCurrent }).flatMap(\.apps) + unknown {
            windows[app.bundleID, default: 0] += app.windows
        }
        return windows
            .map { AppOnScreen(bundleID: $0.key, windows: $0.value) }
            .sorted { ($0.windows, $1.bundleID) > ($1.windows, $0.bundleID) }
    }
}

/// Окно на экране для холста: где стоит и на каком столе. Окна всех столов: точки столов на плитке показывают и неоткрытый стол.
public struct DeskWindow: Sendable, Equatable, Identifiable {
    /// Непрозрачный номер окна (не заголовок и не имя приложения).
    public var id: String
    public var slot: SlotID
    /// Рамка окна в общих точках (как у экранов холста: начало — левый верхний угол главного экрана, ось Y вниз).
    public var frame: CGRect
    /// Стол окна (`DesktopOnScreen.id`); `nil` — на всех столах сразу или стол неизвестен.
    public var desktopID: String?
    /// Идентификатор пакета — только для значка (в журнал и файлы не попадает).
    public var bundleID: String?
    /// Порядок наложения: 0 — самое переднее окно.
    public var order: Int
    /// Запись профиля (`WindowGhost.id`), которая хочет это окно в другом месте: окно не на своём месте (оранжевая рамка).
    public var misplacedGhostID: String?

    public init(
        id: String, slot: SlotID, frame: CGRect, desktopID: String? = nil, bundleID: String? = nil, order: Int = 0,
        misplacedGhostID: String? = nil
    ) {
        self.id = id
        self.slot = slot
        self.frame = frame
        self.desktopID = desktopID
        self.bundleID = bundleID
        self.order = order
        self.misplacedGhostID = misplacedGhostID
    }

    public var isMisplaced: Bool { misplacedGhostID != nil }
}

/// Рабочие столы всех экранов и окна на них — всё, что окно программы знает о столах.
public struct DesksSnapshot: Sendable, Equatable {
    public var source: DesktopsSource
    public var screens: [ScreenDesktops]
    public var windows: [DeskWindow]
    /// Окна ещё не перечислены (программа была закрыта), но сколько их не на месте, слой окон знает: первый же кадр панели говорит правду.
    public var unseenMisplaced: Int?

    public init(
        source: DesktopsSource = .none, screens: [ScreenDesktops] = [], windows: [DeskWindow] = [], unseenMisplaced: Int? = nil
    ) {
        self.source = source
        self.screens = screens
        self.windows = windows
        self.unseenMisplaced = unseenMisplaced
    }

    public static let empty = DesksSnapshot()

    public func screen(for slot: SlotID) -> ScreenDesktops? {
        screens.first { $0.slot == slot }
    }

    /// Окна стола, сзади наперёд (как их рисовать).
    public func windows(on slot: SlotID, desktopID: String?) -> [DeskWindow] {
        windows
            .filter { $0.slot == slot && ($0.desktopID == nil || $0.desktopID == desktopID) }
            .sorted { $0.order > $1.order }
    }

    /// Окна открытых столов не на своих местах (оранжевая рамка на плитках) — их передвинет «Вернуть». Окна неоткрытых столов не
    /// считаются: «Вернуть» до них не дотянется, пока стол не откроют.
    public var misplacedOnOpenDesktops: Int {
        if let unseenMisplaced { return unseenMisplaced }
        return windows.filter { window in
            guard window.isMisplaced else { return false }
            guard let desktopID = window.desktopID else { return true }
            return screen(for: window.slot)?.current?.id == desktopID
        }.count
    }
}

extension WindowGhost {
    /// Владелец перенёс место окна: новый экран и доли. Перенос на ДРУГОЙ экран снимает стол — прежний стол принадлежал прежнему
    /// экрану (так же делает слой окон), и место видно на любом столе нового экрана; иначе макет, показывающий стол нового экрана,
    /// прятал бы брошенное место.
    public mutating func move(to placement: GhostPlacement) {
        if slot != placement.slot { desktopID = nil }
        slot = placement.slot
        fraction = placement.fraction
        state = .willMove
    }
}

/// Новое сохранённое положение окна, которое владелец выбрал перетаскиванием призрака.
public struct GhostPlacement: Sendable, Equatable {
    public var slot: SlotID
    public var fraction: CGRect

    public init(slot: SlotID, fraction: CGRect) {
        self.slot = slot
        self.fraction = fraction
    }
}

/// Холст мониторов целиком: экраны (подключённые и призраки) и призраки окон.
public struct MonitorsCanvasModel: Sendable, Equatable {
    public var monitors: [CanvasMonitor]
    public var ghosts: [WindowGhost]
    /// Рабочие столы экранов и окна на них (макет и картинки столов в модулях мониторов).
    public var desks: DesksSnapshot
    /// Драйвер DisplayLink; `nil` — его на этом Mac нет (не установлен, адаптер не подключён).
    public var displayLink: DisplayLinkState?

    public init(monitors: [CanvasMonitor] = [], ghosts: [WindowGhost] = [], desks: DesksSnapshot = .empty, displayLink: DisplayLinkState? = nil) {
        self.monitors = monitors
        self.ghosts = ghosts
        self.desks = desks
        self.displayLink = displayLink
    }

    public func desktops(for slot: SlotID) -> ScreenDesktops? {
        desks.screen(for: slot)
    }

    public static let empty = MonitorsCanvasModel()

    /// Объединение границ всех экранов; у пустого холста — нулевой прямоугольник. Отсутствующие и выключенные в этих границах уже
    /// расставлены мостом рядом с подключёнными (`AbsentMonitorLayout`): по этой рамке строится холст (`CanvasTransform`), и по тем же
    /// местам перетаскиваются призраки окон.
    public var bounds: CGRect {
        let union = monitors.reduce(CGRect.null) { $0.union($1.bounds) }
        return union.isNull ? .zero : union
    }

    /// Сколько экранов подключено.
    public var connectedCount: Int { monitors.filter(\.isConnected).count }

    public func monitor(for slot: SlotID) -> CanvasMonitor? {
        monitors.first { $0.slot == slot }
    }

    /// Положение призрака в общих точках.
    public func globalFrame(of ghost: WindowGhost) -> CGRect? {
        guard let screen = monitor(for: ghost.slot)?.bounds else { return nil }
        return CGRect(
            x: screen.minX + ghost.fraction.minX * screen.width,
            y: screen.minY + ghost.fraction.minY * screen.height,
            width: ghost.fraction.width * screen.width,
            height: ghost.fraction.height * screen.height
        )
    }
}

/// Разница между текущим и запомненным положением мониторов («Что изменится»).
public struct LayoutDiff: Sendable, Equatable {
    public struct Change: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case move(from: CGPoint, to: CGPoint)
            case resize(from: CGSize, to: CGSize)
            /// Монитора из профиля сейчас нет — его пропустим.
            case missing
            /// Второй вход монитора (`slot`, `name` — оригинала) снова виден, а владелец решил его прятать — спрячу.
            case hide
        }

        public var slot: SlotID
        public var name: String
        public var kind: Kind

        public init(slot: SlotID, name: String, kind: Kind) {
            self.slot = slot
            self.name = name
            self.kind = kind
        }

        public var id: String {
            switch kind {
            case .move: "\(slot.rawValue)/move"
            case .resize: "\(slot.rawValue)/resize"
            case .missing: "\(slot.rawValue)/missing"
            case .hide: "\(slot.rawValue)/hide"
            }
        }

        /// Словами, без координат: «TriFold-R встанет правее и выше», «TriFold-L: разрешение 1600×1000 сменится на 2048×1280»,
        /// «TriFold-R не подключён — пропущу его». Два монитора, поменявшиеся местами, одной строкой называет
        /// `PreviewPresenter.layoutLines`.
        public var text: String {
            switch kind {
            case .move(let from, let to):
                "\(name) встанет \(Self.direction(from: from, to: to))"
            case .resize(let from, let to):
                "\(name): разрешение \(Self.size(from)) сменится на \(Self.size(to))"
            case .missing:
                "\(name) не подключён — пропущу его"
            case .hide:
                "\(name) — второй вход: спрячу его"
            }
        }

        /// Куда сдвинется монитор: «правее», «левее и выше». Ось Y вниз (выше — меньше Y). Сдвиг вдоль одной оси, который меньше
        /// десятой части сдвига вдоль другой, не называется: «левее» на 2056 точек и «выше» на одну — это просто «левее».
        static func direction(from: CGPoint, to: CGPoint) -> String {
            let dx = to.x - from.x
            let dy = to.y - from.y
            let larger = max(abs(dx), abs(dy))
            var parts: [String] = []
            if abs(dx) >= 0.5, abs(dx) >= larger / 10 { parts.append(dx > 0 ? "правее" : "левее") }
            if abs(dy) >= 0.5, abs(dy) >= larger / 10 { parts.append(dy > 0 ? "ниже" : "выше") }
            return parts.isEmpty ? "на своё место" : parts.joined(separator: " и ")
        }

        private static func size(_ value: CGSize) -> String {
            RussianText.size(Int(value.width.rounded()), Int(value.height.rounded()))
        }
    }

    /// Как положение мониторов запишется в систему, когда владелец нажмёт «Вернуть».
    public enum Persistence: Sendable, Equatable {
        /// Насовсем: macOS запомнит это положение для этого набора мониторов (то же, что перетащить мониторы в «Системных настройках»).
        case permanent
        /// Только до выхода из системы: не хватает монитора, подключён лишний (телевизор), мониторы опознаны неуверенно или разрешение
        /// подобрано приближённо — постоянную запись слой не берёт на себя. Почему именно — `LayoutDiff.sessionReasons`.
        case session
    }

    /// Почему «Вернуть» поставит мониторы только до выхода из системы — с именами мониторов.
    public enum SessionReason: Sendable, Equatable {
        /// Мониторы набора, которые сейчас не подключены.
        case missing([String])
        /// Лишние мониторы (не из этого набора), которые пришлось отодвинуть, чтобы не мешали.
        case extra([String])
        /// Мониторы на месте, но опознаны неуверенно (одинаковые мониторы не различить наверняка).
        case uncertain
    }

    public var changes: [Change]
    /// `nil` — неизвестно (например, нужна смена разрешения: способ выберет слой при записи).
    public var persistence: Persistence?
    /// Почему только до выхода из системы (у «насовсем» пусто; пусто и тогда, когда причину не назвать).
    public var sessionReasons: [SessionReason]

    public init(changes: [Change], persistence: Persistence? = nil, sessionReasons: [SessionReason] = []) {
        self.changes = changes
        self.persistence = persistence
        self.sessionReasons = sessionReasons
    }

    public var isEmpty: Bool { changes.isEmpty }
}

/// Сохранённая раскладка для одного набора экранов (из слоя экранов).
public struct DisplayProfileSummary: Sendable, Equatable, Identifiable {
    public struct Screen: Sendable, Equatable {
        public var slot: SlotID
        public var name: String
        /// Где монитор стоит и какого он размера в точках, как запомнено (размер — запомненное разрешение: «2560×1440»); `nil` — неизвестно.
        public var frame: CGRect?
        /// Экран ноутбука.
        public var isBuiltIn: Bool

        public init(slot: SlotID, name: String, frame: CGRect? = nil, isBuiltIn: Bool = false) {
            self.slot = slot
            self.name = name
            self.frame = frame
            self.isBuiltIn = isBuiltIn
        }
    }

    /// Отпечаток набора экранов ЭТОГО профиля. У слоя окон ключ — отпечаток набора на момент записи окон: строки склеиваются, когда
    /// набор равен профилю. При лишнем экране (телевизор) или меньшем профиле на большом наборе раскладка и окна лежат под разными ключами.
    public var id: String
    public var screens: [Screen]
    public var savedAt: Date?
    /// Профиль подходит к текущему набору: все его экраны подключены.
    public var isCurrent: Bool

    public init(id: String, screens: [Screen], savedAt: Date?, isCurrent: Bool) {
        self.id = id
        self.screens = screens
        self.savedAt = savedAt
        self.isCurrent = isCurrent
    }
}

// MARK: - Проверка мониторов

/// Проверка мониторов (живая проверка записи положения на ЭТИХ мониторах): мониторы на несколько секунд сдвигаются до выхода из системы
/// и возвращаются. Что именно сдвигать, решает слой экранов по тому, какие мониторы подключены.
public enum WriteCheck: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Два внешних монитора одного размера меняются местами (мониторы, подключённые напрямую).
    case swapNeighbors
    /// Крайний правый внешний монитор сдвигается вниз на 24 точки (монитор через DisplayLink: держится ли положение, не
    /// переподключается ли он).
    case nudgeRightmost

    public var id: String { rawValue }

    /// Сколько точек сдвигается монитор в проверке «сдвиг».
    public static let nudgePoints = 24

    public var title: String {
        switch self {
        case .swapNeighbors: "Поменять местами два одинаковых монитора"
        case .nudgeRightmost: "Сдвинуть крайний правый монитор"
        }
    }

    public var hint: String {
        switch self {
        case .swapNeighbors: "Два соседних монитора одного размера на 20 секунд меняются местами и встают обратно. Так видно, слушается ли macOS, когда мониторы подключены напрямую."
        case .nudgeRightmost: "Крайний правый монитор на 20 секунд немного опускается и встаёт обратно. Если он подключён через DisplayLink, так видно, держит ли macOS его положение."
        }
    }
}

/// Итог последней проверки мониторов: что проверяли, чем кончилось и когда.
public struct WriteCheckRecord: Sendable, Equatable {
    public var check: WriteCheck
    public var result: ActionResult
    public var at: Date

    public init(check: WriteCheck, result: ActionResult, at: Date) {
        self.check = check
        self.result = result
        self.at = at
    }
}

// MARK: - Окна

/// Почему окна вернулись не все. Числа — сколько окон.
public struct PartialReason: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        case appNotRunning
        case otherSpace
        case minimizedOrFullscreen
        case ambiguousTwins
        case displayMissing
        case couldNotMove
        /// Приложение запущено, но подходящего окна не нашлось (закрыто, на другом столе, непохоже на запись): ждём его появления.
        case windowNotFound
        /// Приложение не ответило на запрос к окнам.
        case appNotResponding

        /// Причина словами, не зависящая от числа окон: «2 окна: программа закрыта».
        public var phrase: String {
            switch self {
            case .appNotRunning: "программа закрыта"
            case .otherSpace: "на другом столе"
            case .minimizedOrFullscreen: "свёрнуто или во весь экран"
            case .ambiguousTwins: "похожие окна — не тронула"
            case .displayMissing: "нет нужного монитора"
            case .couldNotMove: "не сдвинулось"
            case .windowNotFound: "не нашла — жду"
            case .appNotResponding: "программа не отвечает"
            }
        }
    }

    public var kind: Kind
    public var count: Int
    /// Для «другой стол»: на каком столе ждут окна (номер стола и экран). `nil` — стол неизвестен или причина другая.
    /// Номер — среди обычных столов экрана, которому стол принадлежит сейчас; знает его только точный источник столов.
    public var desktop: DesktopRef?

    public init(_ kind: Kind, _ count: Int, desktop: DesktopRef? = nil) {
        self.kind = kind
        self.count = count
        self.desktop = desktop
    }

    /// «2 окна: программа закрыта»; окна неоткрытого стола с известным номером — «2 окна ждут стол 2 на левой».
    public var text: String {
        if isWaitingForDesktop, let desktop {
            let verb = RussianText.plural(count, one: "ждёт", few: "ждут", many: "ждут")
            return "\(RussianText.windows(count)) \(verb) стол \(desktop.number) \(RussianText.onScreen(desktop.slot))"
        }
        return "\(RussianText.windows(count)): \(kind.phrase)"
    }

    /// Окна найдены, но стоят на известном неоткрытом столе (номер знает только точный источник столов).
    public var isWaitingForDesktop: Bool { kind == .otherSpace && desktop != nil }

    /// То же, что `text`, и что делать с окнами неоткрытого стола: с «Возвращать после сна» они встанут сами, когда стол откроют; в
    /// режиме тени повтор отложенных сухой — стол нужно открыть и нажать «Вернуть».
    public func text(autoRestore: Bool) -> String {
        guard isWaitingForDesktop else { return text }
        let verb = RussianText.plural(count, one: "встанет", few: "встанут", many: "встанут")
        return autoRestore ? "\(text): \(verb), когда откроете" : "\(text): откройте его и нажмите «Вернуть»"
    }
}

/// Рабочий стол, на котором ждут окна: номер по порядку на экране (как «Рабочий стол 3» в Mission Control) и место экрана.
public struct DesktopRef: Sendable, Equatable, Hashable {
    public var number: Int
    public var slot: SlotID

    public init(number: Int, slot: SlotID) {
        self.number = number
        self.slot = slot
    }
}

/// Что говорит слой окон о себе.
public enum WindowStatus: Sendable, Equatable {
    case unavailable(reason: String)
    case idle
    /// Окна возвращаются: `done` из `total`.
    case restoring(done: Int, total: Int)
    /// Итог последнего восстановления: вернули `placed` окон из `total`; `reasons` — почему не все.
    case restored(placed: Int, total: Int, reasons: [PartialReason], at: Date?)
    /// Accessibility не отвечает системе дольше срока.
    case axUnresponsive
}

/// Сколько окон видно программе. Accessibility показывает не все: остальные на других столах, свёрнуты или служебные.
public struct WindowCounts: Sendable, Equatable {
    /// Видно через Accessibility.
    public var seen: Int
    /// Известно оконному серверу (всего).
    public var known: Int
    /// Записано в профиле текущего набора.
    public var saved: Int

    public init(seen: Int, known: Int, saved: Int) {
        self.seen = seen
        self.known = known
        self.saved = saved
    }

    public static let zero = WindowCounts(seen: 0, known: 0, saved: 0)
}

/// Снимок слоя окон.
public struct WindowLayerState: Sendable, Equatable {
    public var status: WindowStatus
    public var counts: WindowCounts
    /// Для текущего набора записаны окна.
    public var hasProfile: Bool
    /// Есть что отменять (журнал отмены последнего восстановления).
    public var canUndo: Bool
    /// Растёт, когда меняются рабочие столы или окна на них (смена стола, новое окно, перестановка столов): окно программы
    /// перечитывает столы по этому числу, а не по часам.
    public var desksRevision: Int
    /// Набор мониторов, по которому слой окон работает сейчас (тот же ключ, что `WindowProfileInfo.setID`); `nil` — набор не
    /// подтверждён: мониторы меняются, набор незнакомый или неполный. Окна ставятся и переносятся только в подтверждённый.
    public var confirmedSetID: String?

    public init(
        status: WindowStatus, counts: WindowCounts, hasProfile: Bool, canUndo: Bool, desksRevision: Int = 0, confirmedSetID: String? = nil
    ) {
        self.status = status
        self.counts = counts
        self.hasProfile = hasProfile
        self.canUndo = canUndo
        self.desksRevision = desksRevision
        self.confirmedSetID = confirmedSetID
    }

    public static func unavailable(_ reason: String) -> WindowLayerState {
        WindowLayerState(status: .unavailable(reason: reason), counts: .zero, hasProfile: false, canUndo: false)
    }
}

/// Итог «Применить окна» (в том числе сухого прогона).
public struct WindowRestoreReport: Sendable, Equatable {
    /// Сухой прогон: ничего не двигали, `planned` — сколько окон сдвинула бы.
    public var dryRun: Bool
    public var planned: Int
    public var moved: Int
    public var reasons: [PartialReason]
    /// Прогон не состоялся, и вот почему словами («нет права», «экраны ещё не подтверждены», «окна для набора не записаны»).
    /// Тогда `planned` и `moved` — нули, а окно говорит причину, а не «окна уже на местах».
    public var refusal: String?
    /// Какие окна не вернулись и почему — по окну (те же окна, что считают `reasons`): список «Не вернула N окон» под профилями.
    /// Порядок задаёт мост: по причине (как `PartialReason.Kind`), затем по номеру стола.
    public var missing: [MissingWindow]

    public init(
        dryRun: Bool, planned: Int, moved: Int, reasons: [PartialReason] = [], refusal: String? = nil, missing: [MissingWindow] = []
    ) {
        self.dryRun = dryRun
        self.planned = planned
        self.moved = moved
        self.reasons = reasons
        self.refusal = refusal
        self.missing = missing
    }
}

/// Окно, которое «Вернуть» не вернуло, и почему. Идентификатор пакета — только чтобы взять у системы значок и имя программы (в журнал и
/// файлы он отсюда не попадает), сам он человеку не показывается.
public struct MissingWindow: Sendable, Equatable, Identifiable {
    /// Непрозрачный номер записи окна (как у `WindowGhost`): не имя приложения и не заголовок.
    public var id: String
    public var bundleID: String
    public var kind: PartialReason.Kind
    /// Окно на неоткрытом рабочем столе: его номер на своём мониторе, как «Рабочий стол 2» в Mission Control; `nil` — номер неизвестен
    /// или причина другая.
    public var desktop: Int?

    public init(id: String, bundleID: String, kind: PartialReason.Kind, desktop: Int? = nil) {
        self.id = id
        self.bundleID = bundleID
        self.kind = kind
        self.desktop = desktop
    }
}

/// Окна, записанные для одного набора экранов (из слоя окон). Ключ — тот же отпечаток набора.
public struct WindowProfileInfo: Sendable, Equatable {
    public var setID: String
    /// «Закреплённый» снимок (по кнопке владельца) — окна ВЫБРАННОЙ расстановки.
    public var pinnedCount: Int?
    public var pinnedAt: Date?
    /// «Последний хороший» (обновляется только по условиям записи).
    public var lastGoodCount: Int?
    public var lastGoodAt: Date?
    /// На скольких рабочих столах лежат закреплённые окна («9 окон на 3 столах»); `nil` — столы записей неизвестны.
    public var pinnedDesktops: Int?
    /// Расстановки окон этого набора экранов, по порядку создания; выбранная — `isActive`. Пусто — окна набора не запомнены.
    public var arrangements: [ArrangementInfo]
    /// Набор, по которому слой окон работает сейчас (подтверждённый набор экранов): его расстановки — в строке на главной странице,
    /// «Запомнить как новую» пишет в него. У других наборов, даже «подходящих» (все их экраны подключены), — `false`.
    public var isCurrent: Bool
    /// Места мониторов, на которых стоят окна расстановок этого набора (все расстановки вместе, по порядку мест): по ним видно, подойдут
    /// ли расстановки прежних мониторов новым («Перенести»).
    public var slots: [SlotID]

    public init(
        setID: String, pinnedCount: Int? = nil, pinnedAt: Date? = nil, lastGoodCount: Int? = nil, lastGoodAt: Date? = nil,
        pinnedDesktops: Int? = nil, arrangements: [ArrangementInfo] = [], isCurrent: Bool = false, slots: [SlotID] = []
    ) {
        self.setID = setID
        self.pinnedCount = pinnedCount
        self.pinnedAt = pinnedAt
        self.lastGoodCount = lastGoodCount
        self.lastGoodAt = lastGoodAt
        self.pinnedDesktops = pinnedDesktops
        self.arrangements = arrangements
        self.isCurrent = isCurrent
        self.slots = slots
    }

    /// Выбранная расстановка (её вернут «Вернуть» и «Возвращать после сна»).
    public var activeArrangement: ArrangementInfo? { arrangements.first(where: \.isActive) }
}

// MARK: - Расстановки

/// Расстановка окон (в окне — «профиль») — одна из нескольких для ОДНОГО набора экранов («Работа», «Монтаж»): какие окна где и на
/// каких рабочих столах. Положение и разрешение самих экранов у расстановок общее (это раскладка набора). Выбранную возвращают «Вернуть»
/// и «Возвращать после сна»; «Запомнить» обновляет выбранную; «Новый профиль» добавляет ещё одну и делает её выбранной.
public struct ArrangementInfo: Sendable, Equatable, Identifiable {
    /// Устойчивый номер (не меняется при переименовании); только память и `windows.json`.
    public var id: String
    public var name: String
    /// Запомненные окна — для картинки на карточке профиля: где каждое стоит и чьё оно (значок). Пусто — окон нет.
    public var windows: [ArrangementWindow]
    /// На скольких рабочих столах; `nil` — столы записей неизвестны.
    public var desktops: Int?
    /// Когда запомнена (обновлена) последний раз.
    public var savedAt: Date?
    /// Выбрана сейчас.
    public var isActive: Bool

    public init(
        id: String, name: String, windows: [ArrangementWindow] = [], desktops: Int? = nil, savedAt: Date? = nil, isActive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.windows = windows
        self.desktops = desktops
        self.savedAt = savedAt
        self.isActive = isActive
    }

    /// Сколько окон запомнено («9 окон»).
    public var windowCount: Int { windows.count }
}

/// Окно профиля на картинке карточки: на каком мониторе (по месту) и где на нём — в долях экрана, как у призрака (`WindowGhost.fraction`:
/// x, y, ширина, высота от 0 до 1, ось Y вниз). Идентификатор пакета — только для значка из системы; в журнал и файлы он отсюда не
/// попадает. Свёрнутое окно на картинке не рисуется, окно во весь экран занимает весь экран.
public struct ArrangementWindow: Sendable, Equatable, Identifiable {
    /// Непрозрачный номер записи окна (не заголовок и не имя приложения).
    public var id: String
    public var slot: SlotID
    public var fraction: CGRect
    public var bundleID: String?
    public var isFullScreen: Bool
    public var isMinimized: Bool
    /// Рабочий стол окна (`DesktopOnScreen.id`); `nil` — неизвестен.
    public var desktopID: String?

    public init(
        id: String, slot: SlotID, fraction: CGRect, bundleID: String? = nil, isFullScreen: Bool = false, isMinimized: Bool = false,
        desktopID: String? = nil
    ) {
        self.id = id
        self.slot = slot
        self.fraction = fraction
        self.bundleID = bundleID
        self.isFullScreen = isFullScreen
        self.isMinimized = isMinimized
        self.desktopID = desktopID
    }
}

// MARK: - Разрешение экрана

/// Разрешение, которое можно поставить экрану (как в «Системных настройках → Дисплеи»): размер в ТОЧКАХ, без повторов —
/// у каждого размера лучший вариант (чёткий, если есть; частота — наибольшая из доступных или нынешняя).
public struct DisplayModeOption: Sendable, Equatable, Hashable, Identifiable {
    /// Устойчивый ключ режима у слоя экранов (по нему `setMode`).
    public var id: String
    /// Размер в точках: 2048 × 1280.
    public var width: Int
    public var height: Int
    /// Чёткий режим (Retina): пикселей вдвое больше точек — всё крупнее и резче.
    public var isHiDPI: Bool
    /// Частота, Гц; `nil` — система её не сообщает.
    public var hz: Double?
    /// Стоит сейчас.
    public var isCurrent: Bool
    /// «По умолчанию» у системы: так экран стоит, пока владелец не выбрал другое (у панелей TriFold — чёткий 1280×800, у встроенного —
    /// чёткий 1728×1117; это НЕ пиксели панели без растяжения). Ровно один вариант у экрана.
    public var isDefault: Bool

    public init(id: String, width: Int, height: Int, isHiDPI: Bool = false, hz: Double? = nil, isCurrent: Bool = false, isDefault: Bool = false) {
        self.id = id
        self.width = width
        self.height = height
        self.isHiDPI = isHiDPI
        self.hz = hz
        self.isCurrent = isCurrent
        self.isDefault = isDefault
    }
}

// MARK: - Итог действия

/// Итог действия владельца (сохранить, применить, отменить, удалить). Текст по-русски — по желанию службы:
/// если его нет, окно составит обычную фразу само.
public struct ActionResult: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case done
        /// Менять нечего («Раскладка уже верна»).
        case nothingToDo
        /// Отказ по правилам («Набор неполный»).
        case refused
        case failed
    }

    public var kind: Kind
    public var message: String?
    /// Сколько экранов или окон затронуто.
    public var count: Int?

    public init(_ kind: Kind, message: String? = nil, count: Int? = nil) {
        self.kind = kind
        self.message = message
        self.count = count
    }

    public static func done(count: Int? = nil, message: String? = nil) -> ActionResult {
        ActionResult(.done, message: message, count: count)
    }

    public static let nothingToDo = ActionResult(.nothingToDo)

    public static func refused(_ message: String) -> ActionResult {
        ActionResult(.refused, message: message)
    }

    public static func failed(_ message: String) -> ActionResult {
        ActionResult(.failed, message: message)
    }

    public var isSuccess: Bool { kind == .done || kind == .nothingToDo }
}

// MARK: - Вход при загрузке и настройки

/// «Открывать при входе в Mac».
public struct LoginItemState: Sendable, Equatable {
    public var enabled: Bool
    /// Почему не получилось — человеческим текстом.
    public var problem: String?
    /// macOS ждёт, пока владелец разрешит запуск при входе в «Системных настройках → Основные → Объекты входа»: окно показывает
    /// кнопку, которая открывает этот раздел.
    public var needsApproval: Bool

    public init(enabled: Bool, problem: String? = nil, needsApproval: Bool = false) {
        self.enabled = enabled
        self.problem = problem
        self.needsApproval = needsApproval
    }
}

/// Паузы, которые ждёт слой экранов (секунды). Пороги — настройки: их уточняет журнал настоящих переподключений.
public struct RestoreTuning: Sendable, Equatable, Codable {
    public enum Field: CaseIterable, Sendable {
        case settle
        case settleAfterWake
        case unknownSet
        case partialSet

        public var title: String {
            switch self {
            case .settle: "Пауза после подключения"
            case .settleAfterWake: "Пауза после сна"
            case .unknownSet: "Ожидание новых мониторов"
            case .partialSet: "Ожидание недостающего монитора"
            }
        }

        public var hint: String {
            switch self {
            case .settle: "Сколько ждать, пока мониторы перестанут мигать, прежде чем проверить их положение."
            case .settleAfterWake: "То же после сна: после пробуждения мониторы подключаются дольше."
            case .unknownSet: "Сколько ждать, прежде чем считать набор мониторов новым."
            case .partialSet: "Сколько ждать недостающий монитор, прежде чем сказать, что набор неполный."
            }
        }

        public var range: ClosedRange<Int> {
            switch self {
            case .settle: 1...30
            case .settleAfterWake: 2...60
            case .unknownSet: 3...60
            case .partialSet: 10...300
            }
        }

        public var step: Int {
            switch self {
            case .partialSet: 5
            default: 1
            }
        }
    }

    /// Тишина перед проверкой раскладки.
    public var settleSeconds: Int
    /// Та же тишина после пробуждения.
    public var settleAfterWakeSeconds: Int
    /// Без сохранённой раскладки: сколько ждать, прежде чем сказать «неизвестный набор».
    public var unknownSetSeconds: Int
    /// Неполный набор: сколько ждать недостающие экраны.
    public var partialSetSeconds: Int

    public init(settleSeconds: Int = 3, settleAfterWakeSeconds: Int = 6, unknownSetSeconds: Int = 10, partialSetSeconds: Int = 45) {
        self.settleSeconds = settleSeconds
        self.settleAfterWakeSeconds = settleAfterWakeSeconds
        self.unknownSetSeconds = unknownSetSeconds
        self.partialSetSeconds = partialSetSeconds
    }

    public static let standard = RestoreTuning()

    private enum CodingKeys: String, CodingKey {
        case settleSeconds, settleAfterWakeSeconds, unknownSetSeconds, partialSetSeconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = RestoreTuning.standard
        settleSeconds = try container.decodeIfPresent(Int.self, forKey: .settleSeconds) ?? base.settleSeconds
        settleAfterWakeSeconds = try container.decodeIfPresent(Int.self, forKey: .settleAfterWakeSeconds) ?? base.settleAfterWakeSeconds
        unknownSetSeconds = try container.decodeIfPresent(Int.self, forKey: .unknownSetSeconds) ?? base.unknownSetSeconds
        partialSetSeconds = try container.decodeIfPresent(Int.self, forKey: .partialSetSeconds) ?? base.partialSetSeconds
        self = clamped()
    }

    public func value(_ field: Field) -> Int {
        switch field {
        case .settle: settleSeconds
        case .settleAfterWake: settleAfterWakeSeconds
        case .unknownSet: unknownSetSeconds
        case .partialSet: partialSetSeconds
        }
    }

    /// Ставит значение, не выходя за допустимые пределы поля.
    public mutating func set(_ field: Field, to value: Int) {
        let limited = min(max(value, field.range.lowerBound), field.range.upperBound)
        switch field {
        case .settle: settleSeconds = limited
        case .settleAfterWake: settleAfterWakeSeconds = limited
        case .unknownSet: unknownSetSeconds = limited
        case .partialSet: partialSetSeconds = limited
        }
    }

    /// Те же паузы, подогнанные под допустимые пределы (файл настроек могли править руками).
    public func clamped() -> RestoreTuning {
        var copy = self
        for field in Field.allCases { copy.set(field, to: copy.value(field)) }
        return copy
    }
}
