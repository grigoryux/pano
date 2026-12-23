import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Рабочие столы для окна программы: раскладка столов по экранам, приложения по столам и окна для холста. Чистая функция:
// окна берутся из описи оконного сервера (слой 0, обычные приложения, от 100×100 пт), их столы — из разметки (`DesktopAnnotator`).
//
//   • окно «ни на одном столе» не считается нигде; «на всех столах» — в строке «На всех столах» своего экрана и на холсте каждого
//     стола; стол не определился — в строке «стол неизвестен» и не на холсте (неизвестно, на каком столе его рисовать);
//   • экран окна — экран его стола; у окон «на всех столах», неизвестных и при общих на все экраны столах — по центру рамки;
//   • окно не на экране, хотя его стол сейчас открыт, — свёрнуто или приложение скрыто: на столе его не видно, не считается;
//   • приложения на столе — по убыванию числа окон, при равенстве по идентификатору; порядок окон на холсте — порядок описи
//     (спереди назад), 0 — самое переднее окно экрана.
//
// ⛔ Идентификаторы пакетов и ключи столов нужны окну только для значков и выбора стола: в журнал, статус и файлы они не попадают.
// ═══════════════════════════════════════════════════════════════════════════════

/// Стол экрана для окна программы.
public struct DeskEntry: Sendable, Equatable {
    public var id: String
    /// Номер обычного стола на экране; `nil` — во весь экран или номер неизвестен.
    public var number: Int?
    public var isFullScreen: Bool
    public var isCurrent: Bool
    public var apps: [AppCount]

    public init(id: String, number: Int?, isFullScreen: Bool = false, isCurrent: Bool = false, apps: [AppCount] = []) {
        self.id = id
        self.number = number
        self.isFullScreen = isFullScreen
        self.isCurrent = isCurrent
        self.apps = apps
    }
}

/// Столы одного экрана и приложения на них.
public struct ScreenDesks: Sendable, Equatable {
    public var slot: SlotID
    public var desktops: [DeskEntry]
    /// Окна на всех столах экрана сразу.
    public var everywhere: [AppCount]
    /// Окна экрана, чей стол неизвестен.
    public var unknown: [AppCount]
    public var sharedAcrossScreens: Bool

    public init(slot: SlotID, desktops: [DeskEntry], everywhere: [AppCount] = [], unknown: [AppCount] = [], sharedAcrossScreens: Bool = false) {
        self.slot = slot
        self.desktops = desktops
        self.everywhere = everywhere
        self.unknown = unknown
        self.sharedAcrossScreens = sharedAcrossScreens
    }
}

/// Окно для холста.
public struct DeskWindowEntry: Sendable, Equatable {
    /// Номер окна оконного сервера.
    public var number: Int
    public var slot: SlotID
    /// Рамка в общих точках CG.
    public var frame: CGRect
    /// Стол окна; `nil` — на всех столах экрана.
    public var desktopID: String?
    public var bundleID: String?
    /// Порядок наложения на экране: 0 — самое переднее.
    public var order: Int
    /// Запись профиля (номер призрака), которая хочет это окно в другом месте: последний план сдвинул бы его (оранжевая рамка).
    public var misplacedGhostID: String?

    public init(number: Int, slot: SlotID, frame: CGRect, desktopID: String?, bundleID: String?, order: Int, misplacedGhostID: String? = nil) {
        self.number = number
        self.slot = slot
        self.frame = frame
        self.desktopID = desktopID
        self.bundleID = bundleID
        self.order = order
        self.misplacedGhostID = misplacedGhostID
    }
}

/// Всё, что слой окон знает о рабочих столах.
public struct DesksReport: Sendable, Equatable {
    public var source: DesktopSourceKind
    public var screens: [ScreenDesks]
    public var windows: [DeskWindowEntry]
    /// Окна программы нет на экране, поэтому окон здесь нет, но сколько их не на месте, последний план знает: первый же кадр панели скажет
    /// «2 окна не на месте», а не «Всё на месте» на доли секунды. `nil` — окна перечислены, рамки стоят на них самих.
    public var unseenMisplaced: Int?

