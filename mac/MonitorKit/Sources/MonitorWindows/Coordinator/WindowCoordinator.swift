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
//     5 с покоя и без перетаскивания; если за время опроса окна сдвинулись — опрос выбрасывается;
//   • отложенные записи повторяются по смене стола (+400 мс), запуску приложения (+1,5 с), пробуждению;
//   • открытый рабочий стол сменился за время опроса настоящего прохода — проход ничего не двигает (окна опроса с разных столов) и
//     сам повторяется через 0,5 с; «Вернуть» в таком случае — отказ словами;
//   • всё, что записано в окна, идёт в журнал отмены последнего восстановления (он живёт в пределах набора экранов);
//   • «призраки» для холста (`ghosts()`): записи активного слоя профиля и их состояние (на месте / сдвинет / ждёт) по
//     последнему плану или опросу, без нового живого опроса; владелец переносит призрака (`movePlacement`) и убирает
//     профиль набора (`deleteProfile`) — координатор держит документ в памяти и сам перезаписывает файл целиком;
//   • рабочие столы (`desks()`): каждый такт — раскладка столов (дёшево: доли миллисекунды); пока открыто окно программы
//     (`setDesksWatched`) — ещё полная опись оконного сервера и столы окон (с кэшем по номеру окна): приложения по столам и окна
//     для холста. Смена стола — пересчёт сразу и ещё раз через 0,5 с. Любая смена — `desksRevision` растёт; опрос Accessibility для
//     столов не нужен. Источник столов пишется в журнал (`window.desktops`) при запуске и при смене источника;
//   • «Перенести» (`adoptArrangements`): расстановки прежнего набора экранов — копиями в подтверждённый набор без своих; окна не
//     двигаются, автовозврат этого подтверждения для набора без записей снимается.
//
// Порядок работы: один проход (восстановление или отмена) за раз; запрос, пришедший во время прохода, не теряется, а
// откладывается и запускается сразу после него; «Вернуть» во время автоматического прохода ждёт его конца и идёт следом. Обращения
// к Accessibility (опрос, перемещение) не пересекаются.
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

    /// Запрос прохода, пришедший, пока шёл другой. `turn` — номер выбранной расстановки (`arrangementTurn`), к которой он относится:
    /// проверка и повтор отложенных от прежней выбранной окна не двигают (сверяет сам проход перед планом).
    private struct PassRequest {
        var origin: Origin
        var only: Set<UUID>?
        var turn: Int

        func merged(with other: PassRequest) -> PassRequest {
            let origin: Origin
            if self.origin == .verified || other.origin == .verified {
                origin = .verified
            } else if self.origin == .pending || other.origin == .pending {
                origin = .pending
            } else {
                origin = .verification
            }
            let only: Set<UUID>?
            if let mine = self.only, let theirs = other.only { only = mine.union(theirs) } else { only = nil }
            return PassRequest(origin: origin, only: only, turn: max(turn, other.turn))
        }

    }

    private struct Landed {
        var handle: WindowHandle
        /// Где окно было до нашего перемещения: если оно вернулось сюда, его вернула система, а не владелец.
        var original: CGRect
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
    private let desktops: any DesktopSource
    /// Места подключённых экранов для показа столов, пока набор не подтверждён.
    private let screenSlots: any ScreenSlotsSource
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
    /// Сколько окон видел Accessibility и знал оконный сервер при последнем опросе (для строки «Видно 9 из 43»).
    private var lastScanCounts: (seen: Int, known: Int)?
    /// Что о каждой записи активного слоя сказал последний план или опрос (для призраков на холсте). Ключ — номер записи;
    /// память не шире активного слоя и сбрасывается при смене набора экранов.
    private var ghostStates: [UUID: GhostState] = [:]
    /// Ход идущего возврата окон.
    private var restoreProgress: RestoreProgress?

    private var permissionTrusted = false
    private var permissionCheckedAt: Duration?
    private var passRunning = false
    /// Откуда идущий проход восстановления (у отмены — `nil`): «Вернуть» ждёт идущий АВТОМАТИЧЕСКИЙ проход, а не отказывает «возврат уже
    /// идёт» (нажатие на капсулу сразу после подтверждения набора попадало ровно в автовозврат).
    private var runningOrigin: Origin?
    private var deferredPass: PassRequest?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var scanRunning = false
    private var accessBusy = false
    private var accessWaiters: [CheckedContinuation<Void, Never>] = []
    private var restoreTimer: Wakeup?
    /// Автовозврат после подтверждения набора ждёт своего срока (`restoreTimer`, ещё не проснулся).
    private var autoRestoreArmed = false
    /// Поколение фаз экранов, в котором расстановки перенесли в набор без записей: автовозврат ЭТОГО подтверждения (ждёт ли он срока,
    /// отложен ли до конца другого прохода или из-за смены стола) окна не двигает. Для набора без записей он был пустым, а «Перенести»
    /// окон не двигает — иначе через секунду окна сами встали бы по перенесённой расстановке.
    private var autoRestoreSuppressed: Int?
    private var retryTimer: Wakeup?
    private var verifyTimer: Wakeup?

    // MARK: Рабочие столы

    /// Окно программы открыто: держим свежими приложения по столам и окна для холста (полная опись — только тогда).
    private var desksWatched = false
    /// Что слой знает о столах сейчас (для окна программы). Без подтверждённого набора экранов — пусто: места экранов неизвестны.
    private var desksMemory = DesksReport.empty
    /// Растёт при каждой смене `desksMemory`.
    private var desksRevision = 0
    /// Последняя раскладка столов по местам: сменилось её строение — запомненные столы окон сбрасываются.
    private var desktopLayout: DesktopLayout?
    /// Столы окон по номерам окон — ответы источника (не выводы по видимости). Сбрасывается при смене набора экранов, пробуждении,
    /// смене раскладки столов, открытии окна программы.
    private var desktopCache: [Int: WindowDesktop] = [:]
    /// Растёт при каждом сбросе кэша: пересчёт, на время которого пришёлся сброс, свой устаревший кэш не записывает.
    private var desktopCacheReset = 0
    /// Какой источник столов назван в журнале последним.
    private var loggedDesktopSource: DesktopSourceKind?
    /// Номер последнего начатого пересчёта столов и номер того, чей итог записан последним. Пересчёты никого не ждут: каждый вызов
    /// делает свой проход, и итог пишет только проход новее записанного — более старый, закончив позже, ничего не перетирает.
    private var desksRefreshStarted = 0
    private var desksRefreshCommitted = 0
    /// Повторный пересчёт через 0,5 с после смены стола.
    private var desksTimer: Wakeup?
    /// Столы для окна без оранжевых рамок — последняя сборка при открытом окне программы: рамки накладываются на неё заново после
    /// каждого плана, без новой описи.
    private var desksBase: DesksReport?

    /// Окна, которые мы сами поставили для записи в ЭТОМ запуске (номер записи → окно): запрет пары по столам их не касается. Живёт
    /// весь запуск (а не эпоху: возврат с переподключения проверяется уже в новой эпохе), чистится по завершившимся процессам.
    private var placedHandles: [UUID: WindowHandle] = [:]

    /// С каким окном оконного сервера запись была в паре НА СВОЁМ столе (по надёжным столам опроса: план, «Запомнить», привязка
    /// снимков): то же окно двойником быть не может, и запрет пары по столам его не касается — владелец мог перенести окно на другой
    /// стол того же экрана через Mission Control и не нажать «Запомнить». Номер окна живёт, пока живо окно: процесс завершился —
    /// забываем. Только память.
    private struct PairedWindow: Equatable {
        var number: Int
        var pid: Int32
    }
    private var pairedWindows: [UUID: PairedWindow] = [:]

    /// Автоматический проход, отложенный потому, что открытый стол сменился во время его опроса: повтор через `spaceSettleDelay`.
    private var postponedPass: PassRequest?
    private var postponedTimer: Wakeup?
    /// Сколько раз подряд проход откладывался из-за смены стола (предел — `maximumDesktopPostponements`).
    private var postponedInARow = 0

    /// Сколько раз сменилась выбранная расстановка текущего набора (выбор, «как новую», удаление выбранной). Проверка и повтор
    /// отложенных относятся к расстановке, по которой строился их план: сменилась она — они окна не двигают и проход, шедший в момент
    /// смены, не назначает ни проверку, ни повтор. Иначе через несколько секунд окна сами встали бы по новой расстановке, а выбор окна
    /// не двигает (двигают «Вернуть» и автовозврат после переподключения).
    private var arrangementTurn = 0

    /// Последний опрос окон, по которому строился план (и поколение фаз экранов): при смене выбранной расстановки призраки и рамки
    /// новой пересчитываются по нему, без нового опроса Accessibility. Только память.
    private var lastPlanInput: (scan: WindowScan, areas: [SlotID: DisplayArea], generation: Int)?

    /// Окна, которые последний план сдвинул бы (номер окна оконного сервера → запись и где окно стояло): оранжевые рамки на холсте.
    /// Только по надёжным столам опроса и только для видимых окон; окно с тех пор сдвинулось — рамки нет (план устарел).
    private struct Misplaced: Equatable {
        var recordID: UUID
        var from: CGRect
    }
    private var misplaced: [Int: Misplaced] = [:]

    private let statusContinuation: AsyncStream<WindowStatus>.Continuation
    /// Состояние для интерфейса при каждом изменении (только числа). Хранится последнее значение.
    public nonisolated let statuses: AsyncStream<WindowStatus>

    // MARK: Создание

    /// - Parameters:
    ///   - mode: `.shadow` по умолчанию — ничего не двигаем, только пишем в журнал, что сделали бы.
    ///   - clock: любые часы с `Duration` (в программе `ContinuousClock`, в тестах ручные).
    ///   - startDate: настенное время начала работы; нужно для отметок в профиле и журнале (в тестах задаётся).
    ///   - desktops: источник рабочих столов; по умолчанию — «столов не знаю».
    ///   - screenSlots: места подключённых экранов, пока набор не подтверждён (только для показа столов); по умолчанию — неизвестны.
    public init(
        source: any WindowSource,
        mover: any WindowMover,
        permission: any PermissionProbe,
        drag: any DragProbe,
        areas: any DisplayAreaProvider = BoundsDisplayAreas(),
        desktops: any DesktopSource = NoDesktops(),
        screenSlots: any ScreenSlotsSource = NoScreenSlots(),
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
        self.desktops = desktops
        self.screenSlots = screenSlots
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
        await refreshDesks()  // источник столов — в журнал при запуске (столы по местам появятся с подтверждённым набором)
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
            storeReadOnly: !storeWritable,
            seenWindows: lastScanCounts?.seen,
            knownWindows: lastScanCounts?.known,
            canUndo: !undoJournal.isEmpty && undoEpoch == epoch?.number,
            restoring: restoreProgress,
            fingerprint: epoch?.fingerprint,
            desksRevision: desksRevision
        )
    }

    // MARK: Фазы экранов и события

    func handle(phase newPhase: DisplayPhase) {
        phase = newPhase
        generation += 1
        cancelBackgroundWork()
        postponedInARow = 0
        lastPlanInput = nil
        restoreProgress = nil  // идущий проход прервётся сам: поколение сменилось
        cadence.invalidate()
        updater.invalidateBaseline()
        collapse.reset()
        switch newPhase {
        case .unstable:
            epoch = nil
            ledger.clear()
            forgetUndoJournal()
            ghostStates = [:]
            forgetDesks()
            gate.displaysUnstable()
            log("window.freeze", ["reason": "unstable"])
        case .degraded:
            epoch = nil
            ledger.clear()
            forgetUndoJournal()
            ghostStates = [:]
            forgetDesks()
            gate.displaysDegraded()
            log("window.freeze", ["reason": "degraded"])
        case .verified(let verified):
            if epochStateNumber != verified.number {
                epochState = EpochState()
                epochStateNumber = verified.number
                ledger.clear()  // отложенные записи прежнего набора экранов новому не нужны
                ghostStates = [:]  // и план прежнего набора новому не годится
                forgetDesks()  // и столы по местам прежних экранов тоже: до ближайшего такта столов не знаем
            }
            if undoEpoch != verified.number { forgetUndoJournal() }
            epoch = verified
            gate.displaysVerified(epoch: verified.number, complete: verified.isComplete, at: time.now())
            log("window.epoch", ["epoch": .int(verified.number), "complete": .bool(verified.isComplete), "slots": .int(verified.slots.count)])
            scheduleAutoRestore()
        }
        publishStatus()
    }

    func handle(trigger: WindowTrigger) async {
        let now = time.now()
        switch trigger {
        case .willSleep:
            generation += 1
            cancelBackgroundWork()
            restoreProgress = nil
            gate.systemWillSleep()
            cadence.invalidate()
            updater.invalidateBaseline()
        case .wake:
            gate.systemAwake(since: now)
            cadence.invalidate()
            updater.invalidateBaseline()
            resetDesktopCache()  // за время сна окна могли разойтись по столам как угодно
        case .activeSpaceChanged:
            // Открытый стол сменился: столы — сразу (до статуса, чтобы окно получило новую ревизию одним сообщением) и ещё раз
            // через 0,5 с, когда оконный сервер доложит окна нового стола.
            await refreshDesks()
            scheduleDesksSettle()
        case .appLaunched:
            break
        }
        if epoch != nil, ledger.trigger(trigger, at: time.now()) {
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
            // Набор не подтверждён, но экраны устоялись (незнакомый набор, неполный): столы для показа — по местам подключённых экранов.
            if case .degraded = phase { await refreshDesks() }
            publishStatus()
            return
        }
        let gen = generation
        await refreshDesks()
        guard gen == generation else { return }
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
            if !passRunning, cadence.shouldScan(at: now, secondsSinceLastDrag: drag.secondsSinceLastDrag()) {
                await captureNow(expectedDigest: snapshot.digest)
            }
        } else {
            // Пока условия закрыты, прежние места окон недействительны: следующий опрос лишь запомнит их заново.
            updater.invalidateBaseline()
            cadence.invalidate()
        }
        publishStatus()
    }

    // MARK: Снимки профиля

    /// Опрос окон для снимка. Выбрасывается, если за время опроса сменилась фаза экранов, закрылись условия или
    /// сдвинулись окна (сводка оконного сервера после опроса не совпала с сводкой до него): такой опрос мог поймать
    /// окна посреди сгребания.
    private func captureNow(expectedDigest: UInt64) async {
        guard let epoch, !scanRunning else { return }
        scanRunning = true
        defer { scanRunning = false }
        let gen = generation
        let scan = await exclusiveScan(epoch: epoch)
        guard gen == generation else {
            log("window.capture_discarded", ["why": "phase_changed"])
            return
        }
        guard !scan.desktopsChangedDuringScan else {
            log("window.capture_discarded", ["why": "desktop_changed"])  // окна опроса — с разных столов
            return
        }
        let areas = await areaProvider.areas(for: epoch)
        let after = await source.cgSnapshot()
        guard gen == generation, gate.isOpen(at: time.now()) else {
            cadence.invalidate()
            log("window.capture_discarded", ["why": "gate_closed"])
            return
        }
        guard after.digest == expectedDigest else {
            log("window.capture_discarded", ["why": "layout_changed"])
            return
        }
        applyCapture(scan: scan, areas: areas, epoch: epoch)
    }

    private func applyCapture(scan: WindowScan, areas: [SlotID: DisplayArea], epoch: DisplayEpoch) {
        let date = wallDate()
        let current = document.profile(for: epoch.fingerprint)?.lastGood ?? []
        // Окна мы ставили по записям активного слоя, а у записей «последнего хорошего» другие номера: поставленное нами окно запрет
        // не касается ни для одной из них.
        let rules = DesktopRules.of(scan, exempt: Set(placedHandles.values), paired: pairedNumbers)
        let result = updater.update(
            records: current, scan: scan.windows, areas: areas, alivePIDs: scan.runningPIDs.isEmpty ? nil : scan.runningPIDs, at: date,
            desktops: rules)
        var bound: [UUID: WindowHandle] = [:]
        for window in scan.windows { if let id = updater.recordID(boundTo: window.handle) { bound[id] = window.handle } }
        rememberPairs(bound, records: result.records, scan: scan)
        if result.records != current {
            let roll = settings.generationRollInterval
            document.withProfile(for: epoch.fingerprint) { $0.updateLastGood(result.records, at: date, rollInterval: roll) }
            persist()
        }
        cadence.didScan()
        noteGhosts(scan: scan, areas: areas, epoch: epoch)
        log("window.capture", [
            "windows": .int(result.summary.windowsSeen), "records": .int(result.records.count), "added": .int(result.summary.added),
            "moved": .int(result.summary.moved), "bound": .int(result.summary.bound), "pruned": .int(result.summary.pruned),
            "partial": .bool(scan.deadlineHit),
        ])
    }

    /// Что записывает снимок окон по кнопке владельца.
    private enum SaveTarget: Equatable {
        /// «Последнее хорошее» сейчас (только при открытых условиях снимка).
        case lastGood
        /// «Запомнить»: выбранная расстановка; расстановок нет — первая, «Первый».
        case activeArrangement
        /// «Запомнить как новую»: новая расстановка с этим именем (пустое — по порядку: «Третий»).
        case newArrangement(String)
    }

    /// «Запомнить» (`pinned: true`) — полный снимок окон набора в ВЫБРАННУЮ расстановку (её нет — создаётся первая); условия снимка
    /// не проверяются, это явное действие владельца, но нужен подтверждённый набор экранов. По надёжным столам опроса (точный
    /// источник) снимок помнит и неоткрытые столы (`DesktopPinning`); открытый стол сменился за время опроса — отказ: окна опроса
    /// с разных столов.
    /// `pinned: false` — немедленно обновить «последнее хорошее», если условия открыты.
    public func saveNow(pinned: Bool) async -> SaveReport {
        await save(pinned ? .activeArrangement : .lastGood)
    }

    /// «Запомнить как новую»: тот же снимок всех рабочих столов, что у «Запомнить» (неоткрытые столы — перенос из ВЫБРАННОЙ сейчас
    /// расстановки, иначе из «последнего хорошего»), новой расстановкой с этим именем; она становится выбранной, прежняя цела.
    /// Имя пустое — по порядку («Третий»); длиннее 40 знаков — отказ до опроса окон.
    public func saveNewArrangement(named name: String) async -> SaveReport {
        switch WindowArrangement.check(name: name) {
        case .tooLong: return SaveReport(outcome: .nameTooLong)
        case .empty: return await save(.newArrangement(""))
        case .valid(let valid): return await save(.newArrangement(valid))
        }
    }

    private func save(_ target: SaveTarget) async -> SaveReport {
        guard let epoch else { return SaveReport(outcome: .displaysNotVerified) }
        guard storeWritable else { return SaveReport(outcome: .readOnlyStore) }
        let gen = generation  // до любого ожидания: набор экранов мог смениться, пока шла проба права
        // Расстановка, выбранная, когда владелец нажал кнопку: «Запомнить» пишет в неё, «как новую» переносит неоткрытые столы из
        // неё, даже если за время опроса выбрали другую.
        let startArrangement = document.profile(for: epoch.fingerprint)?.activeArrangementID
        guard await ensureTrusted() else { return SaveReport(outcome: .noPermission) }
        guard gen == generation else { return SaveReport(outcome: .aborted) }
        if target == .lastGood {
            let status = gate.status(at: time.now())
            if !status.isOpen { return SaveReport(outcome: .captureClosed(status.blocks)) }
        }
        let scan = await exclusiveScan(epoch: epoch)
        guard gen == generation else { return SaveReport(outcome: .aborted) }
        let areas = await areaProvider.areas(for: epoch)
        guard gen == generation else { return SaveReport(outcome: .aborted) }

        // Открытый стол сменился за время опроса: окна опроса — с разных столов. Ни расстановка, ни «последнее хорошее» по такому
        // опросу не пишутся.
        if scan.desktopsChangedDuringScan {
            if target == .lastGood {
                log("window.capture_discarded", ["why": "desktop_changed"])
            } else {
                log("window.save_aborted", ["why": "desktop_changed"])
            }
            return SaveReport(outcome: .aborted, desktopChanged: true)
        }
        guard target != .lastGood else {
            guard gate.isOpen(at: time.now()) else { return SaveReport(outcome: .captureClosed(gate.status(at: time.now()).blocks)) }
            applyCapture(scan: scan, areas: areas, epoch: epoch)
            publishStatus()
            return SaveReport(outcome: .saved, records: document.profile(for: epoch.fingerprint)?.lastGood.count ?? 0)
        }

        let profile = document.profile(for: epoch.fingerprint)
        let known = profile?.lastGood ?? []
        // Расстановок не было, когда нажали «Запомнить», а за время опроса их перенесли с прежнего набора («Перенести»): снимок — новой
        // расстановкой, перенесённые целы (иначе «Запомнить» молча переписал бы перенесённую выбранную).
        let appeared = target == .activeArrangement && startArrangement == nil && !(profile?.arrangements.isEmpty ?? true)
        let isNew = target != .activeArrangement || appeared
        let source = startArrangement.flatMap { id in profile?.arrangements.first { $0.id == id } }
        // «Запомнить» в расстановку, которую удалили, пока шёл опрос: не воскрешаем её и не пишем в другую.
        if !isNew, startArrangement != nil, source == nil { return SaveReport(outcome: .arrangementGone) }
        var records = updater.snapshot(scan: scan.windows, areas: areas, knownRecords: known, at: wallDate())
        var merged: DesktopPinning.Result?
        if let layout = scan.reliableLayout {
            // У новой расстановки свои номера записей: перенесённые из выбранной — копии, а не те же записи.
            merged = DesktopPinning.merge(
                snapshot: records, pinned: source?.records ?? [], lastGood: known, scan: scan, layout: layout,
                slotBounds: areas.mapValues(\.bounds), copyCarried: isNew)
            records = merged?.records ?? records
        }
        guard !records.isEmpty else { return SaveReport(outcome: .nothingToSave) }
        let date = wallDate()
        let before = document
        let previous = Set(profile?.activeRecords.map(\.id) ?? [])
        document.withProfile(for: epoch.fingerprint) { profile in
            if case .newArrangement(let name) = target {
                profile.addArrangement(named: name.isEmpty ? WindowArrangement.defaultName(among: profile.arrangements) : name, records: records, at: date)
            } else if appeared {
                profile.addArrangement(named: WindowArrangement.defaultName(among: profile.arrangements), records: records, at: date)
            } else if let source {
                profile.updateArrangement(source.id, records: records, at: date)
            } else {
                profile.pin(records, at: date)  // расстановок не было: первая, «Первый»
            }
        }
        // Файл не записался — в памяти всё как было: иначе выбрана была бы расстановка, которой нет в файле, и после перезапуска
        // всё вернулось бы к прежнему без следа.
        guard persist() else {
            document = before
            return SaveReport(outcome: .notWritten)
        }
        if isNew { forgetArrangementState(previous: previous) }  // выбрана новая: привязанное к записям прежней не годится
        // Перенесённые записи неоткрытых столов — в паре с теми окнами оконного сервера, к которым их назначил перенос.
        for (id, number) in merged?.windowNumbers ?? [:] {
            if let pid = scan.cgOnly.first(where: { $0.number == number })?.pid { pairedWindows[id] = PairedWindow(number: number, pid: pid) }
        }
        noteGhosts(scan: scan, areas: areas, epoch: epoch)
        var fields: [String: LogValue] = [
            "records": .int(records.count), "carried": .int(merged?.carried ?? 0), "filled": .int(merged?.filled ?? 0),
            "unanswered": .int(merged?.unanswered ?? 0), "arrangements": .int(document.profile(for: epoch.fingerprint)?.arrangements.count ?? 0),
        ]
        if isNew {
            log("window.arrangement_saved", fields)
        } else {
            fields["pinned"] = true
            log("window.save", fields)
        }
        publishStatus()
        return SaveReport(outcome: .saved, records: records.count)
    }

    // MARK: Расстановки

    /// Выбрать расстановку (её вернут «Вернуть» и «Возвращать после сна»). Окна НЕ двигает: это делает «Вернуть». Расстановка текущего
    /// набора экранов — всё, что было привязано к записям прежней, сбрасывается, призраки и рамки новой — по последнему опросу.
    @discardableResult
    public func selectArrangement(_ id: String) -> ArrangementOutcome {
        guard storeWritable else { return .readOnlyStore }
        guard let fingerprint = fingerprint(ofArrangement: id) else { return .notFound }
        guard let profile = document.profile(for: fingerprint), profile.activeArrangementID != id else { return .unchanged }
        let before = document
        let previous = Set(profile.activeRecords.map(\.id))
        document.withProfile(for: fingerprint) { $0.selectArrangement(id) }
        guard persist() else {
            document = before
            return .notWritten
        }
        if epoch?.fingerprint == fingerprint { arrangementSwitched(previous: previous) }
        log("window.arrangement_selected", [
            "records": .int(document.profile(for: fingerprint)?.activeRecords.count ?? 0), "current": .bool(epoch?.fingerprint == fingerprint),
        ])
        publishStatus()
        return .done
    }

    /// Переименовать расстановку: пустое имя после обрезки пробелов или длиннее 40 знаков — отказ.
    @discardableResult
    public func renameArrangement(_ id: String, to name: String) -> ArrangementOutcome {
        let clean: String
        switch WindowArrangement.check(name: name) {
        case .empty: return .emptyName
        case .tooLong: return .nameTooLong
        case .valid(let valid): clean = valid
        }
        guard storeWritable else { return .readOnlyStore }
        guard let fingerprint = fingerprint(ofArrangement: id) else { return .notFound }
        guard document.profile(for: fingerprint)?.arrangements.first(where: { $0.id == id })?.name != clean else { return .unchanged }
        let before = document
        document.withProfile(for: fingerprint) { $0.renameArrangement(id, to: clean) }
        guard persist() else {
            document = before
            return .notWritten
        }
        log("window.arrangement_renamed")
        publishStatus()
        return .done
    }

    /// Удалить расстановку. Удалили выбранную — выбранной становится соседняя (предыдущая, иначе следующая); удалили последнюю —
    /// расстановок нет, возврат идёт по «последнему хорошему».
    @discardableResult
    public func deleteArrangement(_ id: String) -> ArrangementOutcome {
        guard storeWritable else { return .readOnlyStore }
        guard let fingerprint = fingerprint(ofArrangement: id), let profile = document.profile(for: fingerprint) else { return .notFound }
        let before = document
        let previous = Set(profile.activeRecords.map(\.id))
        let wasSelected = profile.activeArrangementID == id
        document.withProfile(for: fingerprint) { $0.deleteArrangement(id) }
        guard persist() else {
            document = before
            return .notWritten
        }
        if wasSelected, epoch?.fingerprint == fingerprint { arrangementSwitched(previous: previous) }
        log("window.arrangement_deleted", [
            "arrangements": .int(document.profile(for: fingerprint)?.arrangements.count ?? 0), "selected": .bool(wasSelected),
        ])
        publishStatus()
        return .done
    }

    // MARK: Перенос с прежнего набора экранов

    /// «Перенести»: расстановки набора экранов `source` (прежний тройной монитор) — копиями в ПОДТВЕРЖДЁННЫЙ набор, у которого своих
    /// расстановок нет. Копии — с новыми номерами (`ArrangementCopies`); выбранная — копия `wanted` (нажатая капсула), иначе копия
    /// выбранной у прежнего набора; стол записи остаётся, только если точный источник столов отдаёт его тому же месту. Прежний набор не
    /// меняется. Окна НЕ двигает: в набор без записей автовозврат этого подтверждения снимается (он был пустым, а теперь сдвинул бы окна
    /// по перенесённой); окна ставит «Вернуть» (нажатие на капсулу).
    /// Проверки — до чтения столов и ещё раз после: пока читались столы, могли нажать «Запомнить» или удалить расстановки. Файл не
    /// записался — в памяти всё как было.
    /// ⛔ В журнал — только числа (имена расстановок — текст владельца).
    public func adoptArrangements(from source: String, selecting wanted: String? = nil) async -> AdoptReport {
        guard let epoch else { return refuseAdoption(.displaysNotVerified) }
        guard storeWritable else { return refuseAdoption(.readOnlyStore) }
        if let refusal = adoptionRefusal(from: source, selecting: wanted, into: epoch) { return refuseAdoption(refusal) }
        let gen = generation
        let reading = await desktops.reading()
        guard gen == generation else { return refuseAdoption(.aborted) }
        if let refusal = adoptionRefusal(from: source, selecting: wanted, into: epoch) { return refuseAdoption(refusal) }
        guard let sourceProfile = document.profile(for: source) else { return refuseAdoption(.sourceNotFound) }
        let copies = ArrangementCopies.copies(of: sourceProfile, selecting: wanted, layout: DesktopLayout.make(reading, slots: epoch.slots))
        let before = document
        let previous = document.profile(for: epoch.fingerprint)?.activeRecords ?? []
        let adopted = document.withProfile(for: epoch.fingerprint) { $0.adopt(copies.arrangements, selecting: copies.activeID) }
        guard adopted else {
            document = before
            return refuseAdoption(.targetHasArrangements)
        }
        guard persist() else {
            document = before
            return refuseAdoption(.notWritten)
        }
        arrangementSwitched(previous: Set(previous.map(\.id)))
        let autoCancelled = previous.isEmpty && suppressAutoRestore()
        log("window.arrangements_adopted", [
            "count": .int(copies.arrangements.count), "records": .int(copies.records), "desktops_kept": .int(copies.desktopsKept),
            "desktops_dropped": .int(copies.desktopsDropped), "auto_cancelled": .bool(autoCancelled),
        ])
        publishStatus()
        return AdoptReport(outcome: .adopted, arrangements: copies.arrangements.count, selectedID: copies.activeID)
    }

    /// Почему перенос сейчас нельзя (по порядку проверок); `nil` — можно.
    private func adoptionRefusal(from source: String, selecting wanted: String?, into epoch: DisplayEpoch) -> AdoptReport.Outcome? {
        guard source != epoch.fingerprint else { return .sameSet }
        guard let profile = document.profile(for: source), !profile.arrangements.isEmpty else { return .sourceNotFound }
        if let wanted, !profile.arrangements.contains(where: { $0.id == wanted }) { return .sourceNotFound }
        if document.profile(for: epoch.fingerprint)?.arrangements.isEmpty == false { return .targetHasArrangements }
        let places = Set(profile.arrangements.flatMap { $0.records.map(\.placement.slot) })
        guard places.intersection(epoch.slots.keys).count >= 2 else { return .placesDoNotMatch }
        return nil
    }

    private func refuseAdoption(_ outcome: AdoptReport.Outcome) -> AdoptReport {
        log("window.adopt_refused", ["why": .string(outcome.rawValue)])
        return AdoptReport(outcome: outcome)
    }

    /// Автовозврат этого подтверждения — ждёт ли он срока, отложен ли до конца другого прохода или из-за смены стола — снимается, а
    /// запущенный позже в том же поколении сам пропустит план (`autoRestoreSuppressed`). `true` — что-то было назначено.
    private func suppressAutoRestore() -> Bool {
        var cancelled = false
        if autoRestoreArmed {
            restoreTimer?.task.cancel()
            restoreTimer = nil
            autoRestoreArmed = false
            cancelled = true
        }
        if deferredPass?.origin == .verified {
            deferredPass = nil
            cancelled = true
        }
        if postponedPass?.origin == .verified {
            postponedTimer?.task.cancel()
            postponedTimer = nil
            postponedPass = nil
            cancelled = true
        }
        autoRestoreSuppressed = generation
        return cancelled
    }

    /// У какого набора экранов эта расстановка (номера расстановок уникальны): сначала текущий набор, затем остальные по порядку.
    private func fingerprint(ofArrangement id: String) -> String? {
        let current = epoch?.fingerprint
        let order = (current.map { [$0] } ?? []) + document.profiles.keys.sorted().filter { $0 != current }
        return order.first { document.profile(for: $0)?.arrangements.contains(where: { $0.id == id }) == true }
    }

    /// Выбранная расстановка текущего набора сменилась (выбор, «как новую», удаление выбранной): всё, что было привязано к записям
    /// прежней, сбрасывается — отложенные и их повтор, «поставлено нами», «то же окно», рамки, призраки. Проверка прежнего возврата и
    /// отложенные повторы отменяются: иначе они двинули бы окна уже по новой расстановке, а выбор окна не двигает. Автовозврат после
    /// переподключения (ждёт ли он своего срока или отложен из-за смены стола посреди опроса) остаётся: он вернёт выбранную. Счётчики
    /// попыток и «владелец сдвинул сам» ведутся по номерам записей: у записей новой расстановки они и так с нуля.
    private func forgetArrangementState(previous: Set<UUID>) {
        arrangementTurn += 1
        ledger.clear()
        retryTimer?.task.cancel()
        retryTimer = nil
        verifyTimer?.task.cancel()
        verifyTimer = nil
        if let postponed = postponedPass, postponed.origin != .verified {
            postponedTimer?.task.cancel()
            postponedTimer = nil
            postponedPass = nil
        }
        if let deferred = deferredPass, deferred.origin != .verified { deferredPass = nil }
        placedHandles = placedHandles.filter { !previous.contains($0.key) }
        pairedWindows = pairedWindows.filter { !previous.contains($0.key) }
        ghostStates = [:]
        forgetMisplaced(recordIDs: nil)
        cadence.invalidate()
    }

    /// То же — и призраки, оранжевые рамки и «то же окно» новой расстановки по последнему опросу этого набора, без нового опроса.
    private func arrangementSwitched(previous: Set<UUID>) {
        forgetArrangementState(previous: previous)
        if let epoch, let last = lastPlanInput, last.generation == generation {
            noteGhosts(scan: last.scan, areas: last.areas, epoch: epoch)
        }
    }

    /// Снять закрепление: расстановок набора больше нет, дальше восстановление идёт по «последнему хорошему».
    @discardableResult
    public func clearPinned() -> Bool {
        guard let fingerprint = epoch?.fingerprint, document.profile(for: fingerprint)?.pinned != nil else { return false }
        document.withProfile(for: fingerprint) { $0.unpin() }
        persist()
        activeLayerChanged()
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
        activeLayerChanged()
        log("window.revert_generation")
        publishStatus()
        return true
    }

    // MARK: Призраки и правка профиля

    /// Призраки для холста: записи АКТИВНОГО слоя профиля текущего набора экранов (закреплённое, иначе последнее хорошее) и их
    /// состояние по последнему плану или опросу. Живого опроса не делает, только читает память, поэтому вызывать можно при каждой
    /// перерисовке. Набор экранов не подтверждён или профиля нет — пусто. Записи, которых план ещё не касался, — «ждёт».
    public func ghosts() -> [GhostRecord] {
        guard let epoch, let profile = document.profile(for: epoch.fingerprint), let layer = profile.activeLayer else { return [] }
        let isPinned = layer == .pinned
        return profile.activeRecords.map { record in
            GhostRecord(
                id: record.id.uuidString, slot: record.placement.slot, frac: record.placement.frac,
                isPinned: isPinned, state: ghostStates[record.id] ?? .waiting, bundleID: record.bundleID, desktopID: record.desktopID
            )
        }
    }

    // MARK: Рабочие столы

    /// Рабочие столы для окна программы: столы каждого экрана подтверждённого набора, а пока окно программы открыто — ещё приложения
    /// по столам и окна для холста. Только память (пересчитывает такт и смена стола), поэтому вызывать можно при каждой перерисовке.
    /// Набор экранов не подтверждён — пусто.
    /// ⛔ Идентификаторы пакетов и ключи столов — только для значков и выбора стола: в журнал, статус и файлы они не попадают.
    public func desks() -> DesksReport {
        desksMemory
    }

    /// Окно программы открыто (`true`) или закрыто. Пока открыто, каждый такт берётся полная опись оконного сервера и столы окон;
    /// закрыто — только раскладка столов (дёшево), приложения и окна из памяти убираются.
    public func setDesksWatched(_ watched: Bool) async {
        guard watched != desksWatched else { return }
        desksWatched = watched
        resetDesktopCache()  // пока окно было закрыто, столы окон не проверялись: запомненное могло устареть
        if watched {
            await refreshDesks()
        } else if let desktopLayout, showsDesks {
            desksBase = nil
            updateDesks(DesksComposer.layoutOnly(desktopLayout, misplaced: misplaced.count))
        }
        publishStatus()
    }

    /// Пересчитывает столы: свой проход у каждого вызова, без ожидания чужих — вызвавший возвращается, когда его проход записан (или
    /// записан более новый). Ждать чужой пересчёт нельзя: на этом пути стоят смена стола, сон и такт, и зависший чужой пересчёт
    /// остановил бы весь слой окон. Кэш столов окон сбросили посреди прохода (пробуждение, окно программы открыли) — проход
    /// повторяется с чистого кэша, не больше трёх раз подряд.
    func refreshDesks() async {
        for _ in 0..<3 {
            guard await refreshDesksOnce() == .cacheReset else { return }
        }
    }

    private enum DesksPass { case done, cacheReset }

    /// Один пересчёт: раскладка (каждый раз), при открытом окне программы — опись и столы окон. После каждого ожидания — проверка
    /// поколения: пришла новая фаза экранов — результат относится к прежним местам и выбрасывается. Итог пишется в конце и только
    /// если более новый проход ещё не записал свой.
    ///
    /// Места экранов — подтверждённого набора; пока набор не подтверждён, но экраны устоялись (`.degraded`: незнакомый набор при первом
    /// запуске, неполный набор), — места подключённых экранов, те же, что на холсте окна. Это только ПОКАЗ: опросов окон, планов и
    /// решений по столам без подтверждённого набора нет. Пока экраны меняются (`.unstable`), столов нет: места ещё не устоялись.
    private func refreshDesksOnce() async -> DesksPass {
        desksRefreshStarted += 1
        let pass = desksRefreshStarted
        let gen = generation
        let reading = await desktops.reading()
        guard gen == generation else { return .done }
        noteDesktopSource(reading.source)
        let slots: [SlotID: DisplayGeometry]
        if let epoch, case .verified = phase {
            slots = epoch.slots
        } else if case .degraded = phase {
            slots = await screenSlots.connectedSlots()
            guard gen == generation else { return .done }
        } else {
            return .done
        }
        /// Записать итог прохода, если он новее записанного; `false` — более новый проход уже записал свой, этот итог устарел.
        @discardableResult
        func commit(_ layout: DesktopLayout?, base: DesksReport?, shown: DesksReport) -> Bool {
            guard pass > desksRefreshCommitted else { return false }
            desksRefreshCommitted = pass
            if let layout, layout.structure != desktopLayout?.structure { resetDesktopCache() }
            desktopLayout = layout
            desksBase = base
            updateDesks(shown)
            return true
        }
        guard !slots.isEmpty else {
            commit(nil, base: nil, shown: .empty)
            return .done
        }
        let layout = DesktopLayout.make(reading, slots: slots)
        guard desksWatched else {
            commit(layout, base: nil, shown: DesksComposer.layoutOnly(layout, misplaced: misplaced.count))
            return .done
        }
        // Запомненные столы окон годятся, только если строение раскладки прежнее (столы не добавляли, не убирали, не переставляли).
        let cacheReset = desktopCacheReset
        let cache = layout.structure == desktopLayout?.structure ? desktopCache : [:]
        let windows = await source.inventory()
        guard gen == generation else { return .done }
        let ask = DesktopAnnotator.numbersToAsk(windows, layout: layout, cache: cache)
        let answers = ask.isEmpty ? [:] : await desktops.desktops(of: ask)
        guard gen == generation else { return .done }
        guard desksWatched else {
            commit(layout, base: nil, shown: DesksComposer.layoutOnly(layout, misplaced: misplaced.count))
            return .done
        }
        guard cacheReset == desktopCacheReset else { return .cacheReset }  // кэш сбросили, пока шли запросы
        let slotBounds = slots.mapValues(\.bounds)
        let marked = DesktopAnnotator.annotate(windows, layout: layout, slotBounds: slotBounds, cache: cache, asked: Set(ask), answers: answers)
        let base = DesksComposer.compose(layout: layout, windows: windows, desktops: marked.desktops, slotBounds: slotBounds)
        guard commit(layout, base: base, shown: framed(base, layout: layout)) else { return .done }
        desktopCache = marked.cache  // запомненные столы окон — только от записанного прохода
        return .done
    }

    /// Новое знание о столах: ревизия растёт, окно получает статус сразу (не дожидаясь конца такта, где может идти опрос окон).
    private func updateDesks(_ report: DesksReport) {
        guard report != desksMemory else { return }
        desksMemory = report
        desksRevision += 1
        publishStatus()
    }

    /// Места экранов сменились или стали неизвестны: столы прежних мест не годятся.
    private func forgetDesks() {
        desktopLayout = nil
        desksBase = nil
        misplaced = [:]
        resetDesktopCache()
        desksTimer?.task.cancel()
        desksTimer = nil
        guard desksMemory != .empty else { return }
        desksMemory = .empty
        desksRevision += 1
    }

    private func resetDesktopCache() {
        desktopCache = [:]
        desktopCacheReset += 1
    }

    // MARK: Оранжевые рамки

    /// Что последний план сдвинул бы: видимые окна с номером оконного сервера, только по надёжным столам опроса (точный источник,
    /// столы не менялись) — там пара надёжна. План повтора отложенных (`only`) обновляет только свои записи.
    private func rememberMisplaced(of plan: RestorePlan, scan: WindowScan, only: Set<UUID>?) {
        var fresh: [Int: Misplaced] = [:]
        if scan.desktopsReliable {
            var numberByHandle: [WindowHandle: Int] = [:]
            for window in scan.windows { if let number = window.windowNumber { numberByHandle[window.handle] = number } }
            for move in plan.moves {
                guard let number = numberByHandle[move.handle], scan.onScreenNumbers.contains(number) else { continue }
                fresh[number] = Misplaced(recordID: move.recordID, from: move.from)
            }
        }
        var merged = only.map { covered in misplaced.filter { !covered.contains($0.value.recordID) } } ?? [:]
        for (number, entry) in fresh { merged[number] = entry }
        guard merged != misplaced else { return }
        misplaced = merged
        reapplyFrames()
    }

    /// Забыть рамки записей (`nil` — все): окно встало на место, запись правили, профиль убрали.
    private func forgetMisplaced(recordIDs: Set<UUID>?) {
        let kept = recordIDs.map { ids in misplaced.filter { !ids.contains($0.value.recordID) } } ?? [:]
        guard kept != misplaced else { return }
        misplaced = kept
        reapplyFrames()
    }

    /// Окно встало на место записи (или «Отменить» вернуло его обратно): рамки больше нет, и на холсте оно сразу там, где встало, — опись
    /// оконного сервера обновится только со следующим тактом, и до него рамка ушла бы с окна, которое на холсте ещё стоит по-старому.
    /// Пересчёт столов, начатый до перемещения, описал прежние места: его итог уже не записывается.
    private func noteMoved(_ recordID: UUID, number: Int?, to frame: CGRect) {
        misplaced = misplaced.filter { $0.value.recordID != recordID }
        if let number, let base = desksBase, let epoch {
            desksRefreshCommitted = desksRefreshStarted
            desksBase = DesksComposer.moved(
                base, number: number, to: frame, layout: desktopLayout, slotBounds: epoch.slots.mapValues(\.bounds))
        }
        reapplyFrames()
    }

    /// Рамки на окнах холста: окно открытого стола, которое план сдвинул бы и которое стоит там же, где его видел план.
    private func framed(_ report: DesksReport, layout: DesktopLayout?) -> DesksReport {
        guard !misplaced.isEmpty else { return report }
        var report = report
        for index in report.windows.indices {
            let window = report.windows[index]
            guard let entry = misplaced[window.number], FrameTolerance.standard.isWithin(window.frame, of: entry.from),
                  window.desktopID.map({ layout?.isOpen($0) ?? false }) ?? true
            else { continue }
            report.windows[index].misplacedGhostID = entry.recordID.uuidString
        }
        return report
    }

    /// После плана: рамки на холсте — сразу, без новой описи; окно программы закрыто — только их число.
    private func reapplyFrames() {
        guard desksWatched else {
            if let desktopLayout, showsDesks { updateDesks(DesksComposer.layoutOnly(desktopLayout, misplaced: misplaced.count)) }
            return
        }
        guard let desksBase else { return }
        updateDesks(framed(desksBase, layout: desktopLayout))
    }

    /// Источник столов — в журнал при первом чтении и при каждой смене (не каждый такт).
    private func noteDesktopSource(_ kind: DesktopSourceKind) {
        guard kind != loggedDesktopSource else { return }
        loggedDesktopSource = kind
        log("window.desktops", ["source": .string(kind.rawValue)])
    }

    /// Столы показываются: набор подтверждён или экраны устоялись без подтверждения (`.degraded`).
    private var showsDesks: Bool {
        switch phase {
        case .verified?, .degraded?: true
        case .unstable?, nil: false
        }
    }

    /// Ещё один пересчёт через 0,5 с после смены стола; новая смена стола откладывает его (пачка переключений — один пересчёт).
    private func scheduleDesksSettle() {
        guard showsDesks else { return }
        desksTimer?.task.cancel()
        let gen = generation
        let at = time.now() + settings.spaceSettleDelay
        desksTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation else { return }
                await refreshDesks()
            },
            at: at
        )
    }

    /// Владелец перенёс призрака: запись активного слоя получает новый экран и положение в долях экрана (`frac` берётся как есть,
    /// точки `rel` пересчитываются от размера экрана). Закреплённое остаётся закреплённым, и время закрепления не меняется.
    /// Проход восстановления, идущий в этот момент, строился по прежней записи: это окно он не двигает (см. `isUnchanged`).
    /// `false` — записи нет, набор экранов не подтверждён, значения непригодны, файл только для чтения или запись в файл не
    /// удалась (тогда ничего не меняется).
    @discardableResult
    public func movePlacement(recordID: UUID, slot: SlotID, frac: CGRect) -> Bool {
        guard storeWritable, let epoch, let profile = document.profile(for: epoch.fingerprint), let layer = profile.activeLayer else { return false }
        guard [frac.minX, frac.minY, frac.width, frac.height].allSatisfy(\.isFinite), frac.width > 0, frac.height > 0 else { return false }
        var records = profile.activeRecords
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return false }
        // Размер экрана — нового слота, если он сейчас подключён; иначе прежний: доли и точки остаются согласованы между собой,
        // а когда экран вернётся другого размера, планировщик возьмёт доли.
        let size = epoch.slots[slot]?.bounds.size ?? records[index].placement.displaySize
        let placement = Placement(
            slot: slot,
            rel: CGRect(x: frac.minX * size.width, y: frac.minY * size.height, width: frac.width * size.width, height: frac.height * size.height),
            frac: frac,
            displaySize: size
        )
        guard records[index].placement != placement else { return true }
        // Призрак перенесли на другой экран — стол записи прежнего экрана ему не годится.
        if records[index].placement.slot != slot { records[index].desktopID = nil }
        records[index].placement = placement

        let before = document
        let date = wallDate()
        let isPinned = layer == .pinned
        let roll = settings.generationRollInterval
        document.withProfile(for: epoch.fingerprint) { profile in
            if isPinned {
                profile.replaceActiveRecords(records)  // запись ВЫБРАННОЙ расстановки; время прежнее: это правка, а не новое «Запомнить»
            } else {
                profile.updateLastGood(records, at: date, rollInterval: roll)
            }
        }
        guard persist() else {
            document = before
            return false
        }
        if ghostStates[recordID] == .inPlace { ghostStates[recordID] = .willMove }  // окно стоит на прежнем месте, не на новом
        forgetMisplaced(recordIDs: [recordID])  // план строился по прежней записи: рамку решит следующий
        activeLayerChanged()
        log("window.placement_moved", ["pinned": .bool(isPinned)])
        publishStatus()
        return true
    }

    /// Убирает профиль набора экранов с отпечатком `fingerprint` из памяти И из файла: координатор держит документ в памяти и
    /// перезаписывает файл целиком, поэтому снаружи файл править нельзя. Для профиля ТЕКУЩЕГО набора заодно сбрасывается
    /// связанное: идущий проход прерывается, очередь отложенных, журнал отмены, память о плане и счётчики эпохи; профиль начнёт
    /// записываться заново при ближайшем спокойном опросе. Окна, которые прерванный проход успел сдвинуть до удаления, отменить
    /// по-прежнему можно (они на самом деле сдвинуты). `false` — такого профиля нет, файл только для чтения или запись в файл
    /// не удалась (тогда ничего не меняется).
    @discardableResult
    public func deleteProfile(fingerprint: String) -> Bool {
        guard storeWritable, document.profile(for: fingerprint) != nil else { return false }
        let before = document
        document.profiles[fingerprint] = nil
        guard persist() else {
            document = before
            return false
        }
        let isCurrent = epoch?.fingerprint == fingerprint
        if isCurrent {
            generation += 1  // идущий проход держит копию удалённых записей: пусть прервётся
            cancelBackgroundWork()
            restoreProgress = nil
            cadence.invalidate()
            updater.invalidateBaseline()
            ledger.clear()
            forgetUndoJournal()
            epochState = EpochState()
            ghostStates = [:]
            placedHandles = [:]
            pairedWindows = [:]
            forgetMisplaced(recordIDs: nil)
        }
        log("window.profile_deleted", ["current": .bool(isCurrent)])
        publishStatus()
        return true
    }

    /// Активный слой профиля изменился не планом (владелец снял закрепление, вернул поколение, перенёс призрака): память о
    /// призраках чистим от записей, которых в слое больше нет, а ближайший спокойный опрос обновит остальное.
    private func activeLayerChanged() {
        if let epoch, let profile = document.profile(for: epoch.fingerprint) {
            let ids = Set(profile.activeRecords.map(\.id))
            ghostStates = ghostStates.filter { ids.contains($0.key) }
            forgetMisplaced(recordIDs: Set(misplaced.values.map(\.recordID)).subtracting(ids))
        } else {
            ghostStates = [:]
            forgetMisplaced(recordIDs: nil)
        }
        cadence.invalidate()
    }

    /// Запоминает, что показал план: «сдвинет», «на месте» (в том числе запись, которую план не трогает, а окно у цели) или
    /// «ждёт» (нет окна, нет экрана, свёрнуто, на весь экран, владелец сдвинул сам и окно не у цели, предел попыток и окно не
    /// у цели). План повтора отложенных (`only`) охватывает часть записей: остальные не трогаются.
    private func rememberGhosts(of plan: RestorePlan, records: [WindowRecord], only: Set<UUID>?) {
        var fresh: [UUID: GhostState] = [:]
        for move in plan.moves { fresh[move.recordID] = .willMove }
        for skip in plan.skipped {
            fresh[skip.recordID] = skip.reason == .alreadyInPlace || skip.windowAtTarget ? .inPlace : .waiting
        }
        for record in plan.pending { fresh[record.recordID] = .waiting }
        var merged = only == nil ? [:] : ghostStates
        for (id, state) in fresh { merged[id] = state }
        let ids = Set(records.map(\.id))
        ghostStates = merged.filter { ids.contains($0.key) }
    }

    /// То же по уже снятому опросу, без восстановления: что показал бы план по записям активного слоя. Ничего не двигает,
    /// очередь отложенных и журнал не трогает.
    private func noteGhosts(scan: WindowScan, areas: [SlotID: DisplayArea], epoch: DisplayEpoch) {
        guard let profile = document.profile(for: epoch.fingerprint), profile.activeLayer != nil else {
            ghostStates = [:]
            return
        }
        let records = profile.activeRecords
        lastPlanInput = (scan, areas, generation)
        let plan = RestorePlanner.plan(records: records, scan: scan, areas: areas, options: planOptions(only: nil, manual: false))
        rememberGhosts(of: plan, records: records, only: nil)
        rememberPairs(plan.pairs, records: records, scan: scan)
        rememberMisplaced(of: framesPlan(plan, isManual: false, records: records, scan: scan, areas: areas, only: nil), scan: scan, only: nil)
    }

    /// План для оранжевых рамок — что сделал бы «Вернуть» (параметры РУЧНОГО действия: без счётчиков попыток и без «владелец сдвинул
    /// сам»), по тому же опросу, сухо. Иначе окно, которое владелец отодвинул после возврата, было бы без рамки, а «Вернуть» его сдвинет.
    private func framesPlan(
        _ plan: RestorePlan, isManual: Bool, records: [WindowRecord], scan: WindowScan, areas: [SlotID: DisplayArea], only: Set<UUID>?
    ) -> RestorePlan {
        let manual = planOptions(only: only, manual: true)
        // План уже ручной или счётчиков нет (параметры совпали) — второй план был бы тем же.
        guard !isManual, manual != planOptions(only: only, manual: false) else { return plan }
        return RestorePlanner.plan(records: records, scan: scan, areas: areas, options: manual)
    }

    /// Запись всё ещё такая, какой её видел план: владелец с тех пор не переносил призрака и не менял активный слой.
    private func isUnchanged(_ recordID: UUID, placement: Placement?, in epoch: DisplayEpoch) -> Bool {
        guard let placement,
              let current = document.profile(for: epoch.fingerprint)?.activeRecords.first(where: { $0.id == recordID })
        else { return false }
        return current.placement == placement
    }

    private func planOptions(only: Set<UUID>?, manual: Bool) -> PlanOptions {
        PlanOptions(
            minimumSizes: document.minimumSizes,
            attempts: manual ? [:] : epochState.attempts,
            maximumAttempts: settings.maximumAppliesPerEpoch,
            overridden: manual ? [] : epochState.overridden,
            onlyRecords: only,
            placedHandles: placedHandles,
            pairedNumbers: pairedNumbers
        )
    }

    /// Сколько записей помнит память о призраках (для проверок: она не растёт сверх активного слоя).
    var ghostStateCount: Int { ghostStates.count }
    /// Сколько окон помнится как «поставлены нами» и сколько записей помнят своё окно (для проверок чистки).
    var placedHandleCount: Int { placedHandles.count }
    var pairedWindowCount: Int { pairedWindows.count }
    func pairedWindowNumber(for recordID: UUID) -> Int? { pairedWindows[recordID]?.number }

    // MARK: Фоновые задачи

    private func scheduleAutoRestore() {
        guard epoch != nil else { return }
        let gen = generation
        let at = time.now() + settings.restoreSettleDelay
        restoreTimer?.task.cancel()
        restoreTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation else { return }
                autoRestoreArmed = false
                _ = await performRestore(origin: .verified, dryRun: mode == .shadow)
            },
            at: at
        )
        autoRestoreArmed = true
    }

    private func scheduleRetry() {
        guard let at = ledger.retryAt else { return }
        retryTimer?.task.cancel()
        let gen = generation
        retryTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation, let due = ledger.takeDue(at: time.now()) else { return }
                _ = await performRestore(origin: .pending, dryRun: mode == .shadow, only: Set(due.map(\.recordID)), turn: arrangementTurn)
            },
            at: at
        )
    }

    /// Проверка через несколько секунд после применения — того плана, что строился по расстановке `turn`.
    private func scheduleVerification(turn: Int) {
        verifyTimer?.task.cancel()
        let gen = generation
        let at = time.now() + settings.verificationDelay
        verifyTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation else { return }
                _ = await performRestore(origin: .verification, dryRun: false, turn: turn)
            },
            at: at
        )
    }

    /// Запрос, пришедший во время другого прохода, не пропадает: он запускается сразу после него (если за это время
    /// не сменилась фаза экранов — тогда `cancelBackgroundWork` его отменяет).
    private func startDeferredPass() {
        guard let next = deferredPass else { return }
        deferredPass = nil
        let gen = generation
        restoreTimer = Wakeup(
            task: Task {
                guard gen == generation else { return }
                _ = await performRestore(
                    origin: next.origin, dryRun: next.origin == .verification ? false : mode == .shadow, only: next.only, turn: next.turn)
            },
            at: time.now()
        )
    }

    /// Дожидается фоновых задач, чей срок уже наступил (в том числе порождённых по ходу дела); задачи, спящие до
    /// будущего срока, не ждёт. Нужен тестам: после продвижения часов они сразу получают результат.
    func drain() async {
        var awaited = Set<Task<Void, Never>>()
        while true {
            let now = time.now()
            let due = [restoreTimer, retryTimer, verifyTimer, desksTimer, postponedTimer].compactMap { $0 }
                .filter { $0.at <= now && !awaited.contains($0.task) }
            if due.isEmpty { return }
            for wakeup in due {
                awaited.insert(wakeup.task)
                await wakeup.task.value
            }
        }
    }

    private func endPass() {
        passRunning = false
        runningOrigin = nil
        let waiters = idleWaiters
        idleWaiters = []
        for waiter in waiters { waiter.resume() }
        startDeferredPass()
    }

    /// Возвращается, когда никакой проход (восстановление или отмена) не идёт. Ждёт его «Вернуть» (автоматический проход) и тесты.
    func waitForIdle() async {
        if !passRunning { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func cancelBackgroundWork() {
        restoreTimer?.task.cancel()
        retryTimer?.task.cancel()
        verifyTimer?.task.cancel()
        desksTimer?.task.cancel()
        postponedTimer?.task.cancel()
        restoreTimer = nil
        autoRestoreArmed = false
        retryTimer = nil
        verifyTimer = nil
        desksTimer = nil
        postponedTimer = nil
        deferredPass = nil
        postponedPass = nil
    }

    // MARK: Доступ к Accessibility

    /// Обращения к Accessibility идут по одному: опрос для снимка, опрос для восстановления и перемещения не пересекаются.
    /// Иначе второй опрос видел бы приложения, которые читает первый, «занятыми» и принимал бы их за зависшие.
    private func acquireAccess() async {
        if !accessBusy {
            accessBusy = true
            return
        }
        await withCheckedContinuation { accessWaiters.append($0) }
    }

    private func releaseAccess() {
        if accessWaiters.isEmpty {
            accessBusy = false
        } else {
            accessWaiters.removeFirst().resume()  // владение переходит следующему в очереди
        }
    }

    private func exclusiveScan(epoch: DisplayEpoch) async -> WindowScan {
        await acquireAccess()
        defer { releaseAccess() }
        let scan = await DesktopScan.scan(source: source, desktops: desktops, slots: epoch.slots)
        noteScan(scan)
        return scan
    }

    /// Запоминает, что показал опрос: сколько окон видно Accessibility и сколько знает оконный сервер (строка «видно N из M»). Окна
    /// завершившихся процессов больше не «поставлены нами».
    private func noteScan(_ scan: WindowScan) {
        lastScanCounts = (seen: scan.windows.count, known: scan.windowServerCount)
        guard !scan.runningPIDs.isEmpty else { return }
        placedHandles = placedHandles.filter { scan.runningPIDs.contains($0.value.pid) }
        pairedWindows = pairedWindows.filter { scan.runningPIDs.contains($0.value.pid) }
    }

    /// Запоминает, с каким окном оконного сервера запись в паре НА СВОЁМ столе. Стол окна известен только по надёжным столам опроса
    /// (иначе он «неизвестен»), так что ненадёжный опрос ничего не запоминает. Пары через исключения (окно стоит на другом столе или
    /// на другом экране: поставлено нами, то же окно, двойник с другой панели) не запоминаются: двойника так не узаконить.
    private func rememberPairs(_ pairs: [UUID: WindowHandle], records: [WindowRecord], scan: WindowScan) {
        guard !pairs.isEmpty else { return }
        let byHandle = Dictionary(scan.windows.map { ($0.handle, $0) }, uniquingKeysWith: { first, _ in first })
        for record in records {
            guard let handle = pairs[record.id], let window = byHandle[handle], let number = window.windowNumber,
                  let desktopID = record.desktopID, window.desktop == .on(desktopID)
            else { continue }
            pairedWindows[record.id] = PairedWindow(number: number, pid: handle.pid)
        }
    }

    /// Номера окон, с которыми записи в паре (для запрета пары по столам).
    private var pairedNumbers: [UUID: Int] { pairedWindows.mapValues(\.number) }

    /// Перемещение с потолком по времени: зависший порт не должен держать проход (и условия снимка) вечно. Отмена
    /// прохода передаётся перемещателю — он перестаёт писать. Когда победил потолок, брошенное перемещение отменяется
    /// тоже: иначе приложение, очнувшись, дописало бы проходы 2–3 уже после конца прохода, при открытых условиях снимка.
    private func moveWithDeadline(_ request: MoveRequest) async -> MoveResult {
        let race = FirstResult<MoveResult>()
        let mover = self.mover
        let moveTask = Task.detached { race.offer(await mover.move(request)) }
        let sleepUntil = time.sleepUntil
        let deadline = time.now() + settings.moveDeadline
        let timer = Task.detached {
            do { try await sleepUntil(deadline) } catch { return }
            race.offer(MoveResult(outcome: .appUnresponsive))
        }
        let result = await withTaskCancellationHandler {
            await race.value()
        } onCancel: {
            moveTask.cancel()
        }
        timer.cancel()
        moveTask.cancel()  // если перемещение уже закончилось, отмена ничего не меняет
        return result
    }

    // MARK: Восстановление

    /// «Применить окна» по кнопке владельца. `dryRun: true` — только план («сдвинула бы N окон»). Явное действие
    /// не зависит от режима тени и от счётчиков прежних попыток.
    public func restoreNow(dryRun: Bool) async -> RestoreReport {
        await performRestore(origin: .manual, dryRun: dryRun)
    }

    /// - Parameter turn: номер выбранной расстановки (`arrangementTurn`), к которой относится проход; `nil` — нынешняя. Проверка и
    ///   повтор отложенных от прежней выбранной ничего не делают.
    /// «Вернуть», пришедшее во время АВТОМАТИЧЕСКОГО прохода (после подтверждения набора, повтор отложенных, проверка), ждёт его конца —
    /// не больше трёх проходов подряд — и идёт следом; во время отмены и другого «Вернуть» — по-прежнему «возврат уже идёт».
    private func performRestore(origin: Origin, dryRun: Bool, only: Set<UUID>? = nil, turn: Int? = nil) async -> RestoreReport {
        if origin == .manual {
            var waits = 0
            while passRunning, let running = runningOrigin, running != .manual, waits < 3 {
                await waitForIdle()
                waits += 1
            }
        }
        guard let epoch else { return RestoreReport(outcome: .displaysNotVerified) }
        if origin == .verified, autoRestoreSuppressed == generation {
            log("window.restore_skipped", ["reason": "adopted", "origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .noProfile)
        }
        let passTurn = turn ?? arrangementTurn
        guard !passRunning else {
            if origin != .manual {
                let request = PassRequest(origin: origin, only: only, turn: passTurn)
                deferredPass = deferredPass.map { $0.merged(with: request) } ?? request
            }
            log("window.restore_busy", ["origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .busy)
        }
        passRunning = true
        runningOrigin = origin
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
        await acquireAccess()
        defer { releaseAccess() }
        guard gen == generation else { return RestoreReport(outcome: .aborted) }
        let scan = await DesktopScan.scan(source: source, desktops: desktops, slots: epoch.slots)
        noteScan(scan)
        guard gen == generation else { return RestoreReport(outcome: .aborted) }
        let areas = await areaProvider.areas(for: epoch)
        guard gen == generation else { return RestoreReport(outcome: .aborted) }
        // Проверка и повтор отложенных — продолжение плана прежней выбранной: пока шёл опрос, выбрали другую — окна не трогаем.
        let continuesAPlan = origin == .verification || origin == .pending
        guard !continuesAPlan || passTurn == arrangementTurn else {
            log("window.restore_skipped", ["reason": "arrangement_changed", "origin": .string(origin.rawValue)])
            return RestoreReport(outcome: .aborted)
        }
        if !dryRun {
            guard !scan.desktopsChangedDuringScan else { return postponeForDesktopChange(origin: origin, only: only, turn: passTurn) }
            postponedInARow = 0
        }
        lastPlanInput = (scan, areas, generation)

        // Явное действие игнорирует счётчики и «владелец сдвинул»; применённое явное — ещё и стирает их.
        let isManual = origin == .manual
        if isManual {
            if !dryRun { epochState = EpochState() }
        } else {
            detectOwnerOverrides(in: scan)
        }
        // План строится по записям на этот момент, а не на начало прохода: за время ожиданий владелец мог править профиль.
        let planTurn = arrangementTurn
        let records = (document.profile(for: epoch.fingerprint) ?? profile).activeRecords
        let plannedPlacements = Dictionary(records.map { ($0.id, $0.placement) }, uniquingKeysWith: { first, _ in first })
        let plan = RestorePlanner.plan(records: records, scan: scan, areas: areas, options: planOptions(only: only, manual: isManual))
        rememberGhosts(of: plan, records: records, only: only)
        rememberPairs(plan.pairs, records: records, scan: scan)
        rememberMisplaced(of: framesPlan(plan, isManual: isManual, records: records, scan: scan, areas: areas, only: only), scan: scan, only: only)
        ledger.update(covering: only, with: plan.pending)
        var report = RestoreReport(outcome: dryRun ? .dryRun : .applied, plan: plan)

        if dryRun {
            log("window.shadow", [
                "origin": .string(origin.rawValue), "epoch": .int(epoch.number), "would_move": .int(plan.wouldMove),
                "pending": .int(plan.pending.count), "skipped": .int(plan.skipped.count), "untouched": .int(plan.untouchedWindows),
            ])
            lastRestore = summary(origin: origin, dryRun: true, report: report, plan: plan, aborted: false)
            armUnresponsiveRetry()
            publishStatus()
            return report
        }

        // Применение. Условия снимка закрыты, пока идёт проход и ещё 10 с после него.
        gate.restoreStarted()
        updater.invalidateBaseline()
        cadence.invalidate()
        var aborted = false
        var journal: [UndoEntry] = []
        if !plan.moves.isEmpty {
            restoreProgress = RestoreProgress(done: 0, total: plan.moves.count)
            publishStatus()
        }
        let numberByHandle = Dictionary(
            scan.windows.compactMap { window in window.windowNumber.map { (window.handle, $0) } }, uniquingKeysWith: { first, _ in first })
        for move in plan.moves {
            if gen != generation {
                aborted = true
                break
            }
            // Владелец мог перенести призрака или сменить слой, пока шёл проход: цель плана устарела, это окно не трогаем
            // (следующий проход, в том числе проверка через несколько секунд, поставит его по новой записи).
            guard isUnchanged(move.recordID, placement: plannedPlacements[move.recordID], in: epoch) else {
                restoreProgress?.done += 1
                publishStatus()
                continue
            }
            let result = await moveWithDeadline(MoveRequest(handle: move.handle, target: move.to))
            if gen != generation {
                // Фаза экранов сменилась прямо во время перемещения: итог (особенно обратное чтение) недостоверен и
                // относится уже не к этой эпохе. Не учитываем его ни в счётчиках, ни в выученных размерах.
                aborted = true
                break
            }
            epochState.attempts[move.recordID, default: 0] += 1
            switch result.outcome {
            case .moved: report.moved += 1
            case .clamped: report.clamped += 1
            case .refused: report.refused += 1
            case .appUnresponsive: report.unresponsive += 1
            }
            if result.outcome == .refused || result.outcome == .appUnresponsive {
                report.failedMoves.append(FailedMove(recordID: move.recordID, bundleID: move.bundleID, outcome: result.outcome))
            }
            if result.outcome == .moved || result.outcome == .clamped {
                let landedFrame = result.finalFrame ?? move.to
                journal.append(UndoEntry(recordID: move.recordID, handle: move.handle, original: move.from, landed: landedFrame))
                // «Поставлено нами» — только пока запись та же (во время перемещения могли выбрать другую расстановку или перенести
                // призрака): иначе осталась бы память о записях, которых в выбранной уже нет.
                if isUnchanged(move.recordID, placement: plannedPlacements[move.recordID], in: epoch) {
                    epochState.landed[move.recordID] = Landed(handle: move.handle, original: move.from, frame: landedFrame, at: time.now())
                    placedHandles[move.recordID] = move.handle  // поставили сами: пара по столам не рвётся
                }
                noteMoved(move.recordID, number: numberByHandle[move.handle], to: landedFrame)
                learnMinimumSize(bundleID: move.bundleID, requested: move.to.size, final: landedFrame.size, before: move.from.size, clamped: result.outcome == .clamped)
            }
            // Окно встало, куда просили, — призрак «на месте». «Ограничено» и отказ оставляют прежний вывод плана: окно не
            // там, и дальше решит следующий план.
            if result.outcome == .moved, isUnchanged(move.recordID, placement: plannedPlacements[move.recordID], in: epoch) {
                ghostStates[move.recordID] = .inPlace
            }
            restoreProgress?.done += 1
            publishStatus()
        }
        restoreProgress = nil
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
        // Выбранная расстановка сменилась посреди прохода: план был прежней — ни проверки, ни повтора (окна её записей, которых в
        // выбранной уже нет, пропущены проверкой «запись та же»).
        if !aborted, planTurn == arrangementTurn {
            if plan.wouldMove > 0 { scheduleVerification(turn: planTurn) }
            armUnresponsiveRetry()
        }
        publishStatus()
        return report
    }

    /// Записи не отвечающих приложений повторяются по таймеру (приложение после пробуждения оживает само).
    private func armUnresponsiveRetry() {
        if ledger.scheduleUnresponsiveRetry(at: time.now()) { scheduleRetry() }
    }

    /// Открытый стол сменился за время опроса НАСТОЯЩЕГО прохода: окна опроса — с разных столов, пары по столам ненадёжны (двойник с
    /// одного стола занял бы место окна другого). Ничего не двигаем и ничего не решаем: отложенные остаются отложенными, план и память
    /// о призраках — прежние. Автоматический проход повторяется сам через `spaceSettleDelay` (не больше `maximumDesktopPostponements`
    /// раз подряд), «Вернуть» — честный отказ: владелец нажмёт ещё раз, когда переход закончится.
    private func postponeForDesktopChange(origin: Origin, only: Set<UUID>?, turn: Int) -> RestoreReport {
        let retry = origin != .manual && postponedInARow < settings.maximumDesktopPostponements
        if retry {
            postponedInARow += 1
            schedulePostponedPass(PassRequest(origin: origin, only: only, turn: turn))
        }
        log("window.restore_postponed", ["origin": .string(origin.rawValue), "why": "desktop_changed", "retry": .bool(retry)])
        publishStatus()
        return RestoreReport(outcome: .aborted, desktopChanged: true)
    }

    private func schedulePostponedPass(_ request: PassRequest) {
        postponedPass = postponedPass.map { $0.merged(with: request) } ?? request
        postponedTimer?.task.cancel()
        let gen = generation
        let at = time.now() + settings.spaceSettleDelay
        postponedTimer = Wakeup(
            task: Task {
                do { try await time.sleepUntil(at) } catch { return }
                guard gen == generation, let next = takePostponedPass() else { return }
                _ = await performRestore(
                    origin: next.origin, dryRun: next.origin == .verification ? false : mode == .shadow, only: next.only, turn: next.turn)
            },
            at: at
        )
    }

    private func takePostponedPass() -> PassRequest? {
        defer { postponedPass = nil }
        return postponedPass
    }

    /// Окно, ушедшее с места, куда мы его поставили: если за это время мышью тащили окно или прошло больше
    /// `systemSettleWindow`, это владелец — запись больше не трогаем в эту эпоху. Иначе ушло само: поставим снова.
    /// Окно, вернувшееся туда, где стояло ДО нас, — работа системы (владелец его не «возвращает» в свалку).
    private func detectOwnerOverrides(in scan: WindowScan) {
        guard !epochState.landed.isEmpty else { return }
        let now = time.now()
        let dragIdle = drag.secondsSinceLastDrag()
        let byHandle = Dictionary(scan.windows.map { ($0.handle, $0) }, uniquingKeysWith: { first, _ in first })
        for (recordID, landed) in epochState.landed where !epochState.overridden.contains(recordID) {
            guard let window = byHandle[landed.handle] else { continue }
            if FrameTolerance.standard.isWithin(window.frame, of: landed.frame) { continue }
            if FrameTolerance.standard.isWithin(window.frame, of: landed.original) { continue }
            let sinceLanding = (now - landed.at).inSeconds
            if dragIdle < sinceLanding || sinceLanding > settings.systemSettleWindow.inSeconds {
                epochState.overridden.insert(recordID)
                log("window.owner_override", ["epoch": .int(epoch?.number ?? 0)])
            }
        }
    }

    /// Минимальный размер окна приложения. Учится осторожно: запоминается итог, только когда приложение «упёрлось» —
    /// итог заметно больше запроса (больше 16 пт и 5 %), а окно при этом не выросло. Шаг строк в терминале или запоздалая
    /// подгонка размера (итог на несколько пунктов больше запроса) минимумом НЕ считаются. Из нескольких наблюдений
    /// берётся меньшее: ошибочно завысить минимум хуже, чем занизить.
    private func learnMinimumSize(bundleID: String, requested: CGSize, final: CGSize, before: CGSize, clamped: Bool) {
        guard clamped else { return }
        var minimum = document.minimumSizes[bundleID] ?? .zero
        let original = minimum
        func update(_ requested: CGFloat, _ final: CGFloat, _ before: CGFloat, _ learned: inout CGFloat) {
            let slack = FrameTolerance.standard.sizeSlack(for: final)
            guard final - requested >= max(16, 0.05 * requested), final <= before + slack else { return }
            learned = learned > 0 ? min(learned, final) : final
        }
        update(requested.width, final.width, before.width, &minimum.width)
        update(requested.height, final.height, before.height, &minimum.height)
        guard minimum != original else { return }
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

    /// Места «до» записаны в координатах конкретного набора экранов: при смене набора возвращать окна по ним нельзя.
    private func forgetUndoJournal() {
        undoJournal = []
        undoEpoch = nil
    }

    private func summary(origin: Origin, dryRun: Bool, report: RestoreReport, plan: RestorePlan, aborted: Bool) -> RestoreSummary {
        var pendingReasons: [PendingReason: Int] = [:]
        for record in plan.pending { pendingReasons[record.reason, default: 0] += 1 }
        var skippedReasons: [PlanSkipReason: Int] = [:]
        for skip in plan.skipped { skippedReasons[skip.reason, default: 0] += 1 }
        var pendingDesktops: [PendingDesktop: Int] = [:]
        for record in plan.pending where record.reason == .otherDesktop {
            if let desktop = record.desktop { pendingDesktops[desktop, default: 0] += 1 }
        }
        return RestoreSummary(
            at: wallDate(), origin: origin.rawValue, dryRun: dryRun, wouldMove: plan.wouldMove,
            moved: report.moved, clamped: report.clamped, refused: report.refused, unresponsive: report.unresponsive,
            skipped: plan.skipped.count, pending: plan.pending.count, aborted: aborted,
            pendingReasons: pendingReasons, skippedReasons: skippedReasons, pendingDesktops: pendingDesktops
        )
    }

    // MARK: Отмена

    /// «Отменить»: возвращает окна, сдвинутые последним восстановлением, на прежние места. Окно, которое с тех пор
    /// двигали (или которого уже нет), не трогается. Журнал действует только в том наборе экранов, где он записан.
    public func undoLastRestore() async -> UndoReport {
        guard let epoch else { return UndoReport(outcome: .displaysNotVerified) }
        guard !undoJournal.isEmpty, undoEpoch == epoch.number else { return UndoReport(outcome: .nothingToUndo) }
        guard !passRunning else { return UndoReport(outcome: .busy) }
        passRunning = true
        defer { endPass() }

        guard await ensureTrusted() else { return UndoReport(outcome: .noPermission) }
        let gen = generation
        await acquireAccess()
        defer { releaseAccess() }
        guard gen == generation else { return UndoReport(outcome: .aborted) }
        verifyTimer?.task.cancel()
        verifyTimer = nil
        let scan = await source.scan()
        noteScan(scan)
        guard gen == generation else { return UndoReport(outcome: .aborted) }

        var report = UndoReport(outcome: .undone)
        gate.restoreStarted()
        updater.invalidateBaseline()
        cadence.invalidate()
        let byHandle = Dictionary(scan.windows.map { ($0.handle, $0) }, uniquingKeysWith: { first, _ in first })
        var aborted = false
        for entry in undoJournal.reversed() {
            if gen != generation {
                aborted = true
                break
            }
            guard let window = byHandle[entry.handle], FrameTolerance.standard.isWithin(window.frame, of: entry.landed) else {
                report.skipped += 1
                continue
            }
            let result = await moveWithDeadline(MoveRequest(handle: entry.handle, target: entry.original))
            if result.outcome == .moved || result.outcome == .clamped {
                report.restored += 1
                noteMoved(entry.recordID, number: window.windowNumber, to: result.finalFrame ?? entry.original)
            } else {
                report.failed += 1
            }
            epochState.overridden.insert(entry.recordID)  // отменённое само не повторяется
            epochState.landed[entry.recordID] = nil
            placedHandles[entry.recordID] = nil
            ghostStates[entry.recordID] = .waiting  // окно вернулось на прежнее место, а само сюда уже не поедет
        }
        gate.restoreFinished(at: time.now())
        if aborted {
            report.outcome = .aborted
        } else {
            forgetUndoJournal()
        }
        log("window.undo", ["restored": .int(report.restored), "skipped": .int(report.skipped), "failed": .int(report.failed), "aborted": .bool(aborted)])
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

    /// Пишет документ целиком. `false` — файл только для чтения или запись не удалась (в журнале причина).
    @discardableResult
    private func persist() -> Bool {
        guard storeWritable else {
            log("window.store_readonly")
            return false
        }
        do {
            try store.save(document)
            return true
        } catch {
            // Описание ошибки кодирования несёт путь по ключам документа, а там лежат идентификаторы приложений: пишем
            // только вид ошибки и код системы.
            let detail: String
            if let failure = error as? StoreFile.Failure, case .io(let code) = failure {
                detail = "io(\(code))"
            } else {
                detail = String(describing: type(of: error))
            }
            log("window.store_error", ["error": .string(detail)])
            return false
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
