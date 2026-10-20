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
        /// Есть в сохранённом наборе, но сейчас не подключён — рисуется пунктиром. `waitingSince` — ждём его с этого
        /// момента (панель DisplayLink собирается позже остальных); `nil` — не ждём.
        case ghost(waitingSince: Date?)
    }

    public var slot: SlotID
    /// Имя из паспорта экрана: `TriFold-L`.
    public var name: String
    public var bounds: CGRect
    public var presence: Presence
    public var isBuiltIn: Bool

    public var id: SlotID { slot }

    public init(slot: SlotID, name: String, bounds: CGRect, presence: Presence, isBuiltIn: Bool = false) {
        self.slot = slot
        self.name = name
        self.bounds = bounds
        self.presence = presence
        self.isBuiltIn = isBuiltIn
    }

    public var isGhost: Bool {
        if case .ghost = presence { return true }
        return false
    }

    public var isConnected: Bool { !isGhost }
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

    public init(id: String, slot: SlotID, fraction: CGRect, state: State, isPinned: Bool = false, bundleID: String? = nil) {
        self.id = id
        self.slot = slot
        self.fraction = fraction
        self.state = state
        self.isPinned = isPinned
        self.bundleID = bundleID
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

/// Какие приложения держат окна на экране: на нынешнем столе и на других столах ЭТОГО ЖЕ экрана (у каждого экрана macOS
/// свои рабочие столы). Номер стола без закрытых вызовов системы узнать нельзя — известно лишь «на другом столе».
public struct ScreenApps: Sendable, Equatable, Identifiable {
    public var slot: SlotID
    /// На виду сейчас: окна нынешнего стола этого экрана (по последнему опросу), приложения по убыванию числа окон.
    public var here: [AppOnScreen]
    /// На других столах этого экрана (по оконному серверу: окно не на экране, не свёрнуто и не скрыто).
    public var otherDesktops: [AppOnScreen]

    public var id: SlotID { slot }

    public init(slot: SlotID, here: [AppOnScreen] = [], otherDesktops: [AppOnScreen] = []) {
        self.slot = slot
        self.here = here
        self.otherDesktops = otherDesktops
    }

    public var isEmpty: Bool { here.isEmpty && otherDesktops.isEmpty }
    public var hereWindows: Int { here.reduce(0) { $0 + $1.windows } }
    public var otherDesktopsWindows: Int { otherDesktops.reduce(0) { $0 + $1.windows } }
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
    /// Приложения по экранам (карточка экрана и значки): на нынешнем столе и на других столах.
    public var apps: [ScreenApps]

    public init(monitors: [CanvasMonitor] = [], ghosts: [WindowGhost] = [], apps: [ScreenApps] = []) {
        self.monitors = monitors
        self.ghosts = ghosts
        self.apps = apps
    }

    public func apps(for slot: SlotID) -> ScreenApps? {
        apps.first { $0.slot == slot }
    }

    public static let empty = MonitorsCanvasModel()

    /// Объединение границ всех экранов; у пустого холста — нулевой прямоугольник.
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

/// Разница между текущей и сохранённой раскладкой («Показать, что изменится»).
public struct LayoutDiff: Sendable, Equatable {
    public struct Change: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case move(from: CGPoint, to: CGPoint)
            case resize(from: CGSize, to: CGSize)
            /// Экрана из профиля сейчас нет — его пропустим.
            case missing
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
            }
        }

        /// «TriFold-L: сдвинуть с (−2048, −1280) на (0, −1280)».
        public var text: String {
            switch kind {
            case .move(let from, let to):
                "\(name): сдвинуть с (\(Self.point(from))) на (\(Self.point(to)))"
            case .resize(let from, let to):
                "\(name): сменить размер с \(Self.size(from)) на \(Self.size(to))"
            case .missing:
                "\(name): экрана сейчас нет — пропущу"
            }
        }

        private static func point(_ value: CGPoint) -> String {
            "\(RussianText.signed(Int(value.x.rounded()))), \(RussianText.signed(Int(value.y.rounded())))"
        }

        private static func size(_ value: CGSize) -> String {
            RussianText.size(Int(value.width.rounded()), Int(value.height.rounded()))
        }
    }

    /// Как раскладка запишется в систему, когда владелец нажмёт «Применить сейчас».
    public enum Persistence: Sendable, Equatable {
        /// Насовсем: macOS запомнит эту раскладку для этого набора экранов (то же, что перетащить экраны в «Системных настройках»).
        case permanent
        /// Только до выхода из системы: не хватает экрана, есть лишний (телевизор), экраны опознаны неоднозначно или режим подобран приближённо —
        /// постоянную запись слой не берёт на себя.
        case session
    }

    public var changes: [Change]
    /// `nil` — неизвестно (например, нужна смена режима экрана: способ выберет слой при записи).
    public var persistence: Persistence?

    public init(changes: [Change], persistence: Persistence? = nil) {
        self.changes = changes
        self.persistence = persistence
    }

    public var isEmpty: Bool { changes.isEmpty }
}

