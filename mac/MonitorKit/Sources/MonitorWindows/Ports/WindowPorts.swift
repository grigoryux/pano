import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Порты слоя окон. Чистая логика видит мир только через них; настоящие реализации (Accessibility, CoreGraphics,
// NSWorkspace) живут в MonitorMac/Windows/, в тестах стоят подделки. Всё `Sendable`.
//
// ⛔ Писать в окна чужих программ можно только через `WindowMover`, и единственная настоящая его реализация лежит
// в MonitorMac/Windows/ (за этим следит scripts/lint.sh). Тесты и гейт настоящий `WindowMover` не вызывают.
// ═══════════════════════════════════════════════════════════════════════════════

/// Непрозрачный указатель на живое окно. Остаётся тем же между опросами, пока окно живо (слой Accessibility
/// опознаёт окно сравнением элементов), поэтому по нему можно следить за одним и тем же окном.
public struct WindowHandle: Hashable, Sendable, Codable, CustomStringConvertible {
    public var pid: Int32
    public var token: UInt64

    public init(pid: Int32, token: UInt64) {
        self.pid = pid
        self.token = token
    }

    public var description: String { "\(pid):\(token)" }
}

extension WindowHandle {
    /// Срок, на который источник окон обязан сохранять `WindowHandle` окна, которого сейчас не видно (оно на другом столе
    /// или приложение занято): вернувшееся окно получает тот же хэндл. Привязку «окно ↔ запись» профиль держит ровно
    /// столько же (`ProfileUpdater.Policy.bindingMemory`). Если источник забудет окно раньше, оно вернётся «новым», а его
    /// запись останется привязанной к мёртвому хэндлу: профиль получит вторую запись на то же окно, а первая навсегда
    /// повиснет отложенной.
    public static let hiddenLifetime: Duration = .seconds(24 * 3600)
}

/// Значения роли и подроли Accessibility, по которым окно считается обычным.
public enum WindowRole {
    public static let window = "AXWindow"
    public static let standardSubrole = "AXStandardWindow"
}

/// Окно, которое видит Accessibility.
public struct LiveWindow: Sendable, Equatable {
    /// Окна меньше этого не отслеживаются (плашки, подсказки, служебные).
    public static let minimumTrackedSize = CGSize(width: 120, height: 80)

    public var handle: WindowHandle
    public var bundleID: String
    /// Заголовок из Accessibility (из оконного сервера заголовки не читаются никогда).
    public var title: String
    public var role: String
    public var subrole: String
    public var docURL: String?
    /// Рамка в общих координатах CG (левый верхний угол главного экрана, Y вниз).
    public var frame: CGRect
    public var isMinimized: Bool
    public var isFullScreen: Bool
    /// Порядковый номер среди окон этого приложения (в порядке Accessibility).
    public var ordinal: Int
    /// Номер окна оконного сервера, с которым окно Accessibility сошлось при опросе (`nil` — пары нет): по нему узнаётся стол окна
    /// и окно холста находит свою запись.
    public var windowNumber: Int?
    /// Стол окна по разметке опроса (`DesktopScan`); без надёжных столов — «неизвестно».
    public var desktop: WindowDesktop

    public init(
        handle: WindowHandle,
        bundleID: String,
        title: String = "",
        role: String = WindowRole.window,
        subrole: String = WindowRole.standardSubrole,
        docURL: String? = nil,
        frame: CGRect,
        isMinimized: Bool = false,
        isFullScreen: Bool = false,
        ordinal: Int = 0,
        windowNumber: Int? = nil,
        desktop: WindowDesktop = .unknown
    ) {
        self.handle = handle
        self.bundleID = bundleID
        self.title = title
        self.role = role
        self.subrole = subrole
        self.docURL = docURL
        self.frame = frame
        self.isMinimized = isMinimized
        self.isFullScreen = isFullScreen
        self.ordinal = ordinal
        self.windowNumber = windowNumber
        self.desktop = desktop
    }

    /// Обычное окно (не диалог, не панель, не плавающее).
    public var isStandard: Bool {
        role == WindowRole.window && subrole == WindowRole.standardSubrole
    }

    /// Окно, которое попадает в профили: обычное и не меньше 120×80 пт.
    public var isTracked: Bool {
        isStandard && frame.width >= Self.minimumTrackedSize.width && frame.height >= Self.minimumTrackedSize.height
    }
}

/// Почему окно известно оконному серверу, но не видно Accessibility.
public enum CGOnlyClassification: String, Sendable, Codable, CaseIterable {
    /// Лежит на другом рабочем столе (Space).
    case otherSpace
    /// Свёрнуто в Dock.
    case minimized
    /// Приложение скрыто (⌘H).
    case hidden
    /// Служебное: не обычное окно или приложение, окна которого мы не опрашиваем.
    case nonStandard
    /// На экране есть, а Accessibility его не отдаёт (приложение не отвечает или не поддерживает Accessibility).
    case notExposed
}

/// Окно, которое знает только оконный сервер.
public struct CGOnlyWindow: Sendable, Equatable {
    public var number: Int
    public var pid: Int32
    public var bundleID: String?
    public var bounds: CGRect
    public var classification: CGOnlyClassification
    /// Стол окна по разметке опроса (`DesktopScan`); без надёжных столов — «неизвестно».
    public var desktop: WindowDesktop

    public init(
        number: Int, pid: Int32, bundleID: String?, bounds: CGRect, classification: CGOnlyClassification, desktop: WindowDesktop = .unknown
    ) {
        self.number = number
        self.pid = pid
        self.bundleID = bundleID
        self.bounds = bounds
        self.classification = classification
        self.desktop = desktop
    }
}

/// Итог одного опроса окон.
public struct WindowScan: Sendable, Equatable {
    /// Окна, видимые Accessibility (в том числе необычные: фильтр по `isStandard` делает вызывающий).
    public var windows: [LiveWindow]
    /// Окна, видимые только оконному серверу, с классификацией.
    public var cgOnly: [CGOnlyWindow]
    /// Приложения, которые сейчас запущены (по bundle id): без этого не отличить «окна нет» от «приложение не запущено».
    public var runningBundleIDs: Set<String>
    /// Процессы этих приложений: по ним видно, что окно пропало из описи потому, что процесс завершился, а не потому,
    /// что оно на другом столе или приложение не ответило.
    public var runningPIDs: Set<Int32>
    /// Приложения, которые не ответили в срок или признаны не отвечающими.
    public var unresponsiveBundleIDs: Set<String>
    public var appsScanned: Int
    /// Сколько окон (≥ 100 пт, слой 0) знает оконный сервер.
    public var windowServerCount: Int
    /// Опрос оборван по дедлайну: часть приложений не успела.
    public var deadlineHit: Bool
    /// Номера окон сервера, которые были НА ЭКРАНЕ во время описи: окно Accessibility с таким номером видно сейчас.
    public var onScreenNumbers: Set<Int>
    /// Раскладка столов после опроса (по местам набора); `nil` — опрос без столов.
    public var desktopLayout: DesktopLayout?
    /// Столы этого опроса годятся для решений: источник точный, и открытые столы за время опроса не менялись. Иначе столы окон
    /// опроса «неизвестны» и ни сопоставление, ни «Запомнить», ни причины по ним не решают.
    public var desktopsReliable: Bool
    /// Источник точный, но открытый стол какого-то экрана сменился за время опроса (или столы переставили): владелец переходил
    /// со стола на стол, окна в опросе — с разных столов.
    public var desktopsChangedDuringScan: Bool

    public init(
        windows: [LiveWindow] = [],
        cgOnly: [CGOnlyWindow] = [],
        runningBundleIDs: Set<String> = [],
        runningPIDs: Set<Int32> = [],
        unresponsiveBundleIDs: Set<String> = [],
        appsScanned: Int = 0,
        windowServerCount: Int = 0,
        deadlineHit: Bool = false,
        onScreenNumbers: Set<Int> = [],
        desktopLayout: DesktopLayout? = nil,
        desktopsReliable: Bool = false,
        desktopsChangedDuringScan: Bool = false
    ) {
        self.windows = windows
        self.cgOnly = cgOnly
        self.runningBundleIDs = runningBundleIDs
        self.runningPIDs = runningPIDs
        self.unresponsiveBundleIDs = unresponsiveBundleIDs
        self.appsScanned = appsScanned
        self.windowServerCount = windowServerCount
        self.deadlineHit = deadlineHit
        self.onScreenNumbers = onScreenNumbers
        self.desktopLayout = desktopLayout
        self.desktopsReliable = desktopsReliable
        self.desktopsChangedDuringScan = desktopsChangedDuringScan
    }

    /// Столы опроса для решений (запрет пары, «Запомнить», «на столе N»): раскладка — только если столы надёжны.
    public var reliableLayout: DesktopLayout? {
        desktopsReliable ? desktopLayout : nil
    }

    /// Обычные окна, которые попадают в профили.
    public var trackedWindows: [LiveWindow] {
        windows.filter(\.isTracked)
    }
}

/// Окно в описи оконного сервера: номер, владелец, границы, на экране ли и приложение. Заголовков нет.
public struct CGWindowEntry: Sendable, Equatable, Hashable {
    public var number: Int
    public var pid: Int32
    public var bounds: CGRect
    /// Идентификатор пакета приложения окна (по процессу) — только для значков в окне программы; в журнал, статус и файлы не попадает.
    /// В дешёвом снимке его нет.
    public var bundleID: String?
    /// Окно сейчас на экране (на открытом столе своего экрана, не свёрнуто, приложение не скрыто).
    public var isOnScreen: Bool

    public init(number: Int, pid: Int32, bounds: CGRect, bundleID: String? = nil, isOnScreen: Bool = true) {
        self.number = number
        self.pid = pid
        self.bounds = bounds
        self.bundleID = bundleID
        self.isOnScreen = isOnScreen
    }
}

/// Дешёвый снимок: окна слоя 0 на экране, без Accessibility и без заголовков. Раз в 2 секунды сравнивается
/// с прежним — так видно, что окна двигались, не дёргая приложения.
public struct CGWindowSnapshot: Sendable, Equatable {
    public var entries: [CGWindowEntry]

    public init(entries: [CGWindowEntry] = []) {
        self.entries = entries
    }

    /// Сводка снимка (FNV-1a по отсортированным номерам и целым границам). Одинаковые окна на одних местах —
    /// одинаковая сводка, порядок записей не важен.
    public var digest: UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ value: Int64) {
            var bits = UInt64(bitPattern: value)
            for _ in 0..<8 {
                hash ^= bits & 0xff
                hash = hash &* 0x0000_0100_0000_01b3
                bits >>= 8
            }
        }
        for entry in entries.sorted(by: { $0.number < $1.number }) {
            mix(Int64(entry.number))
            mix(Int64(entry.pid))
            mix(Int64(entry.bounds.minX.rounded()))
            mix(Int64(entry.bounds.minY.rounded()))
            mix(Int64(entry.bounds.width.rounded()))
            mix(Int64(entry.bounds.height.rounded()))
        }
        return hash
    }
}

