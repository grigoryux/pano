import CoreGraphics
import Foundation
import MonitorCore
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Порт рабочих столов (Spaces). Чистая логика видит столы только через `DesktopSource`; настоящие источники живут в
// MonitorMac/Windows/: точный (три вызова системы ТОЛЬКО НА ЧТЕНИЕ, решение владельца 20.10.2026) и запасной открытый (файл
// настроек `com.apple.spaces`, только для показа: он отстаёт на минуты и путает открытый стол). В тестах — подделки.
//
// Источник отвечает непрозрачными ключами столов (uuid стола) и номерами экранов CoreGraphics. Номер стола системы
// (`ManagedSpaceID`) переводится в uuid внутри источника и наружу не выходит: хранится только uuid, и только в памяти.
// ⛔ Ни ключи столов, ни UUID экранов не попадают в журнал, тексты и файлы: это непрозрачные номера для памяти и холста.
// ═══════════════════════════════════════════════════════════════════════════════

/// Откуда программа знает рабочие столы. Сырое значение — метка поля `source` события `window.desktops` в журнале.
public enum DesktopSourceKind: String, Sendable, Equatable, CaseIterable {
    /// Точно и сразу: столы и столы окон отвечает сама система.
    case exact = "skylight"
    /// По файлу настроек системы: номера столов верные, но файл обновляется с задержкой. Только для показа.
    case file
    /// Столы неизвестны: видно лишь «на экране сейчас» и «где-то ещё».
    case none
}

/// Где лежит окно по рабочим столам.
public enum WindowDesktop: Sendable, Equatable, Hashable {
    /// Источник не знает: столов нет, окно не нашлось в ответе, номер стола не сошёлся с раскладкой.
    case unknown
    /// Ни на одном столе: окно закрыто, но живо в памяти приложения (так держит окна, например, мессенджер). Не считается нигде.
    case none
    /// На одном столе (uuid стола).
    case on(String)
    /// На всех столах своего экрана: система назвала два стола и больше.
    case all
}

/// Экран, которому система отдала столы: номер CoreGraphics и границы, если экран подключён и опознан.
public struct DisplayRef: Sendable, Equatable {
    /// Номер экрана CoreGraphics (`CGDirectDisplayID`). `nil` — экран из ответа не сошёлся ни с одним подключённым.
    public var runtimeID: UInt32?
    /// Границы экрана в общих точках, когда экран нашёлся: запасная сверка с местом по рамке.
    public var bounds: CGRect?
    /// Экран назван словом «Main» (так файл настроек зовёт главный экран). Без номера это экран с началом в (0, 0).
    public var isMain: Bool

    public init(runtimeID: UInt32?, bounds: CGRect? = nil, isMain: Bool = false) {
        self.runtimeID = runtimeID
        self.bounds = bounds
        self.isMain = isMain
    }
}

/// Стол в раскладке экрана: непрозрачный ключ и вид. Пустой ключ `""` допустим: так файл настроек зовёт иной стол.
public struct SpaceEntry: Sendable, Equatable, Hashable {
    public var uuid: String
    /// Стол программы во весь экран (в ответе системы `type == 4`).
    public var isFullScreen: Bool

    public init(uuid: String, isFullScreen: Bool = false) {
        self.uuid = uuid
        self.isFullScreen = isFullScreen
    }
}

/// Столы одного экрана по ответу источника: по порядку Mission Control и открытый.
public struct MonitorDesktops: Sendable, Equatable {
    public var display: DisplayRef
    public var spaces: [SpaceEntry]
    /// Ключ открытого стола; `nil` — источник не назвал.
    public var current: String?

    public init(display: DisplayRef, spaces: [SpaceEntry], current: String?) {
        self.display = display
        self.spaces = spaces
        self.current = current
    }
}

/// Раскладка столов, как её прочитал источник (без мест экранов: места назначает чистый слой, `DesktopLayout`).
public struct DesktopReading: Sendable, Equatable {
    public var source: DesktopSourceKind
    public var monitors: [MonitorDesktops]
    /// Одни столы на все экраны («Мониторы с отдельными рабочими пространствами» выключено).
    public var sharedAcrossScreens: Bool

    public init(source: DesktopSourceKind, monitors: [MonitorDesktops] = [], sharedAcrossScreens: Bool = false) {
        self.source = source
        self.monitors = monitors
        self.sharedAcrossScreens = sharedAcrossScreens
    }

    /// Столов не знает никто.
    public static let none = DesktopReading(source: .none)
}

/// Рабочие столы: раскладка и столы окон. Оба вызова — только чтение и не дольше миллисекунд (замер 20.10: раскладка 0,2 мс,
/// стол одного окна — сотые доли).
public protocol DesktopSource: Sendable {
    /// Раскладка столов сейчас. Читается каждый такт координатора.
    func reading() async -> DesktopReading
    /// Столы окон оконного сервера по их номерам: для каждого окна, которое источник знает, — ключи столов, на которых оно лежит
    /// (`[]` — ни на одном). Окна, которых в ответе нет, — «неизвестно». Ответ относится к источнику последней `reading()`.
    func desktops(of windows: [Int]) async -> [Int: [String]]
}

/// Места подключённых экранов для ПОКАЗА рабочих столов, пока набор экранов не подтверждён (незнакомый набор при первом запуске,
/// неполный набор): те же места, что окно программы рисует на холсте (назначенные владельцем, незнакомым экранам — предложенные по
/// имени). Решений по ним слой окон не принимает: запрет пары, «Запомнить» по столам, «на столе N» и рамки — только на
/// подтверждённом наборе.
public protocol ScreenSlotsSource: Sendable {
    func connectedSlots() async -> [SlotID: DisplayGeometry]
}

/// Мест без подтверждённого набора не знает никто (подставные стенды).
public struct NoScreenSlots: ScreenSlotsSource {
    public init() {}
    public func connectedSlots() async -> [SlotID: DisplayGeometry] { [:] }
}

/// Источник по умолчанию: столов не знает (подставные стенды и тесты, которым столы не нужны).
public struct NoDesktops: DesktopSource {
    public init() {}

    public func reading() async -> DesktopReading { .none }
    public func desktops(of windows: [Int]) async -> [Int: [String]] { [:] }
}

/// Точный источник, а если он молчит или ответил не то — запасной. Столы окон спрашиваются у того, кто дал последнюю раскладку:
/// ключи столов разных источников между собой не смешиваются.
public final class FallbackDesktops: DesktopSource {
    private enum Answered { case primary, fallback }

    private let primary: any DesktopSource
    private let fallback: any DesktopSource
    private let answered = Mutex<Answered?>(nil)

    public init(primary: any DesktopSource, fallback: any DesktopSource) {
        self.primary = primary
        self.fallback = fallback
    }

    public func reading() async -> DesktopReading {
        let first = await primary.reading()
        if first.source != .none {
            answered.withLock { $0 = .primary }
            return first
        }
        let second = await fallback.reading()
        answered.withLock { $0 = second.source == .none ? nil : .fallback }
        return second.source == .none ? .none : second
    }

    public func desktops(of windows: [Int]) async -> [Int: [String]] {
        guard !windows.isEmpty, let who = answered.withLock({ $0 }) else { return [:] }
        switch who {
        case .primary: return await primary.desktops(of: windows)
        case .fallback: return await fallback.desktops(of: windows)
        }
    }
}