/// Сохранённая раскладка для одного набора экранов (из слоя экранов).
public struct DisplayProfileSummary: Sendable, Equatable, Identifiable {
    public struct Screen: Sendable, Equatable {
        public var slot: SlotID
        public var name: String

        public init(slot: SlotID, name: String) {
            self.slot = slot
            self.name = name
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

// MARK: - Проверка записи раскладки

/// Живая проверка записи раскладки на ЭТИХ панелях: экраны на несколько секунд сдвигаются на сеанс (до выхода из системы) и
/// возвращаются. Что именно сдвигать, решает слой экранов по тому, какие экраны подключены.
public enum WriteCheck: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Две внешние панели одного размера меняются местами (панели, подключённые напрямую).
    case swapNeighbors
    /// Крайняя правая внешняя панель сдвигается вниз на 24 точки (панель DisplayLink: держится ли запись, не пересоздаётся ли).
    case nudgeRightmost

    public var id: String { rawValue }

    /// Сколько точек сдвигается панель в проверке «сдвиг».
    public static let nudgePoints = 24

    public var title: String {
        switch self {
        case .swapNeighbors: "Поменять две панели местами"
        case .nudgeRightmost: "Сдвинуть правую панель"
        }
    }

    public var hint: String {
        switch self {
        case .swapNeighbors: "Две соседние панели одного размера меняются местами на 20 секунд и встают обратно. Покажет, принимает ли macOS запись на напрямую подключённых панелях."
        case .nudgeRightmost: "Правая панель на 20 секунд сдвигается на 24 точки вниз и встаёт обратно. Покажет, держится ли запись на панели через DisplayLink и не пересоздаётся ли она."
        }
    }
}

/// Итог последней проверки записи: что проверяли, чем кончилось и когда.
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

        /// Причина словами, не зависящая от числа окон: «2 окна: приложение не запущено».
        public var phrase: String {
            switch self {
            case .appNotRunning: "приложение не запущено"
            case .otherSpace: "другой стол"
            case .minimizedOrFullscreen: "свёрнуто или во весь экран"
            case .ambiguousTwins: "есть двойник, возможна подмена"
            case .displayMissing: "нет нужного экрана"
            case .couldNotMove: "не удалось сдвинуть"
            case .windowNotFound: "окно не найдено, ждём его"
            case .appNotResponding: "приложение не отвечает"
            }
        }
    }

    public var kind: Kind
    public var count: Int

    public init(_ kind: Kind, _ count: Int) {
        self.kind = kind
        self.count = count
    }

    /// «2 окна: приложение не запущено».
    public var text: String { "\(RussianText.windows(count)): \(kind.phrase)" }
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

    public init(status: WindowStatus, counts: WindowCounts, hasProfile: Bool, canUndo: Bool) {
        self.status = status
        self.counts = counts
        self.hasProfile = hasProfile
        self.canUndo = canUndo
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

    public init(dryRun: Bool, planned: Int, moved: Int, reasons: [PartialReason] = [], refusal: String? = nil) {
        self.dryRun = dryRun
        self.planned = planned
        self.moved = moved
        self.reasons = reasons
        self.refusal = refusal
    }
}

/// Окна, записанные для одного набора экранов (из слоя окон). Ключ — тот же отпечаток набора.
public struct WindowProfileInfo: Sendable, Equatable {
    public var setID: String
    /// «Закреплённый» снимок (по кнопке владельца).
    public var pinnedCount: Int?
    public var pinnedAt: Date?
    /// «Последний хороший» (обновляется только по условиям записи).
    public var lastGoodCount: Int?
    public var lastGoodAt: Date?

    public init(setID: String, pinnedCount: Int? = nil, pinnedAt: Date? = nil, lastGoodCount: Int? = nil, lastGoodAt: Date? = nil) {
        self.setID = setID
        self.pinnedCount = pinnedCount
        self.pinnedAt = pinnedAt
        self.lastGoodCount = lastGoodCount
        self.lastGoodAt = lastGoodAt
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

    public init(enabled: Bool, problem: String? = nil) {
        self.enabled = enabled
        self.problem = problem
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
            case .settle: "Тишина после смены экранов"
            case .settleAfterWake: "Тишина после пробуждения"
            case .unknownSet: "Ожидание без сохранённой раскладки"
            case .partialSet: "Сколько ждать неполный набор"
            }
        }

        public var hint: String {
            switch self {
            case .settle: "Сколько экраны должны молчать, прежде чем программа проверит раскладку."
            case .settleAfterWake: "То же после сна: экраны после пробуждения собираются дольше."
            case .unknownSet: "Как долго ждать, прежде чем признать набор экранов незнакомым."
            case .partialSet: "Сколько ждать недостающий экран, пока программа не скажет, что набор неполный."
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
