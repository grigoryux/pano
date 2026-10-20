import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// RestorePlanner — чистая функция «что сдвинуть»: записи профиля + живые окна + экраны → план. Ничего не двигает.
//
//   • цель: тот же размер экрана → точки (`rel`), иной → доли (`frac`); затем прижим к видимой области экрана
//     (без строки меню и Dock) и к выученному минимальному размеру окна;
//   • уже на месте (положение ±2 пт, размер ±3 пт или 1 %) — не трогаем;
//   • свёрнутые и полноэкранные окна не переключаем никогда — только сообщаем;
//   • приложение не запущено — сообщаем, запускать не будем;
//   • запись, которую владелец потом сам сдвинул, — `ownerOverridden`, её не трогаем;
//   • не больше 3 применений на запись за эпоху экранов;
//   • окно без записи (чужое, незнакомое) не трогаем никогда.
// ═══════════════════════════════════════════════════════════════════════════════

/// Одно перемещение из плана.
public struct WindowMove: Sendable, Equatable {
    public enum Basis: String, Sendable, Equatable {
        /// Экран того же размера: цель взята в точках от его начала.
        case points
        /// Размер экрана изменился: цель пересчитана по долям.
        case fractions
    }

    public var recordID: UUID
    public var bundleID: String
    public var handle: WindowHandle
    public var from: CGRect
    public var to: CGRect
    public var basis: Basis
    /// Цель пришлось подрезать (видимая область экрана, минимальный размер).
    public var wasClamped: Bool

    public init(recordID: UUID, bundleID: String, handle: WindowHandle, from: CGRect, to: CGRect, basis: Basis, wasClamped: Bool) {
        self.recordID = recordID
        self.bundleID = bundleID
        self.handle = handle
        self.from = from
        self.to = to
        self.basis = basis
        self.wasClamped = wasClamped
    }
}

/// Почему сопоставленная запись не дала перемещения.
public enum PlanSkipReason: String, Sendable, Codable, Equatable, CaseIterable {
    case alreadyInPlace
    /// Окно или запись свёрнуты: состояние не переключаем.
    case minimized
    /// Окно или запись в полноэкранном режиме: состояние не переключаем.
    case fullScreen
    /// Владелец сдвинул окно после нашего применения: оставляем как есть.
    case ownerOverridden
    /// Уже три применения на эту запись в эту эпоху экранов.
    case attemptLimit
}

public struct PlanSkip: Sendable, Equatable {
    public var recordID: UUID
    public var bundleID: String
    public var reason: PlanSkipReason
    /// Окно при этом стоит у цели записи (в допуске). Нужно там, где запись пропускается по иной причине — владелец её
    /// сдвигал, исчерпаны попытки: окно может стоять на месте, и призрак на холсте не должен выглядеть «ждущим».
    /// У свёрнутых и полноэкранных окон — всегда `false`.
    public var windowAtTarget: Bool

    public init(recordID: UUID, bundleID: String, reason: PlanSkipReason, windowAtTarget: Bool = false) {
        self.recordID = recordID
        self.bundleID = bundleID
        self.reason = reason
        self.windowAtTarget = windowAtTarget
    }
}

public struct RestorePlan: Sendable, Equatable {
    public var moves: [WindowMove]
    public var skipped: [PlanSkip]
    public var pending: [PendingRecord]
    /// Живые обычные окна, для которых записи не нашлось: они остаются нетронутыми.
    public var untouchedWindows: Int
    /// С каким живым окном запись оказалась в паре (номер записи → окно) — у ВСЕХ записей сопоставления, в том числе вне
    /// `onlyRecords`: по ним координатор помнит, какое окно — то самое (запрет пары по столам его не касается).
    public var pairs: [UUID: WindowHandle]

    public init(
        moves: [WindowMove] = [], skipped: [PlanSkip] = [], pending: [PendingRecord] = [], untouchedWindows: Int = 0,
        pairs: [UUID: WindowHandle] = [:]
    ) {
        self.moves = moves
        self.skipped = skipped
        self.pending = pending
        self.untouchedWindows = untouchedWindows
        self.pairs = pairs
    }

    /// «Сдвинула бы N окон».
    public var wouldMove: Int { moves.count }

    public func skipped(_ reason: PlanSkipReason) -> Int {
        skipped.filter { $0.reason == reason }.count
    }
}