/// Живая опись окон.
public protocol WindowSource: Sendable {
    /// Дешёвый снимок оконного сервера (без Accessibility, без заголовков).
    func cgSnapshot() async -> CGWindowSnapshot
    /// Полный опрос через Accessibility с классификацией того, чего Accessibility не видит. Сам держит дедлайн
    /// и ограничение числа приложений параллельно; зависшее приложение не задерживает остальные.
    func scan() async -> WindowScan
    /// Полная опись оконного сервера БЕЗ Accessibility и без заголовков: окна ВСЕХ столов (и свёрнутые, и не на экране) — слой 0,
    /// обычные приложения с идентификатором пакета (не скрытые: их окон не видно ни на одном столе), от 100×100 пт, по порядку описи
    /// (спереди назад). Дороже дешёвого снимка (десятки миллисекунд), поэтому слой окон берёт её, только пока открыто окно программы.
    func inventory() async -> [CGWindowEntry]
}

extension WindowSource {
    /// Источник без полной описи (подставные стенды): то, что на экране сейчас.
    public func inventory() async -> [CGWindowEntry] {
        await cgSnapshot().entries
    }
}

/// Просьба поставить окно.
public struct MoveRequest: Sendable, Equatable {
    public var handle: WindowHandle
    public var target: CGRect

