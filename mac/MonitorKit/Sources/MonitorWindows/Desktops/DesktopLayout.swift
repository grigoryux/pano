import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Раскладка столов по МЕСТАМ экранов подтверждённого набора. Экран ответа → место:
//   1) по номеру экрана CoreGraphics (`DisplayEpoch.slots[].runtimeID`);
//   2) запасное — по рамке: границы экрана ответа совпали с границами места (номер панели DisplayLink меняется при каждом
//      подключении, а стоит она там же);
//   3) экран назван словом «Main», а номер не сошёлся — место с началом в (0, 0) (главный экран всегда там).
// Не нашлось места — столы этого экрана слою окон не годятся. «Одни столы на все экраны» решает признак раскладки (у точного
// источника — один экран в ответе при двух активных и больше, у файла — `spans-displays`), а не слово «Main».
//
// Номер обычного стола («Рабочий стол 2» в Mission Control) считается здесь при КАЖДОЙ сборке по порядку столов экрана и
// нигде не хранится: столы переставляют и удаляют, и номер, записанный вчера, сегодня указывал бы на другой стол. Стол во
// весь экран номера не имеет. Без источника у каждого экрана один стол без номера — «то, что сейчас на экране».
// ═══════════════════════════════════════════════════════════════════════════════

public struct DesktopLayout: Sendable, Equatable {
    public struct Desktop: Sendable, Equatable, Hashable {
        /// Ключ стола (uuid; без источника — «now.<место>»). Только память.
        public var id: String
        /// Номер обычного стола на ЭТОМ экране (1, 2, …); `nil` — стол во весь экран или источник столов не знает.
        public var number: Int?
        public var isFullScreen: Bool
        public var isCurrent: Bool

        public init(id: String, number: Int?, isFullScreen: Bool = false, isCurrent: Bool = false) {
            self.id = id
            self.number = number
            self.isFullScreen = isFullScreen
            self.isCurrent = isCurrent
        }
    }

    public struct Screen: Sendable, Equatable {
        public var slot: SlotID
        /// Столы по порядку Mission Control. Пусто — столы этого экрана неизвестны.
        public var desktops: [Desktop]

        public init(slot: SlotID, desktops: [Desktop]) {
            self.slot = slot
            self.desktops = desktops
        }

        public var current: Desktop? { desktops.first(where: \.isCurrent) }

        public func contains(_ id: String) -> Bool { desktops.contains { $0.id == id } }
    }

    public var source: DesktopSourceKind
    /// Все места набора по порядку, в том числе те, чьих столов источник не назвал.
    public var screens: [Screen]
    public var sharedAcrossScreens: Bool

    public init(source: DesktopSourceKind, screens: [Screen], sharedAcrossScreens: Bool = false) {
        self.source = source
        self.screens = screens
        self.sharedAcrossScreens = sharedAcrossScreens
    }

    public static let empty = DesktopLayout(source: .none, screens: [])

    /// Ключ стола, когда источника столов нет: один стол на экран — «то, что сейчас на экране».
    public static func nowID(_ slot: SlotID) -> String { "now.\(slot.rawValue)" }

    public static func make(_ reading: DesktopReading, slots: [SlotID: DisplayGeometry]) -> DesktopLayout {
        let ordered = slots.keys.sorted()
        guard reading.source != .none else {
            return DesktopLayout(source: .none, screens: ordered.map { slot in
                Screen(slot: slot, desktops: [Desktop(id: nowID(slot), number: nil, isCurrent: true)])
            })
        }
        var bySlot: [SlotID: [Desktop]] = [:]
        if reading.sharedAcrossScreens {
            if let monitor = reading.monitors.first {
                let desktops = numbered(monitor)
                for slot in ordered { bySlot[slot] = desktops }
            }
        } else {
            for monitor in reading.monitors {
                guard let slot = slot(of: monitor.display, in: slots), bySlot[slot] == nil else { continue }
                bySlot[slot] = numbered(monitor)
            }
        }
        return DesktopLayout(
            source: reading.source,
            screens: ordered.map { Screen(slot: $0, desktops: bySlot[$0] ?? []) },
            sharedAcrossScreens: reading.sharedAcrossScreens
        )
    }

    /// Место экрана ответа: номер → рамка → «Main» в (0, 0).
    static func slot(of display: DisplayRef, in slots: [SlotID: DisplayGeometry]) -> SlotID? {
        let ordered = slots.keys.sorted()
        if let runtimeID = display.runtimeID, let slot = ordered.first(where: { slots[$0]?.runtimeID == runtimeID }) {
            return slot
        }
        if let bounds = display.bounds, let slot = ordered.first(where: { slots[$0].map { nearlyEqual($0.bounds, bounds) } ?? false }) {
            return slot
        }
        if display.isMain, let slot = ordered.first(where: { slots[$0]?.bounds.origin == .zero }) {
            return slot
        }
        return nil
    }

    /// Столы экрана с номерами обычных столов по порядку.
    private static func numbered(_ monitor: MonitorDesktops) -> [Desktop] {
        var next = 1
        var seen = Set<String>()
        var result: [Desktop] = []
        for space in monitor.spaces where seen.insert(space.uuid).inserted {
            var number: Int?
            if !space.isFullScreen {
                number = next
                next += 1
            }
            result.append(Desktop(id: space.uuid, number: number, isFullScreen: space.isFullScreen, isCurrent: space.uuid == monitor.current))
        }
        return result
    }

    private static func nearlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    // MARK: Вопросы к раскладке

    public func screen(_ slot: SlotID) -> Screen? {
        screens.first { $0.slot == slot }
    }

    /// Экран, которому принадлежит стол; при общих столах — нет (стол на всех экранах сразу).
    public func owner(of id: String) -> SlotID? {
        guard !sharedAcrossScreens else { return nil }
        return screens.first { $0.contains(id) }?.slot
    }

    /// Стол открыт на каком-нибудь экране.
    public func isOpen(_ id: String) -> Bool {
        screens.contains { $0.current?.id == id }
    }

    /// Стол есть в раскладке.
    public func contains(_ id: String) -> Bool {
        screens.contains { $0.contains(id) }
    }

    /// Строение раскладки без открытых столов: что есть и в каком порядке. Сменилось (стол добавили, убрали, переставили, сменился
    /// источник) — запомненные столы окон больше не годятся.
    public var structure: Structure {
        Structure(source: source, shared: sharedAcrossScreens, desktops: screens.map { screen in [screen.slot.rawValue] + screen.desktops.map(\.id) })
    }

    public struct Structure: Sendable, Equatable {
        var source: DesktopSourceKind
        var shared: Bool
        var desktops: [[String]]
    }
}