public struct PlanOptions: Sendable, Equatable {
    /// Выученные минимальные размеры окон по приложениям.
    public var minimumSizes: [String: CGSize]
    /// Сколько раз запись уже применялась в эту эпоху.
    public var attempts: [UUID: Int]
    public var maximumAttempts: Int
    /// Записи, которые владелец сам сдвинул после нашего применения.
    public var overridden: Set<UUID>
    /// Если задано — планируются только эти записи (повтор отложенных).
    public var onlyRecords: Set<UUID>?
    public var tolerance: FrameTolerance
    /// Окна, которые мы сами поставили для записи в этом запуске: запрет пары по столам их не касается (`DesktopRules.placed`).
    public var placedHandles: [UUID: WindowHandle]
    /// Номер окна оконного сервера, с которым запись была в паре на своём столе: то же окно запрет не касается (`DesktopRules.paired`).
    public var pairedNumbers: [UUID: Int]

    public init(
        minimumSizes: [String: CGSize] = [:],
        attempts: [UUID: Int] = [:],
        maximumAttempts: Int = 3,
        overridden: Set<UUID> = [],
        onlyRecords: Set<UUID>? = nil,
        tolerance: FrameTolerance = .standard,
        placedHandles: [UUID: WindowHandle] = [:],
        pairedNumbers: [UUID: Int] = [:]
    ) {
        self.minimumSizes = minimumSizes
        self.attempts = attempts
        self.maximumAttempts = maximumAttempts
        self.overridden = overridden
        self.onlyRecords = onlyRecords
        self.tolerance = tolerance
        self.placedHandles = placedHandles
        self.pairedNumbers = pairedNumbers
    }
}

public enum RestorePlanner {
    /// Наименьший размер окна, ниже которого не просим (меньше окна не отслеживаются вовсе).
    public static let floorSize = LiveWindow.minimumTrackedSize

    public static func plan(
        records: [WindowRecord],
        scan: WindowScan,
        areas: [SlotID: DisplayArea],
        options: PlanOptions = PlanOptions()
    ) -> RestorePlan {
        // Сопоставление всегда идёт по ПОЛНОМУ набору записей: иначе при повторе отложенных живое окно уже
        // возвращённой записи могло бы достаться отложенной (то же приложение, тот же размер) и уехать с места.
        // `onlyRecords` лишь ограничивает, о каких записях строится план.
        let live = scan.windows.filter(\.isTracked)
        let rules = DesktopRules.of(scan, placed: options.placedHandles, paired: options.pairedNumbers)
        let matcher = WindowMatcher(areas: areas, desktops: rules)
        let result = matcher.match(records: records, live: live)
        func isPlanned(_ index: Int) -> Bool {
            options.onlyRecords.map { $0.contains(records[index].id) } ?? true
        }

        var plan = RestorePlan()
        plan.untouchedWindows = result.unmatchedLive.count
        for pair in result.pairs { plan.pairs[records[pair.record].id] = live[pair.live].handle }

        for pair in result.pairs where isPlanned(pair.record) {
            let record = records[pair.record]
            let window = live[pair.live]
            if options.overridden.contains(record.id) {
                plan.skipped.append(PlanSkip(
                    recordID: record.id, bundleID: record.bundleID, reason: .ownerOverridden,
                    windowAtTarget: Self.standsAtTarget(window, record: record, areas: areas, options: options)
                ))
                continue
            }
            if (options.attempts[record.id] ?? 0) >= options.maximumAttempts {
                plan.skipped.append(PlanSkip(
                    recordID: record.id, bundleID: record.bundleID, reason: .attemptLimit,
                    windowAtTarget: Self.standsAtTarget(window, record: record, areas: areas, options: options)
                ))
                continue
            }
            if window.isFullScreen || record.isFullScreen {
                plan.skipped.append(PlanSkip(recordID: record.id, bundleID: record.bundleID, reason: .fullScreen))
                continue
            }
            if window.isMinimized || record.isMinimized {
                plan.skipped.append(PlanSkip(recordID: record.id, bundleID: record.bundleID, reason: .minimized))
                continue
            }
            guard let area = areas[record.placement.slot] else {
                plan.pending.append(PendingRecord(recordID: record.id, bundleID: record.bundleID, reason: .displayMissing))
                continue
            }
            let raw = record.placement.target(onDisplay: area.bounds)
            let minimum = Self.minimumSize(for: record.bundleID, options: options)
            let target = clamp(raw, to: area.visibleFrame, minimumSize: minimum)
            // Окно, уже стоящее там, где записано (даже частично за краем экрана, как поставил владелец), не двигаем:
            // прижим нужен, когда геометрия изменилась, а не для того, чтобы спорить с расстановкой владельца.
            if options.tolerance.isWithin(window.frame, of: target) || options.tolerance.isWithin(window.frame, of: raw) {
                plan.skipped.append(PlanSkip(recordID: record.id, bundleID: record.bundleID, reason: .alreadyInPlace, windowAtTarget: true))
                continue
            }
            let sameSize = abs(area.bounds.width - record.placement.displaySize.width) <= Placement.sameSizeTolerance
                && abs(area.bounds.height - record.placement.displaySize.height) <= Placement.sameSizeTolerance
            plan.moves.append(
                WindowMove(
                    recordID: record.id,
                    bundleID: record.bundleID,
                    handle: window.handle,
                    from: window.frame,
                    to: target,
                    basis: sameSize ? .points : .fractions,
                    wasClamped: !Self.approximatelyEqual(raw, target)
                )
            )
        }

        for index in result.unmatchedRecords where isPlanned(index) {
            let record = records[index]
            let (reason, desktop) = pendingReason(for: record, scan: scan, areas: areas)
            plan.pending.append(PendingRecord(recordID: record.id, bundleID: record.bundleID, reason: reason, desktop: desktop))
        }
        return plan
    }

