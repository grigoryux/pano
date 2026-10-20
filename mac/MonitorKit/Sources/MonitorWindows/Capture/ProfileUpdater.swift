import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// ProfileUpdater — как «последнее хорошее» меняется со временем: ДЕЛЬТАМИ, а не снимками.
//
//   • Первый доверенный снимок (профиль пуст) записывает все окна.
//   • Дальше место записи меняется только у окна, которое мы САМИ видели сдвинувшимся между двумя опросами при
//     открытых условиях снимка. Окно, которое просто стоит не там (его сгребла система, пока снимки были закрыты),
//     запись не портит.
//   • Окно, которого нет в опросе (другой стол, свёрнуто, приложение занято), из профиля НЕ удаляется: пропавшее
//     окно ≠ закрытое окно. Привязка «окно ↔ запись» и память «это окно мы уже видели» живут, пока жив процесс
//     (не дольше суток без встречи): вернувшееся окно не «новое» и не получает второй записи на случайном месте.
//     Давно не виденные записи без окна вытесняются по сроку (`retention`), а не по одному опросу.
//   • Новое окно (никогда не виденное, появилось между опросами и не похоже ни на одну запись) записывается там,
//     где появилось.
//
// Связь «живое окно ↔ запись» держится в памяти по `WindowHandle` и восстанавливается сопоставлением (тот же
// `WindowMatcher` с тем же запретом пары по рабочим столам, что и при возвращении). Когда условия снимка закрываются,
// `invalidateBaseline()` сбрасывает память о прежних МЕСТАХ: следующий опрос лишь запоминает их, не записывая.
//
// Стол записи (`desktopID`) следует за своим окном, когда стол окна известен по надёжным столам опроса; опрос, где стол
// неизвестен, стол записи не стирает.
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfileUpdater: Sendable, Equatable {
    struct Policy: Sendable, Equatable {
        /// Запись, которую не видели дольше срока и которая не привязана к живому окну, вытесняется.
        var retention: TimeInterval = 60 * 24 * 3600
        var maximumRecords = 400
        /// После стольких смен заголовка у одного окна заголовок считается «летучим».
        var volatileAfterTitleChanges = 2
        /// Как часто обновлять «видели в последний раз» у стоящих на месте окон.
        var lastSeenRefresh: TimeInterval = 24 * 3600
        /// Сколько помним привязку и «уже виденное» окно, которого нет в опросах (процесс при этом жив). Не больше срока,
        /// на который источник окон сохраняет хэндлы (`WindowHandle.hiddenLifetime`): привязка к хэндлу, который источник
        /// уже забыл, никогда не оживёт и держала бы запись занятой, а вернувшееся окно получило бы вторую запись.
        var bindingMemory: TimeInterval = WindowHandle.hiddenLifetime.inSeconds
        var tolerance: FrameTolerance = .standard
    }

    struct Summary: Sendable, Equatable {
        var windowsSeen = 0
        var added = 0
        var moved = 0
        /// Живые окна, привязанные к уже имеющимся записям (место не менялось).
        var bound = 0
        var pruned = 0
    }

    struct Observation: Sendable, Equatable {
        var frame: CGRect
        var slot: SlotID?
    }

    private struct Binding: Sendable, Equatable {
        var recordID: UUID
        var lastSeen: Date
    }

    var policy: Policy
    private var bindings: [WindowHandle: Binding] = [:]
    /// Окна, которые мы хоть раз видели при открытых условиях (процесс жив).
    private var knownHandles: [WindowHandle: Date] = [:]
    private var baseline: [WindowHandle: Observation] = [:]
    private var baselineValid = false
    private var titleChanges: [WindowHandle: Int] = [:]

    init(policy: Policy = Policy()) {
        self.policy = policy
    }

    /// Условия снимка закрывались, экраны менялись или мы сами двигали окна: прежние места недействительны.
    mutating func invalidateBaseline() {
        baseline = [:]
        baselineValid = false
    }

    var hasBaseline: Bool { baselineValid }

    /// К какой записи «последнего хорошего» привязано живое окно (`nil` — ни к какой).
    func recordID(boundTo handle: WindowHandle) -> UUID? {
        bindings[handle]?.recordID
    }

    // MARK: Дельты

    /// - Parameter alivePIDs: процессы, которые сейчас запущены; привязки окон завершённых процессов забываются.
    ///   `nil` — не известно, ничего не забываем по этому признаку.
    ///   `desktops` — запрет пары по рабочим столам при перепривязке записей (по надёжным столам опроса; `nil` — запретов нет).
    mutating func update(
        records current: [WindowRecord],
        scan: [LiveWindow],
        areas: [SlotID: DisplayArea],
        alivePIDs: Set<Int32>? = nil,
        at date: Date,
        desktops: DesktopRules? = nil
    ) -> (records: [WindowRecord], summary: Summary) {
        var summary = Summary()
        let slotBounds = areas.mapValues(\.bounds)
        let tracked = scan.filter(\.isTracked)
        summary.windowsSeen = tracked.count

        var observations: [WindowHandle: Observation] = [:]
        for window in tracked {
            observations[window.handle] = Observation(
                frame: window.frame,
                slot: SlotLookup.slot(containingCenterOf: window.frame, in: slotBounds)
            )
        }

        var records = current
        var indexByID: [UUID: Int] = [:]
        for (index, record) in records.enumerated() { indexByID[record.id] = index }
        let liveHandles = Set(observations.keys)
        forgetStaleHandles(liveHandles: liveHandles, existingRecords: Set(indexByID.keys), alivePIDs: alivePIDs, at: date)
        let hadBaseline = baselineValid
        let previouslyKnown = knownHandles  // «никогда не виденное» проверяется ДО того, как этот опрос запишет свои окна
        for handle in liveHandles { knownHandles[handle] = date }

        // Первый доверенный снимок: профиль пуст — записываем всё, что видим.
        if records.isEmpty {
            for window in tracked {
                guard let slot = observations[window.handle]?.slot, let bounds = slotBounds[slot] else { continue }
                let record = Self.makeRecord(window, slot: slot, bounds: bounds, volatile: false, date: date)
                records.append(record)
                bindings[window.handle] = Binding(recordID: record.id, lastSeen: date)
                summary.added += 1
            }
            baseline = observations
            baselineValid = true
            return (records, summary)
        }

        // 1) Окна, уже привязанные к записям: обновляем опознавательные признаки, место — только если окно двигалось.
        var unbound: [LiveWindow] = []
        for window in tracked {
            guard let binding = bindings[window.handle], let index = indexByID[binding.recordID] else {
                unbound.append(window)
                continue
            }
            bindings[window.handle]?.lastSeen = date
            refreshMetadata(&records[index], from: window, date: date)
            guard hadBaseline,
                  let before = baseline[window.handle],
                  let now = observations[window.handle],
                  Self.didMove(before, now, policy.tolerance),
                  !window.isFullScreen, !window.isMinimized,
                  let slot = now.slot, let bounds = slotBounds[slot]
            else { continue }
            records[index].placement = Placement(frame: window.frame, slot: slot, displayBounds: bounds)
            records[index].lastSeen = date
            summary.moved += 1
        }

        // 2) Остальные окна: сопоставляем со свободными записями (теми, что не привязаны ни к одному живому процессу).
        //    Привязка места не меняет — окно, стоящее не там, остаётся кандидатом на возвращение, а не новым
        //    «хорошим» местом.
        var leftover: [LiveWindow] = unbound
        let taken = Set(bindings.values.map(\.recordID))
        let freeIndexes = records.indices.filter { !taken.contains(records[$0].id) }
        if !unbound.isEmpty, !freeIndexes.isEmpty {
            let freeRecords = freeIndexes.map { records[$0] }
            let result = WindowMatcher(areas: areas, desktops: desktops).match(records: freeRecords, live: unbound)
            for pair in result.pairs {
                let window = unbound[pair.live]
                let index = freeIndexes[pair.record]
                bindings[window.handle] = Binding(recordID: records[index].id, lastSeen: date)
                refreshMetadata(&records[index], from: window, date: date)
                summary.bound += 1
            }
            leftover = result.unmatchedLive.map { unbound[$0] }
        }

        // 3) Новые окна: записываем, только если окно НИКОГДА не видели или видели, как оно сдвинулось (при
        //    действующей памяти о прежних местах). Окна, найденные при первом опросе после сброса, ничего не
        //    записывают: они могли быть сгребены системой. Окно, вернувшееся с другого стола, не «новое».
        for window in leftover {
            guard hadBaseline,
                  let now = observations[window.handle],
                  let slot = now.slot, let bounds = slotBounds[slot]
            else { continue }
            let appeared = previouslyKnown[window.handle] == nil
            let moved = baseline[window.handle].map { Self.didMove($0, now, policy.tolerance) } ?? false
            guard appeared || moved else { continue }
            let record = Self.makeRecord(
                window, slot: slot, bounds: bounds,
                volatile: (titleChanges[window.handle] ?? 0) >= policy.volatileAfterTitleChanges,
                date: date
            )
            records.append(record)
            bindings[window.handle] = Binding(recordID: record.id, lastSeen: date)
            summary.added += 1
        }

        // 4) Вытеснение давно не виденных записей без живого окна.
        for index in records.indices where records[index].lastSeen.timeIntervalSince1970 <= 0 {
            records[index].lastSeen = date  // дата неизвестна (старый файл): отсчёт идёт с этого опроса
        }
        let attached = Set(bindings.values.map(\.recordID))
        let horizon = date.addingTimeInterval(-policy.retention)
        let before = records.count
        records.removeAll { !attached.contains($0.id) && $0.lastSeen < horizon }
        if records.count > policy.maximumRecords {
            let excess = records.count - policy.maximumRecords
            let victims = records.filter { !attached.contains($0.id) }
                .sorted { $0.lastSeen < $1.lastSeen }
                .prefix(excess)
                .map(\.id)
            let doomed = Set(victims)
            records.removeAll { doomed.contains($0.id) }
        }
        summary.pruned = before - records.count

        baseline = observations
        baselineValid = true
        return (records, summary)
    }

    /// Забывает привязки и «виденные» окна завершённых процессов, давно не встречавшиеся и привязанные к исчезнувшим
    /// записям. Окно, которого просто нет в этом опросе (другой стол, приложение занято), НЕ забывается.
    private mutating func forgetStaleHandles(liveHandles: Set<WindowHandle>, existingRecords: Set<UUID>, alivePIDs: Set<Int32>?, at date: Date) {
        let horizon = date.addingTimeInterval(-policy.bindingMemory)
        bindings = bindings.filter { handle, binding in
            existingRecords.contains(binding.recordID)
                && (alivePIDs?.contains(handle.pid) ?? true)
                && (liveHandles.contains(handle) || binding.lastSeen >= horizon)
        }
        knownHandles = knownHandles.filter { handle, seen in
            (alivePIDs?.contains(handle.pid) ?? true) && (liveHandles.contains(handle) || seen >= horizon)
        }
        titleChanges = titleChanges.filter { liveHandles.contains($0.key) }
    }

    // MARK: Полный снимок (закрепление)

    /// Записи обо всех обычных окнах, которые видны сейчас. Отметку «заголовок летучий» берёт у привязанных записей.
    func snapshot(
        scan: [LiveWindow],
        areas: [SlotID: DisplayArea],
        knownRecords: [WindowRecord],
        at date: Date
    ) -> [WindowRecord] {
        let slotBounds = areas.mapValues(\.bounds)
        let known = Dictionary(knownRecords.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [WindowRecord] = []
        for window in scan where window.isTracked {
            guard let slot = SlotLookup.slot(containingCenterOf: window.frame, in: slotBounds), let bounds = slotBounds[slot] else { continue }
            let volatile = (bindings[window.handle].flatMap { known[$0.recordID]?.titleVolatile } ?? false)
                || (titleChanges[window.handle] ?? 0) >= policy.volatileAfterTitleChanges
            result.append(Self.makeRecord(window, slot: slot, bounds: bounds, volatile: volatile, date: date))
        }
        return result
    }

    // MARK: Вспомогательное

    private mutating func refreshMetadata(_ record: inout WindowRecord, from window: LiveWindow, date: Date) {
        if window.title != record.title {
            let count = (titleChanges[window.handle] ?? 0) + 1
            titleChanges[window.handle] = count
            if count >= policy.volatileAfterTitleChanges { record.titleVolatile = true }
            record.title = window.title
        }
        record.docURL = window.docURL
        record.ordinal = window.ordinal
        record.isMinimized = window.isMinimized
        record.isFullScreen = window.isFullScreen
        // Стол записи следует за окном; «на всех столах» — у записи стола нет; неизвестный стол прежний не стирает.
        switch window.desktop {
        case .on(let id): record.desktopID = id
        case .all: record.desktopID = nil
        case .none, .unknown: break
        }
        if date.timeIntervalSince(record.lastSeen) >= policy.lastSeenRefresh { record.lastSeen = date }
    }

    private static func didMove(_ before: Observation, _ now: Observation, _ tolerance: FrameTolerance) -> Bool {
        before.slot != now.slot || !tolerance.isWithin(now.frame, of: before.frame)
    }

    private static func makeRecord(_ window: LiveWindow, slot: SlotID, bounds: CGRect, volatile: Bool, date: Date) -> WindowRecord {
        WindowRecord(
            bundleID: window.bundleID,
            title: window.title,
            titleVolatile: volatile,
            docURL: window.docURL,
            ordinal: window.ordinal,
            isMinimized: window.isMinimized,
            isFullScreen: window.isFullScreen,
            placement: Placement(frame: window.frame, slot: slot, displayBounds: bounds),
            lastSeen: date,
            desktopID: desktopID(of: window)
        )
    }

    /// Стол новой записи — стол окна, если он известен и один.
    static func desktopID(of window: LiveWindow) -> String? {
        if case .on(let id) = window.desktop { return id }
        return nil
    }
}
