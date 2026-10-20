import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Разбор раскладки рабочих столов. Ответ системы о столах экранов и файл настроек `com.apple.spaces`
// (`SpacesDisplayConfiguration → Management Data → Monitors`) — одно строение (замер 20.10.2026):
//
//   [ { "Display Identifier": UUID экрана (у файла главный экран — словом "Main"),
//       "Current Space": { ManagedSpaceID, id64, type, uuid },
//       "Spaces": [ { ManagedSpaceID, id64, type, uuid }, … ]  ← по порядку Mission Control
//     }, … ]
//
//   • отключённые экраны лежат в файле записью "Collapsed Space" без "Spaces" — пропускаются;
//   • `type == 4` — стол программы во весь экран, остальное — обычные столы;
//   • ключ стола `uuid` может быть пустым `""` — это законный ключ;
//   • вид ответа не тот (не массив, элемент не словарь, у стола нет ключа или номера, экранов нет) — «нет данных» (`nil`), без падения.
//
// Файл дополнительно знает окна столов (`Space Properties`: {name = ключ стола, windows = [номера окон]}) и ключ
// `spans-displays` (одни столы на все экраны). Он отстаёт на минуты и путает открытый стол — только для показа.
// ═══════════════════════════════════════════════════════════════════════════════

/// Стол в разборе: ключ, номер системы и вид. Номер нужен только источнику, чтобы перевести ответ «окно на столах [номера]» в
/// ключи; наружу источника он не выходит.
public struct ParsedSpace: Sendable, Equatable {
    public var uuid: String
    public var systemID: Int64
    public var isFullScreen: Bool

    public init(uuid: String, systemID: Int64, isFullScreen: Bool = false) {
        self.uuid = uuid
        self.systemID = systemID
        self.isFullScreen = isFullScreen
    }
}

/// Экран в разборе, как его назвала система: UUID экрана или слово «Main».
public struct ParsedMonitor: Sendable, Equatable {
    public var identifier: String
    public var spaces: [ParsedSpace]
    /// Ключ открытого стола (`Current Space`); `nil` — не назван.
    public var current: String?

    public init(identifier: String, spaces: [ParsedSpace], current: String?) {
        self.identifier = identifier
        self.spaces = spaces
        self.current = current
    }
}

/// Файл настроек столов целиком.
public struct SpacesFile: Sendable, Equatable {
    public var monitors: [ParsedMonitor]
    /// Окна столов по файлу: ключ стола → номера окон.
    public var windowsBySpace: [String: [Int]]
    /// `spans-displays`: одни столы на все экраны.
    public var spansDisplays: Bool

    public init(monitors: [ParsedMonitor], windowsBySpace: [String: [Int]] = [:], spansDisplays: Bool = false) {
        self.monitors = monitors
        self.windowsBySpace = windowsBySpace
        self.spansDisplays = spansDisplays
    }

    /// Открытый стол каждого экрана — по окнам, которые сейчас на экране: стол, у которого видно больше всего его собственных окон
    /// (окна, записанные за несколькими столами экрана, — служебные и «на всех столах» — стол не различают). Не различилось —
    /// остаётся поле файла `Current Space` (оно отстаёт: после перехода на другой стол файл ещё минуты считает открытым прежний).
    public func currentByVisibleWindows(_ visible: Set<Int>) -> [ParsedMonitor] {
        monitors.map { monitor in
            var owners: [Int: Int] = [:]
            for space in monitor.spaces {
                for number in Set(windowsBySpace[space.uuid] ?? []) { owners[number, default: 0] += 1 }
            }
            var seen: [String: Int] = [:]
            for space in monitor.spaces {
                let own = Set(windowsBySpace[space.uuid] ?? []).filter { owners[$0] == 1 && visible.contains($0) }
                if !own.isEmpty { seen[space.uuid] = own.count }
            }
            guard let best = seen.values.max(), seen.values.filter({ $0 == best }).count == 1,
                  let winner = seen.first(where: { $0.value == best })?.key else { return monitor }
            var updated = monitor
            updated.current = winner
            return updated
        }
    }

    /// Столы окон по файлу: ключи столов, за которыми окно записано (по порядку экранов и столов). Окна, которых в файле нет
    /// (новые: файл отстаёт), в ответ не попадают — для слоя окон это «неизвестно».
    public func desktops(of windows: [Int]) -> [Int: [String]] {
        let wanted = Set(windows)
        var result: [Int: [String]] = [:]
        var order: [String] = []
        for monitor in monitors { order += monitor.spaces.map(\.uuid) }
        for uuid in windowsBySpace.keys.sorted() where !order.contains(uuid) { order.append(uuid) }
        for uuid in order {
            for number in Set(windowsBySpace[uuid] ?? []) where wanted.contains(number) {
                if !(result[number]?.contains(uuid) ?? false) { result[number, default: []].append(uuid) }
            }
        }
        return result
    }
}

public enum SpacesConfigParser {
    /// `type` стола программы во весь экран.
    public static let fullScreenType: Int64 = 4