    public init(
        source: DesktopSourceKind, screens: [ScreenDesks] = [], windows: [DeskWindowEntry] = [], unseenMisplaced: Int? = nil
    ) {
        self.source = source
        self.screens = screens
        self.windows = windows
        self.unseenMisplaced = unseenMisplaced
    }

    public static let empty = DesksReport(source: .none)
}

public enum DesksComposer {
    /// Только раскладка (окно программы закрыто): столы экранов без приложений и окон. `misplaced` — сколько окон последний план сдвинул бы.
    public static func layoutOnly(_ layout: DesktopLayout, misplaced: Int = 0) -> DesksReport {
        DesksReport(
            source: layout.source,
            screens: layout.screens.map { screen in
                ScreenDesks(
                    slot: screen.slot, desktops: screen.desktops.map { entry($0, apps: []) }, sharedAcrossScreens: layout.sharedAcrossScreens)
            },
            unseenMisplaced: misplaced)
    }

    /// Раскладка, приложения по столам и окна для холста.
    public static func compose(
        layout: DesktopLayout, windows: [CGWindowEntry], desktops: [Int: WindowDesktop], slotBounds: [SlotID: CGRect]
    ) -> DesksReport {
        var onDesktop: [SlotID: [String: [String: Int]]] = [:]
        var everywhere: [SlotID: [String: Int]] = [:]
        var unknown: [SlotID: [String: Int]] = [:]
        var drawn: [DeskWindowEntry] = []
        var nextOrder: [SlotID: Int] = [:]

        for window in windows {
            let desktop = desktops[window.number] ?? .unknown
            if desktop == .none { continue }
            var ownerSlot: SlotID?
            if case .on(let id) = desktop { ownerSlot = layout.owner(of: id) }
            guard let slot = ownerSlot ?? SlotLookup.slot(containingCenterOf: window.bounds, in: slotBounds),
                  let screen = layout.screen(slot) else { continue }
            if !window.isOnScreen {
                if desktop == .all { continue }
                if case .on(let id) = desktop, screen.current?.id == id { continue }
            }
            // На холсте: окно своего стола — на этом столе, окно «на всех столах» — на каждом (`desktopID == nil`).
            let canvasDesktop: String?
            switch desktop {
            case .all:
                if let bundleID = window.bundleID { everywhere[slot, default: [:]][bundleID, default: 0] += 1 }
                canvasDesktop = nil
            case .on(let id) where screen.contains(id):
                if let bundleID = window.bundleID { onDesktop[slot, default: [:]][id, default: [:]][bundleID, default: 0] += 1 }
                canvasDesktop = id
            default:
                if let bundleID = window.bundleID { unknown[slot, default: [:]][bundleID, default: 0] += 1 }
                continue  // стол неизвестен: только в строке, не на холсте
            }
            let order = nextOrder[slot, default: 0]
            nextOrder[slot] = order + 1
            drawn.append(DeskWindowEntry(
                number: window.number, slot: slot, frame: window.bounds, desktopID: canvasDesktop, bundleID: window.bundleID, order: order))
        }

        let screens = layout.screens.map { screen in
            ScreenDesks(
                slot: screen.slot,
                desktops: screen.desktops.map { entry($0, apps: ranked(onDesktop[screen.slot]?[$0.id])) },
                everywhere: ranked(everywhere[screen.slot]),
                unknown: ranked(unknown[screen.slot]),
                sharedAcrossScreens: layout.sharedAcrossScreens
            )
        }
        return DesksReport(source: layout.source, screens: screens, windows: drawn)
    }