    public init(handle: WindowHandle, target: CGRect) {
        self.handle = handle
        self.target = target
    }
}

public enum MoveOutcome: String, Sendable, Codable, Equatable {
    /// Окно встало в допуск цели (положение ±2 пт, размер ±3 пт или 1 %).
    case moved
    /// Окно сдвинулось, но приложение или система ограничили его (минимальный размер, край экрана).
    case clamped
    /// Приложение отказалось: ничего не изменилось или окно исчезло.
    case refused
    /// Приложение не отвечает.
    case appUnresponsive
}

public struct MoveResult: Sendable, Equatable {
    public var outcome: MoveOutcome
    /// Рамка окна по последнему чтению; `nil`, если прочитать не удалось.
    public var finalFrame: CGRect?
    /// Сколько проходов понадобилось (до трёх).
    public var passes: Int

    public init(outcome: MoveOutcome, finalFrame: CGRect? = nil, passes: Int = 1) {
        self.outcome = outcome
        self.finalFrame = finalFrame
        self.passes = passes
    }
}

/// Единственный путь записи в окна чужих программ. Настоящая реализация — только в MonitorMac/Windows/.
public protocol WindowMover: Sendable {
    /// Ставит окно: положение, размер, положение; читает результат и при необходимости повторяет.
    func move(_ request: MoveRequest) async -> MoveResult
}

/// Настоящая проба права Accessibility: читает окна Finder, а не полагается на `AXIsProcessTrusted()` одну
/// (право может «залипнуть»: переключатель включён, а программа не доверена).
public protocol PermissionProbe: Sendable {
    func isTrusted() async -> Bool
}

/// Сколько секунд прошло с последнего перетаскивания мышью; пока кнопка зажата — 0. Чистый код сам
/// `CGEventSource` не вызывает.
public protocol DragProbe: Sendable {
    func secondsSinceLastDrag() -> Double
}

/// Видимые области экранов (без строки меню и Dock) для набора, который подтвердил слой экранов.
public protocol DisplayAreaProvider: Sendable {
    func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea]
}

/// Запасной вариант без `NSScreen`: видимая область равна границам экрана.
public struct BoundsDisplayAreas: DisplayAreaProvider {
    public init() {}

    public func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea] {
        epoch.slots.mapValues { DisplayArea(bounds: $0.bounds) }
    }
}

/// События, по которым слой окон повторяет отложенное или меняет условия снимка. Их подают живые наблюдатели.
public enum WindowTrigger: Sendable, Equatable {
    /// Сменился рабочий стол (Space): окна нового стола стали видны Accessibility.
    case activeSpaceChanged
    /// Запущено приложение: его окна могут понадобиться отложенным записям.
    case appLaunched(bundleID: String)
    /// Система засыпает: снимки окон замораживаются.
    case willSleep
    /// Система проснулась.
    case wake
}