    /// Экраны и их столы. `nil` — «нет данных»: вид не тот или экранов со столами нет.
    public static func monitors(_ value: SpacesPlist) -> [ParsedMonitor]? {
        guard let items = value.arrayValue else { return nil }
        var result: [ParsedMonitor] = []
        for item in items {
            guard item.isDictionary, let identifier = item["Display Identifier"]?.stringValue else { return nil }
            guard let spacesValue = item["Spaces"] else {
                if item["Collapsed Space"] != nil { continue }  // отключённый экран: столов нет
                return nil
            }
            guard let rawSpaces = spacesValue.arrayValue, !rawSpaces.isEmpty else { return nil }
            var spaces: [ParsedSpace] = []
            for raw in rawSpaces {
                guard let space = space(raw) else { return nil }
                spaces.append(space)
            }
            var current: String?
            if let currentValue = item["Current Space"] {
                guard currentValue.isDictionary, let uuid = currentValue["uuid"]?.stringValue else { return nil }
                current = uuid
            }
            result.append(ParsedMonitor(identifier: identifier, spaces: spaces, current: current))
        }
        return result.isEmpty ? nil : result
    }

    /// Файл настроек: значение `SpacesDisplayConfiguration` и ключ `spans-displays` (его может не быть — тогда у каждого экрана свои
    /// столы, как по умолчанию). `nil` — файл не того вида.
    public static func file(_ configuration: SpacesPlist, spansDisplays: SpacesPlist?) -> SpacesFile? {
        guard configuration.isDictionary, let management = configuration["Management Data"], management.isDictionary,
              let monitorsValue = management["Monitors"], let monitors = monitors(monitorsValue) else { return nil }
        var windowsBySpace: [String: [Int]] = [:]
        if let properties = configuration["Space Properties"] {
            guard let entries = properties.arrayValue else { return nil }
            for entry in entries {
                guard let name = entry["name"]?.stringValue else { continue }
                let numbers = (entry["windows"]?.arrayValue ?? []).compactMap(\.integerValue).compactMap { Int(exactly: $0) }
                windowsBySpace[name, default: []] += numbers
            }
        }
        return SpacesFile(monitors: monitors, windowsBySpace: windowsBySpace, spansDisplays: spansDisplays?.boolValue ?? false)
    }

    /// Один стол: ключ (строка, может быть пустой), номер системы (`ManagedSpaceID`, иначе `id64`), вид (`type`; нет — обычный).
    static func space(_ value: SpacesPlist) -> ParsedSpace? {
        guard value.isDictionary, let uuid = value["uuid"]?.stringValue,
              let systemID = value["ManagedSpaceID"]?.integerValue ?? value["id64"]?.integerValue else { return nil }
        var type: Int64 = 0
        if let typeValue = value["type"] {
            guard let number = typeValue.integerValue else { return nil }
            type = number
        }
        return ParsedSpace(uuid: uuid, systemID: systemID, isFullScreen: type == fullScreenType)
    }

    /// Точный источник: одни столы на все экраны, когда система назвала один экран, а активных экранов два и больше. Слово «Main»
    /// тут ничего не значит: файл зовёт так главный экран и при отдельных столах.
    public static func sharedAcrossScreens(monitorCount: Int, activeDisplays: Int) -> Bool {
        monitorCount == 1 && activeDisplays >= 2
    }
}

/// Подключённый экран CoreGraphics для сверки с ответом о столах (номер, UUID, границы).
public struct OnlineDisplay: Sendable, Equatable {
    public var runtimeID: UInt32
    public var uuid: String?
    public var bounds: CGRect
    public var isActive: Bool

    public init(runtimeID: UInt32, uuid: String?, bounds: CGRect, isActive: Bool = true) {
        self.runtimeID = runtimeID
        self.uuid = uuid
        self.bounds = bounds
        self.isActive = isActive
    }
}

/// Экран ответа о столах → подключённый экран CoreGraphics.
public enum SpacesDisplayMatcher {
    /// «Main» — главный экран (`mainID`); иначе UUID экрана сверяется с UUID подключённых экранов (без учёта регистра).
    /// Не сошлось — номера нет (столы такого экрана слою окон не годятся).
    public static func resolve(_ identifier: String, displays: [OnlineDisplay], mainID: UInt32?) -> DisplayRef {
        if identifier == "Main" {
            let main = displays.first { $0.runtimeID == mainID }
            return DisplayRef(runtimeID: main?.runtimeID ?? mainID, bounds: main?.bounds, isMain: true)
        }
        guard let display = displays.first(where: { $0.uuid?.caseInsensitiveCompare(identifier) == .orderedSame }) else {
            return DisplayRef(runtimeID: nil)
        }
        return DisplayRef(runtimeID: display.runtimeID, bounds: display.bounds)
    }

    /// Раскладка по разбору: экраны сверены с подключёнными, номера столов системы отброшены (остаются ключи). `nil` — ни один экран
    /// ответа не сошёлся с подключёнными: такой ответ описывает не эти экраны.
    public static func reading(
        source: DesktopSourceKind, monitors: [ParsedMonitor], displays: [OnlineDisplay], mainID: UInt32?, sharedAcrossScreens: Bool
    ) -> DesktopReading? {
        let resolved = monitors.map { monitor in
            MonitorDesktops(
                display: resolve(monitor.identifier, displays: displays, mainID: mainID),
                spaces: monitor.spaces.map { SpaceEntry(uuid: $0.uuid, isFullScreen: $0.isFullScreen) },
                current: monitor.current
            )
        }
        guard resolved.contains(where: { $0.display.runtimeID != nil }) else { return nil }
        return DesktopReading(source: source, monitors: resolved, sharedAcrossScreens: sharedAcrossScreens)
    }
}
