import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// WindowCoordinator — собирает слой окон. Читает фазы слоя экранов, события рабочего стола и сна, следит за
// окнами и возвращает их на места.
//
//   • `.unstable` — снимки замораживаются НЕМЕДЛЕННО (до того, как macOS сгребёт окна), идущий проход прерывается;
//   • `.verified(эпоха)` — через небольшую паузу строится план восстановления; в режиме тени он только пишется в
//     журнал (`window.shadow {would_move, pending, skipped}`), в активном применяется;
//   • снимки профиля — только когда открыт `CaptureGate`: дешёвая сводка раз в 2 с, опрос Accessibility после
//     5 с покоя и без перетаскивания;
//   • отложенные записи повторяются по смене стола (+400 мс), запуску приложения (+1,5 с), пробуждению;
//   • всё, что записано в окна, идёт в журнал отмены последнего восстановления.
//
// ⛔ Двигать окна можно только через порт `WindowMover`. В режиме тени и при сухом прогоне он не вызывается вовсе.
// ⛔ В журнал и статус не попадают имена приложений и заголовки окон — только числа и короткие метки.
// ═══════════════════════════════════════════════════════════════════════════════

public actor WindowCoordinator {
    private enum Origin: String {
        case verified
        case pending
        case verification
        case manual
    }

    private struct Landed {
        var handle: WindowHandle
        var frame: CGRect
        var at: Duration
    }

    /// Что считается в пределах одной эпохи экранов: сколько раз применяли запись, что владелец уже сдвинул сам,
    /// куда мы поставили окна. Новая эпоха — всё с нуля.
    private struct EpochState {
        var attempts: [UUID: Int] = [:]
        var overridden: Set<UUID> = []
        var landed: [UUID: Landed] = [:]
    }

    /// Фоновая задача, спящая до `at`: пауза перед восстановлением, повтор отложенных, проверка после применения.
    private struct Wakeup {
        var task: Task<Void, Never>
        var at: Duration
    }

    private struct UndoEntry {
        var recordID: UUID
        var handle: WindowHandle
        var original: CGRect
        var landed: CGRect
    }

    // MARK: Зависимости

    private let source: any WindowSource
    private let mover: any WindowMover
    private let permission: any PermissionProbe
    private let drag: any DragProbe
    private let areaProvider: any DisplayAreaProvider
    private let store: WindowsStore
    private let events: any EventSink
    private let time: TimeSource
    private let startDate: Date
    private let settings: WindowSettings

    // MARK: Состояние

    private var mode: WindowMode
    private var document: WindowsDocument
    private var storeWritable: Bool

    private var gate: CaptureGate
    private var cadence = CaptureCadence()
    private var collapse = CollapseDetector()
    private var updater = ProfileUpdater()
    private var ledger = PendingLedger()

    private var phase: DisplayPhase?
    private var epoch: DisplayEpoch?
    /// Растёт при каждой новой фазе экранов; проход, начатый при другом значении, прерывается.
    private var generation = 0
    private var epochState = EpochState()
    private var epochStateNumber: Int?
    private var undoJournal: [UndoEntry] = []
    private var undoEpoch: Int?
    private var lastRestore: RestoreSummary?

    private var permissionTrusted = false
    private var permissionCheckedAt: Duration?
    private var passRunning = false
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var scanRunning = false
    private var restoreTimer: Wakeup?
    private var retryTimer: Wakeup?
    private var verifyTimer: Wakeup?

    private let statusContinuation: AsyncStream<WindowStatus>.Continuation
    /// Состояние для интерфейса при каждом изменении (только числа). Хранится последнее значение.
    public nonisolated let statuses: AsyncStream<WindowStatus>

    // MARK: Создание

    /// - Parameters:
    ///   - mode: `.shadow` по умолчанию — ничего не двигаем, только пишем в журнал, что сделали бы.
    ///   - clock: любые часы с `Duration` (в программе `ContinuousClock`, в тестах `ManualClock`).
    ///   - startDate: настенное время начала работы; нужно для отметок в профиле и журнале (в тестах задаётся).
    public init(
        source: any WindowSource,
        mover: any WindowMover,
        permission: any PermissionProbe,
        drag: any DragProbe,
        areas: any DisplayAreaProvider = BoundsDisplayAreas(),
        store: WindowsStore,
        events: any EventSink = NullEventSink(),
        clock: some Clock<Duration>,
        mode: WindowMode = .shadow,
        settings: WindowSettings = WindowSettings(),
        startDate: Date = Date()
    ) {
        self.source = source
        self.mover = mover
        self.permission = permission
        self.drag = drag
        self.areaProvider = areas
        self.store = store
        self.events = events
        self.time = TimeSource(clock)
        self.startDate = startDate
        self.settings = settings
        self.mode = mode

        let loaded = store.load(now: startDate)
        self.document = loaded.document
        self.storeWritable = loaded.isWritable
        switch loaded {
        case .corrupt:
            events.record(LogEvent("window.store", ["state": "corrupt"], at: startDate))
        case .recoveredFromBackup:
            events.record(LogEvent("window.store", ["state": "recovered_from_backup"], at: startDate))
        case .newerSchema(let found):
            events.record(LogEvent("window.store", ["state": "newer_schema", "found": .int(found)], at: startDate))
        case .fresh, .loaded:
            break
        }

        var gate = CaptureGate()
        gate.systemAwake(since: .zero)
        self.gate = gate

        let (stream, continuation) = AsyncStream<WindowStatus>.makeStream(of: WindowStatus.self, bufferingPolicy: .bufferingNewest(1))
        self.statuses = stream
        self.statusContinuation = continuation
    }

    // MARK: Работа

    /// Основной цикл: читает фазы экранов и события, раз в `tickInterval` берёт сводку окон. Возвращается, когда
    /// оба потока закончились или задачу отменили.
    public func run(phases: AsyncStream<DisplayPhase>, triggers: AsyncStream<WindowTrigger>) async {
        await refreshPermission(force: true)
        publishStatus()
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await phase in phases { await self.handle(phase: phase) }
                return true
            }
            group.addTask {
                for await trigger in triggers { await self.handle(trigger: trigger) }
                return true
            }
            group.addTask {
                await self.tickLoop()
                return false
            }
            var finishedInputs = 0
            for await isInput in group where isInput {
                finishedInputs += 1
                if finishedInputs == 2 { group.cancelAll() }
            }
        }
        cancelBackgroundWork()
        statusContinuation.finish()
    }

    public func setMode(_ newMode: WindowMode) {
        guard newMode != mode else { return }
        mode = newMode
        log("window.mode", ["mode": .string(newMode.rawValue)])
        publishStatus()
    }

    public func status() -> WindowStatus {
        let gateStatus = gate.status(at: time.now())
        let profile = epoch.flatMap { document.profile(for: $0.fingerprint) }
        return WindowStatus(
            mode: mode,
            permission: permissionTrusted,
            epoch: epoch?.number,
            capture: gateStatus.isOpen ? .open : .closed(gateStatus.blocks),
            profileRecords: profile?.activeRecords.count ?? 0,
            hasPinned: profile?.pinned != nil,
            pendingCount: ledger.count,
            lastRestore: lastRestore,
            storeReadOnly: !storeWritable
        )
    }

    // MARK: Фазы экранов и события

    func handle(phase newPhase: DisplayPhase) {
        phase = newPhase
        generation += 1
        cancelBackgroundWork()
        cadence.invalidate()
        updater.invalidateBaseline()
        collapse.reset()
        switch newPhase {
        case .unstable:
            epoch = nil
            ledger.clear()
            gate.displaysUnstable()
            log("window.freeze", ["reason": "unstable"])
        case .degraded:
            epoch = nil
            ledger.clear()
            gate.displaysDegraded()
            log("window.freeze", ["reason": "degraded"])
        case .verified(let verified):
            if epochStateNumber != verified.number {
                epochState = EpochState()
                epochStateNumber = verified.number
                ledger.clear()  // отложенные записи прежнего набора экранов новому не нужны
            }
            epoch = verified
            gate.displaysVerified(epoch: verified.number, complete: verified.isComplete, at: time.now())
            log("window.epoch", ["epoch": .int(verified.number), "complete": .bool(verified.isComplete), "slots": .int(verified.slots.count)])
            scheduleAutoRestore()
        }
        publishStatus()
    }

    func handle(trigger: WindowTrigger) {
        let now = time.now()
        switch trigger {
        case .willSleep:
            generation += 1
            cancelBackgroundWork()
            gate.systemWillSleep()
            cadence.invalidate()
            updater.invalidateBaseline()
        case .wake:
            gate.systemAwake(since: now)
            cadence.invalidate()
            updater.invalidateBaseline()
        case .activeSpaceChanged, .appLaunched:
            break
        }
        if epoch != nil, ledger.trigger(trigger, at: now) {
            scheduleRetry()
        }
        publishStatus()
    }

    // MARK: Ритм

    private func tickLoop() async {
        var next = time.now() + settings.tickInterval
        while !Task.isCancelled {
            do { try await time.sleepUntil(next) } catch { return }
            await tick()
            let now = time.now()
            next = max(next + settings.tickInterval, now)  // отстали (сон системы) — не догоняем пачкой
        }
    }

    /// Один такт: проба права, дешёвая сводка окон, признак схлопывания, при открытых условиях — опрос.
    func tick() async {
        await refreshPermission(force: false)
        guard let epoch, case .verified = phase else {
            publishStatus()
            return
        }
        let gen = generation
        let snapshot = await source.cgSnapshot()
        guard gen == generation else { return }
        let now = time.now()

        if let signature = collapse.step(snapshot, slotBounds: epoch.slots.mapValues(\.bounds)) {
            gate.collapseDetected(at: now)
            cadence.invalidate()
            updater.invalidateBaseline()
            log("window.collapse", [
                "windows": .int(signature.windows), "from_displays": .int(signature.sourceDisplays), "locked_s": .int(Int(gate.policy.collapseLock.inSeconds)),
            ])
        }
        cadence.observe(digest: snapshot.digest, at: now)

        if gate.isOpen(at: now) {
            if cadence.shouldScan(at: now, secondsSinceLastDrag: drag.secondsSinceLastDrag()) {
                await captureNow()
            }
        } else {
            // Пока условия закрыты, прежние места окон недействительны: следующий опрос лишь запомнит их заново.
            updater.invalidateBaseline()
            cadence.invalidate()
        }
        publishStatus()
    }

    // MARK: Снимки профиля

    private func captureNow() async {
        guard let epoch, !scanRunning else { return }
        scanRunning = true
        defer { scanRunning = false }
        let gen = generation
        let scan = await source.scan()
        guard gen == generation else {
            log("window.capture_discarded", ["why": "phase_changed"])
            return
        }
        let areas = await areaProvider.areas(for: epoch)
        guard gen == generation, gate.isOpen(at: time.now()) else {
            cadence.invalidate()
            log("window.capture_discarded", ["why": "gate_closed"])
            return
        }
        applyCapture(scan: scan, areas: areas, epoch: epoch)
    }

    private func applyCapture(scan: WindowScan, areas: [SlotID: DisplayArea], epoch: DisplayEpoch) {
        let date = wallDate()
        let current = document.profile(for: epoch.fingerprint)?.lastGood ?? []
        let result = updater.update(records: current, scan: scan.windows, areas: areas, at: date)
        if result.records != current {
            let roll = settings.generationRollInterval
            document.withProfile(for: epoch.fingerprint) { $0.updateLastGood(result.records, at: date, rollInterval: roll) }
            persist()
        }
        cadence.didScan()
        log("window.capture", [
            "windows": .int(result.summary.windowsSeen), "records": .int(result.records.count), "added": .int(result.summary.added),
            "moved": .int(result.summary.moved), "bound": .int(result.summary.bound), "pruned": .int(result.summary.pruned),
            "partial": .bool(scan.deadlineHit),
        ])
    }

    /// «Сохранить окна для этого набора» (`pinned: true`) — закрепляет полный снимок; условия снимка не проверяются,
    /// это явное действие владельца, но нужен подтверждённый набор экранов. `pinned: false` — немедленно обновить
    /// «последнее хорошее», если условия открыты.
    public func saveNow(pinned: Bool) async -> SaveReport {
        guard let epoch else { return SaveReport(outcome: .displaysNotVerified) }
        guard storeWritable else { return SaveReport(outcome: .readOnlyStore) }
        guard await ensureTrusted() else { return SaveReport(outcome: .noPermission) }
        if !pinned {
            let status = gate.status(at: time.now())
            if !status.isOpen { return SaveReport(outcome: .captureClosed(status.blocks)) }
        }
        let gen = generation
        let scan = await source.scan()
        guard gen == generation else { return SaveReport(outcome: .aborted) }
        let areas = await areaProvider.areas(for: epoch)
        guard gen == generation else { return SaveReport(outcome: .aborted) }

        if pinned {
            let known = document.profile(for: epoch.fingerprint)?.lastGood ?? []
            let records = updater.snapshot(scan: scan.windows, areas: areas, knownRecords: known, at: wallDate())
            guard !records.isEmpty else { return SaveReport(outcome: .nothingToSave) }
            let date = wallDate()
            document.withProfile(for: epoch.fingerprint) { $0.pin(records, at: date) }
            persist()
            log("window.save", ["pinned": true, "records": .int(records.count)])
            publishStatus()
            return SaveReport(outcome: .saved, records: records.count)
        }
        guard gate.isOpen(at: time.now()) else { return SaveReport(outcome: .captureClosed(gate.status(at: time.now()).blocks)) }
        applyCapture(scan: scan, areas: areas, epoch: epoch)
        publishStatus()
        return SaveReport(outcome: .saved, records: document.profile(for: epoch.fingerprint)?.lastGood.count ?? 0)
    }

    /// Снять закрепление: дальше восстановление идёт по «последнему хорошему».
    @discardableResult
    public func clearPinned() -> Bool {
        guard let fingerprint = epoch?.fingerprint, document.profile(for: fingerprint)?.pinned != nil else { return false }
        document.withProfile(for: fingerprint) { $0.unpin() }
        persist()
        log("window.unpin")
        publishStatus()
        return true
    }

    /// Вернуть «последнее хорошее» на прежнее поколение (если в него попало лишнее).
    @discardableResult
    public func revertToPreviousGeneration() -> Bool {
        guard let fingerprint = epoch?.fingerprint else { return false }
        let date = wallDate()
        let reverted = document.withProfile(for: fingerprint) { $0.revertToPreviousGeneration(at: date) }
        guard reverted else { return false }
        persist()
        updater.invalidateBaseline()
        log("window.revert_generation")
        publishStatus()
        return true
    }

    // MARK: Восстановление

    private func scheduleAutoRestore() {
        guard epoch != nil else { return }
        let gen = generation
        let at = time.now() + settings.restoreSettleDelay
        restoreTimer?.task.cancel()
        restoreTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation else { return }
                _ = await performRestore(origin: .verified, dryRun: mode == .shadow)
            },
            at: at
        )
    }

    private func scheduleRetry() {
        guard let at = ledger.retryAt else { return }
        retryTimer?.task.cancel()
        let gen = generation
        retryTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation, let due = ledger.takeDue(at: time.now()) else { return }
                _ = await performRestore(origin: .pending, dryRun: mode == .shadow, only: Set(due.map(\.recordID)))
            },
            at: at
        )
    }

    private func scheduleVerification() {
        verifyTimer?.task.cancel()
        let gen = generation
        let at = time.now() + settings.verificationDelay
        verifyTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation else { return }
                _ = await performRestore(origin: .verification, dryRun: false)
            },
            at: at
        )
    }

    /// Дожидается фоновых задач, чей срок уже наступил (в том числе порождённых по ходу дела); задачи, спящие до
    /// будущего срока, не ждёт. Нужен тестам: после `ManualClock.advance` они сразу получают результат.
    func drain() async {
        var awaited = Set<Task<Void, Never>>()
        while true {
            let now = time.now()
            let due = [restoreTimer, retryTimer, verifyTimer].compactMap { $0 }.filter { $0.at <= now && !awaited.contains($0.task) }
            if due.isEmpty { return }
            for wakeup in due {
                awaited.insert(wakeup.task)
                await wakeup.task.value
            }
        }
    }

    private func endPass() {
        passRunning = false
        let waiters = idleWaiters
        idleWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Возвращается, когда никакой проход (восстановление или отмена) не идёт. Для тестов.
    func waitForIdle() async {
        if !passRunning { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func cancelBackgroundWork() {
        restoreTimer?.task.cancel()
        retryTimer?.task.cancel()
        verifyTimer?.task.cancel()
        restoreTimer = nil
        retryTimer = nil
        verifyTimer = nil
    }

    /// «Применить окна» по кнопке владельца. `dryRun: true` — только план («сдвинула бы N окон»). Явное действие
    /// не зависит от режима тени и от счётчиков прежних попыток.
    public func restoreNow(dryRun: Bool) async -> RestoreReport {
        await performRestore(origin: .manual, dryRun: dryRun)
    }

    private func performRestore(origin: Origin, dryRun: Bool, only: Set<UUID>? = nil) async -> RestoreReport {
        guard let epoch else { return RestoreReport(outcome: .displaysNotVerified) }
        guard !passRunning else {
            log("window.restore_busy", ["origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .busy)
        }
        passRunning = true
        defer { endPass() }

        let gen = generation
        guard let profile = document.profile(for: epoch.fingerprint), profile.activeLayer != nil else {
            log("window.restore_skipped", ["reason": "no_profile", "origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .noProfile)
        }
        guard await ensureTrusted() else {
            log("window.restore_skipped", ["reason": "no_permission", "origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .noPermission)
        }
        guard gen == generation else { return RestoreReport(outcome: .aborted) }
        let scan = await source.scan()
        guard gen == generation else { return RestoreReport(outcome: .aborted) }
        let areas = await areaProvider.areas(for: epoch)
        guard gen == generation else { return RestoreReport(outcome: .aborted) }

        if origin == .manual {
            epochState = EpochState()  // явное действие: счётчики и «владелец сдвинул» забываются
        } else {
            detectOwnerOverrides(in: scan)
        }
        let options = PlanOptions(
            minimumSizes: document.minimumSizes,
            attempts: epochState.attempts,
            maximumAttempts: settings.maximumAppliesPerEpoch,
            overridden: epochState.overridden,
            onlyRecords: only
        )
        let plan = RestorePlanner.plan(records: profile.activeRecords, scan: scan, areas: areas, options: options)
        ledger.update(covering: only, with: plan.pending)
        var report = RestoreReport(outcome: dryRun ? .dryRun : .applied, plan: plan)

        if dryRun {
            log("window.shadow", [
                "origin": .string(origin.rawValue), "epoch": .int(epoch.number), "would_move": .int(plan.wouldMove),
                "pending": .int(plan.pending.count), "skipped": .int(plan.skipped.count), "untouched": .int(plan.untouchedWindows),
            ])
            lastRestore = summary(origin: origin, dryRun: true, report: report, plan: plan, aborted: false)
            publishStatus()
            return report
        }

        // Применение. Условия снимка закрыты, пока идёт проход и ещё 10 с после него.
        gate.restoreStarted()
        updater.invalidateBaseline()
        cadence.invalidate()
        var aborted = false
        var journal: [UndoEntry] = []
        for move in plan.moves {
            if gen != generation {
                aborted = true
                break
            }
            let result = await mover.move(MoveRequest(handle: move.handle, target: move.to))
            epochState.attempts[move.recordID, default: 0] += 1
            switch result.outcome {
            case .moved: report.moved += 1
            case .clamped: report.clamped += 1
            case .refused: report.refused += 1
            case .appUnresponsive: report.unresponsive += 1
            }
            if result.outcome == .moved || result.outcome == .clamped {
                let landedFrame = result.finalFrame ?? move.to
                journal.append(UndoEntry(recordID: move.recordID, handle: move.handle, original: move.from, landed: landedFrame))
                epochState.landed[move.recordID] = Landed(handle: move.handle, frame: landedFrame, at: time.now())
                if result.outcome == .clamped {
                    learnMinimumSize(bundleID: move.bundleID, requested: move.to.size, final: landedFrame.size)
                }
            }
        }
        gate.restoreFinished(at: time.now())
        mergeJournal(journal, origin: origin, epoch: epoch.number)

        if aborted { report.outcome = .aborted }
        log("window.restore", [
            "origin": .string(origin.rawValue), "epoch": .int(epoch.number), "planned": .int(plan.wouldMove),
            "moved": .int(report.moved), "clamped": .int(report.clamped), "refused": .int(report.refused),
            "unresponsive": .int(report.unresponsive), "skipped": .int(plan.skipped.count), "pending": .int(plan.pending.count),
            "aborted": .bool(aborted),
        ])
        lastRestore = summary(origin: origin, dryRun: false, report: report, plan: plan, aborted: aborted)
        if !aborted, plan.wouldMove > 0 { scheduleVerification() }
        publishStatus()
        return report
    }

    /// Окно, ушедшее с места, куда мы его поставили: если за это время мышью тащили окно или прошло больше
    /// `systemSettleWindow`, это владелец — запись больше не трогаем в эту эпоху. Иначе ушло само: поставим снова.
    private func detectOwnerOverrides(in scan: WindowScan) {
        guard !epochState.landed.isEmpty else { return }
        let now = time.now()
        let dragIdle = drag.secondsSinceLastDrag()
        let byHandle = Dictionary(scan.windows.map { ($0.handle, $0) }, uniquingKeysWith: { first, _ in first })
        for (recordID, landed) in epochState.landed where !epochState.overridden.contains(recordID) {
            guard let window = byHandle[landed.handle] else { continue }
            if FrameTolerance.standard.isWithin(window.frame, of: landed.frame) { continue }
            let sinceLanding = (now - landed.at).inSeconds
            if dragIdle < sinceLanding || sinceLanding > settings.systemSettleWindow.inSeconds {
                epochState.overridden.insert(recordID)
                log("window.owner_override", ["epoch": .int(epoch?.number ?? 0)])
            }
        }
    }

    /// Приложение не дало уменьшить окно до запрошенного размера — запоминаем его минимум.
    private func learnMinimumSize(bundleID: String, requested: CGSize, final: CGSize) {
        var minimum = document.minimumSizes[bundleID] ?? .zero
        var changed = false
        if final.width > requested.width + FrameTolerance.standard.sizeSlack(for: requested.width) {
            minimum.width = max(minimum.width, final.width)
            changed = true
        }
        if final.height > requested.height + FrameTolerance.standard.sizeSlack(for: requested.height) {
            minimum.height = max(minimum.height, final.height)
            changed = true
        }
        guard changed, minimum != document.minimumSizes[bundleID] else { return }
        document.minimumSizes[bundleID] = minimum
        persist()
    }

    /// Журнал отмены относится к последнему восстановлению: проверка и повтор отложенных дополняют его, новое
    /// восстановление начинает заново. У записи, окно которой двигали несколько раз, остаётся самое первое место.
    private func mergeJournal(_ entries: [UndoEntry], origin: Origin, epoch: Int) {
        guard !entries.isEmpty else { return }  // проход ничего не сдвинул — прежний журнал остаётся
        let continuation = (origin == .verification || origin == .pending) && undoEpoch == epoch
        var merged = continuation ? undoJournal : []
        for entry in entries {
            if let index = merged.firstIndex(where: { $0.recordID == entry.recordID }) {
                merged[index].landed = entry.landed
            } else {
                merged.append(entry)
            }
        }
        undoJournal = merged
        undoEpoch = epoch
    }

    private func summary(origin: Origin, dryRun: Bool, report: RestoreReport, plan: RestorePlan, aborted: Bool) -> RestoreSummary {
        RestoreSummary(
            at: wallDate(), origin: origin.rawValue, dryRun: dryRun, wouldMove: plan.wouldMove,
            moved: report.moved, clamped: report.clamped, refused: report.refused, unresponsive: report.unresponsive,
            skipped: plan.skipped.count, pending: plan.pending.count, aborted: aborted
        )
    }

    // MARK: Отмена

    /// «Отменить»: возвращает окна, сдвинутые последним восстановлением, на прежние места. Окно, которое с тех пор
    /// двигали (или которого уже нет), не трогается.
    public func undoLastRestore() async -> UndoReport {
        guard !undoJournal.isEmpty else { return UndoReport(outcome: .nothingToUndo) }
        guard !passRunning else { return UndoReport(outcome: .busy) }
        guard await ensureTrusted() else { return UndoReport(outcome: .noPermission) }
        passRunning = true
        defer { endPass() }

        verifyTimer?.task.cancel()
        verifyTimer = nil
        let gen = generation
        let scan = await source.scan()
        var report = UndoReport(outcome: .undone)
        guard gen == generation else { return report }
        gate.restoreStarted()
        updater.invalidateBaseline()
        cadence.invalidate()
        let byHandle = Dictionary(scan.windows.map { ($0.handle, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in undoJournal.reversed() {
            if gen != generation { break }
            guard let window = byHandle[entry.handle], FrameTolerance.standard.isWithin(window.frame, of: entry.landed) else {
                report.skipped += 1
                continue
            }
            let result = await mover.move(MoveRequest(handle: entry.handle, target: entry.original))
            if result.outcome == .moved || result.outcome == .clamped {
                report.restored += 1
            } else {
                report.failed += 1
            }
            epochState.overridden.insert(entry.recordID)  // отменённое само не повторяется
            epochState.landed[entry.recordID] = nil
        }
        gate.restoreFinished(at: time.now())
        undoJournal = []
        undoEpoch = nil
        log("window.undo", ["restored": .int(report.restored), "skipped": .int(report.skipped), "failed": .int(report.failed)])
        publishStatus()
        return report
    }

    // MARK: Вспомогательное

    private func refreshPermission(force: Bool) async {
        let now = time.now()
        if !force, let checked = permissionCheckedAt {
            let interval = permissionTrusted ? settings.permissionRecheckWhenTrusted : settings.permissionRecheckWhenUntrusted
            if now - checked < interval { return }
        }
        permissionCheckedAt = now
        let trusted = await permission.isTrusted()
        if trusted != permissionTrusted { log("window.permission", ["trusted": .bool(trusted)]) }
        permissionTrusted = trusted
        gate.setPermission(trusted)
    }

    private func ensureTrusted() async -> Bool {
        if permissionTrusted { return true }
        await refreshPermission(force: true)
        return permissionTrusted
    }

    private func persist() {
        guard storeWritable else {
            log("window.store_readonly")
            return
        }
        do {
            try store.save(document)
        } catch {
            log("window.store_error", ["error": .string(String(describing: error))])
        }
    }

    private func wallDate() -> Date {
        startDate.addingTimeInterval(time.now().inSeconds)
    }

    private func log(_ kind: String, _ fields: [String: LogValue] = [:]) {
        events.record(LogEvent(kind, fields, at: wallDate()))
    }

    private func publishStatus() {
        statusContinuation.yield(status())
    }
}