    /// Окно только что переставили: до следующей описи оконного сервера на холсте оно там, где встало. Уехало на другой экран — стол
    /// открытый на нём (на другой окно попасть не могло); окно «на всех столах» остаётся на всех. Порядок наложения общий для всех экранов
    /// и прежний: окно переставили, а не подняли.
    public static func moved(
        _ report: DesksReport, number: Int, to frame: CGRect, layout: DesktopLayout?, slotBounds: [SlotID: CGRect]
    ) -> DesksReport {
        guard let index = report.windows.firstIndex(where: { $0.number == number }) else { return report }
        var report = report
        report.windows[index].frame = frame
        guard let slot = SlotLookup.slot(containingCenterOf: frame, in: slotBounds), slot != report.windows[index].slot else { return report }
        report.windows[index].slot = slot
        if report.windows[index].desktopID != nil { report.windows[index].desktopID = layout?.screen(slot)?.current?.id }
        var nextOrder: [SlotID: Int] = [:]
        for index in report.windows.indices {
            let order = nextOrder[report.windows[index].slot, default: 0]
            report.windows[index].order = order
            nextOrder[report.windows[index].slot] = order + 1
        }
        return report
    }

    private static func entry(_ desktop: DesktopLayout.Desktop, apps: [AppCount]) -> DeskEntry {
        DeskEntry(id: desktop.id, number: desktop.number, isFullScreen: desktop.isFullScreen, isCurrent: desktop.isCurrent, apps: apps)
    }

    private static func ranked(_ counts: [String: Int]?) -> [AppCount] {
        (counts ?? [:])
            .map { AppCount(bundleID: $0.key, windows: $0.value) }
            .sorted { $0.windows != $1.windows ? $0.windows > $1.windows : $0.bundleID < $1.bundleID }
    }
}

extension DesksReport {
    /// Одни числа — для самопроверок и сухого прогона (без имён приложений и ключей столов).
    public struct Tally: Sendable, Equatable {
        /// Экранов, у которых есть столы.
        public var screensWithDesktops = 0
        /// Экранов, у которых известен открытый стол.
        public var screensWithOpenDesktop = 0
        /// Разных столов.
        public var desktops = 0
        /// Окон на открытых столах, на других столах, на всех столах сразу, на неизвестном столе.
        public var onOpen = 0
        public var elsewhere = 0
        public var everywhere = 0
        public var unknown = 0
    }

    public var tally: Tally {
        var tally = Tally()
        var seen = Set<String>()
        for screen in screens {
            if !screen.desktops.isEmpty { tally.screensWithDesktops += 1 }
            if screen.desktops.contains(where: \.isCurrent) { tally.screensWithOpenDesktop += 1 }
            for desk in screen.desktops {
                seen.insert(desk.id)
                let windows = desk.apps.reduce(0) { $0 + $1.windows }
                if desk.isCurrent { tally.onOpen += windows } else { tally.elsewhere += windows }
            }
            tally.everywhere += screen.everywhere.reduce(0) { $0 + $1.windows }
            tally.unknown += screen.unknown.reduce(0) { $0 + $1.windows }
        }
        tally.desktops = seen.count
        return tally
    }
}

/// Один проход «столы и окна по столам» без кэша — для сухого прогона и самопроверок: те же разметка и сборка, что у координатора.
public enum DesksReader {
    public struct Pass: Sendable, Equatable {
        public var reading: DesktopReading
        public var layout: DesktopLayout
        public var windows: [CGWindowEntry]
        public var answers: [Int: [String]]
        public var desktops: [Int: WindowDesktop]
        public var report: DesksReport
    }

    public static func read(source: any WindowSource, desktops: any DesktopSource, slots: [SlotID: DisplayGeometry]) async -> Pass {
        let reading = await desktops.reading()
        let layout = DesktopLayout.make(reading, slots: slots)
        let windows = await source.inventory()
        let ask = DesktopAnnotator.numbersToAsk(windows, layout: layout, cache: [:])
        let answers = ask.isEmpty ? [:] : await desktops.desktops(of: ask)
        let slotBounds = slots.mapValues(\.bounds)
        let marked = DesktopAnnotator.annotate(windows, layout: layout, slotBounds: slotBounds, cache: [:], asked: Set(ask), answers: answers)
        let report = DesksComposer.compose(layout: layout, windows: windows, desktops: marked.desktops, slotBounds: slotBounds)
        return Pass(reading: reading, layout: layout, windows: windows, answers: answers, desktops: marked.desktops, report: report)
    }
}