    /// Прижим цели: размер не больше видимой области, но не меньше минимального; затем сдвиг внутрь видимой области.
    public static func clamp(_ target: CGRect, to visible: CGRect, minimumSize: CGSize) -> CGRect {
        let width = max(min(target.width, visible.width), minimumSize.width)
        let height = max(min(target.height, visible.height), minimumSize.height)
        return CGRect(origin: target.origin, size: CGSize(width: width, height: height)).shifted(inside: visible)
    }

    /// Окно сейчас у цели записи, как его проверил бы план (цель, прижатая к видимой области, или сырая цель записи).
    private static func standsAtTarget(_ window: LiveWindow, record: WindowRecord, areas: [SlotID: DisplayArea], options: PlanOptions) -> Bool {
        guard !window.isMinimized, !window.isFullScreen, !record.isMinimized, !record.isFullScreen,
              let area = areas[record.placement.slot]
        else { return false }
        let raw = record.placement.target(onDisplay: area.bounds)
        let target = clamp(raw, to: area.visibleFrame, minimumSize: minimumSize(for: record.bundleID, options: options))
        return options.tolerance.isWithin(window.frame, of: target) || options.tolerance.isWithin(window.frame, of: raw)
    }

    private static func minimumSize(for bundleID: String, options: PlanOptions) -> CGSize {
        let learned = options.minimumSizes[bundleID] ?? .zero
        return CGSize(width: max(floorSize.width, learned.width), height: max(floorSize.height, learned.height))
    }

    private static func approximatelyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    /// Почему запись ждёт. Со столами опроса (точный источник, надёжно) и известным столом записи: стол существует, не открыт и на
    /// нём сейчас есть окно этого приложения — «на столе N» (номер — среди обычных столов экрана, которому стол принадлежит СЕЙЧАС);
    /// иначе — «окно не найдено, ждём его». Без столов — как раньше: окно знает только оконный сервер — «другой стол».
    static func pendingReason(for record: WindowRecord, scan: WindowScan, areas: [SlotID: DisplayArea]) -> (PendingReason, PendingDesktop?) {
        if areas[record.placement.slot] == nil { return (.displayMissing, nil) }
        if !scan.runningBundleIDs.contains(record.bundleID) { return (.appNotRunning, nil) }
        if scan.unresponsiveBundleIDs.contains(record.bundleID) { return (.appUnresponsive, nil) }
        if let layout = scan.reliableLayout, let desktopID = record.desktopID {
            guard layout.contains(desktopID), !layout.isOpen(desktopID) else { return (.noMatch, nil) }
            let hasWindow = scan.cgOnly.contains { $0.bundleID == record.bundleID && $0.desktop == .on(desktopID) }
                || scan.windows.contains { $0.bundleID == record.bundleID && $0.desktop == .on(desktopID) }
            guard hasWindow else { return (.noMatch, nil) }
            let slot = layout.owner(of: desktopID) ?? (layout.sharedAcrossScreens ? record.placement.slot : nil)
            if let slot, let number = layout.screen(slot)?.desktops.first(where: { $0.id == desktopID })?.number {
                return (.otherDesktop, PendingDesktop(slot: slot, number: number, id: desktopID))
            }
            return (.windowNotVisible, nil)  // стол программы во весь экран: номера у него нет
        }
        let hiddenFromAccessibility = scan.cgOnly.contains { $0.bundleID == record.bundleID && $0.classification != .nonStandard }
        return (hiddenFromAccessibility ? .windowNotVisible : .noMatch, nil)
    }
}
