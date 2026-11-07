import CoreGraphics
import Foundation
import MonitorCore

/// Кто принимает «намёки» об изменении экранов (источник кладёт их всем получателям: журналу и координатору).
public protocol DisplayHintReceiver: Sendable {
    func ingest(_ hint: DisplayHint) async
}

extension DisplayRecorderCore: DisplayHintReceiver {}

/// Координатор слоя экранов: гоняет чистый стабилизатор и исполняет его действия — читает экраны, ставит таймеры, применяет
/// раскладку, публикует фазы для слоя окон и состояние для интерфейса. Сам решений не принимает.
///
/// По умолчанию автоприменение ВЫКЛЮЧЕНО (режим тени): координатор оценивает набор и пишет в журнал, что сделал бы,
/// но ничего не меняет. Включает владелец.
public actor DisplayCoordinator<C: Clock>: DisplayHintReceiver where C.Duration == Duration {
    let probe: any DisplayProbe
    let modes: any ModeCatalog
    let applier: any LayoutApplier
    let store: LayoutStore
    let sink: any EventSink
    let clock: C
    /// Паузы и пороги. Меняются из настроек (`updateConfig`) и действуют со следующего ожидания.
    private(set) var config: StabilizerConfig
    let wallTime: @Sendable () -> Date
    let startInstant: C.Instant

    var state = StabilizerState()
    private var timers: [StabilizerTimer: Task<Void, Never>] = [:]
    private var probeSequence = 0
    private var stopped = false
    /// Идёт проверка записи: колбэки от неё самой не должны запускать сбор и применение.
    var checking = false
    /// Проверка записи строит план (до заморозки): вторую в это время не начинаем.
    var checkPlanning = false
    /// Идёт смена разрешения по выбору владельца (`changeMode`): вторую, проверку записи и «Сохранить» в это время не начинаем.
    var modeChanging = false
    /// Владелец прячет («Спрятать») или показывает («Показать») второй вход монитора (`hideDuplicate`): смену разрешения, проверку
    /// записи, «Применить сейчас» и второе такое же в это время не начинаем.
    var hidingDuplicate = false
    /// Смена разрешения (и «Спрятать» второй вход) пишет сама: стабилизатор на это время стоит, как при проверке записи, — «Возвращать
    /// после сна» не поставит отвергнутый режим ещё раз и не застанет откат посреди своей записи.
    var modePause = false
    /// Сон и пробуждение, пришедшие за время паузы (по порядку).
    var pausedPower: [PowerEvent] = []
    /// Кто ждёт итога «Применить сейчас» (`applyNowAndWait`) и таймеры их сроков.
    private var applyWaiters: [UUID: CheckedContinuation<DisplayLayerStatus, Never>] = [:]
    private var applyWaiterTimers: [UUID: Task<Void, Never>] = [:]

    /// Фазы для слоя окон: `.unstable` на первый же колбэк, `.verified` — раскладка подтверждена, `.degraded` — нет.
    public nonisolated let phases: AsyncStream<DisplayPhase>
    private nonisolated let phaseContinuation: AsyncStream<DisplayPhase>.Continuation
    /// Состояние для интерфейса.
    public nonisolated let statuses: AsyncStream<DisplayLayerStatus>
    private nonisolated let statusContinuation: AsyncStream<DisplayLayerStatus>.Continuation

    public init(
        probe: any DisplayProbe,
        modes: any ModeCatalog,
        applier: any LayoutApplier,
        store: LayoutStore,
        sink: any EventSink,
        clock: C,
        config: StabilizerConfig = StabilizerConfig(),
        wallTime: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.probe = probe
        self.modes = modes
        self.applier = applier
        self.store = store
        self.sink = sink
        self.clock = clock
        self.config = config
        self.wallTime = wallTime
        self.startInstant = clock.now
        (phases, phaseContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(32))
        (statuses, statusContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(32))
    }

    // MARK: - Управление

    /// Загружает раскладки и оценивает нынешний набор экранов (как будто пришёл колбэк).
    public func start() async {
        // Файл мог быть прочитан раньше (настройка, пришедшая от окна до запуска): второе чтение потеряло бы след
        // повреждённого файла, который первое уже отложило в сторону.
        state.document = await store.current()
        state.autoApply = state.document.autoApply && !state.document.isReadOnly
        handle(.started)
    }

    public func ingest(_ hint: DisplayHint) {
        if modePause {
            // Идёт смена разрешения: колбэки от наших же записей сбор не запускают (как при проверке записи), а сон и пробуждение
            // запоминаются — сон посреди смены её прерывает, и стабилизатор узнает о нём, когда пауза кончится.
            if case .power(let event) = hint { pausedPower.append(event) }
            return
        }
        handle(.hint(hint))
    }

    /// Проверка записи начинается: стабилизатор замирает (таймеры сняты, события игнорируются), чтобы он не вмешивался в наши сдвиги.
    func beginCheckPause() {
        checking = true
        // Просьба «применить сейчас» (если она ещё жива) в проверку не переносится: ожидающий получает отказ, флаг снят.
        state.forceApply = false
        resolveApplyWaiters(with: .failed(.precondition("идёт проверка записи")))
        for task in timers.values { task.cancel() }
        timers.removeAll()
        // Слой окон замирает сразу: экраны вот-вот сдвинутся, окна поедут вместе с ними, и снимок в эти секунды записал бы окна
        // не на те места. Снова подтверждённый набор слой получит, когда проверка кончится и набор оценят заново.
        phaseContinuation.yield(.unstable(since: wallTime()))
        state.unstablePublished = true
    }

    /// Смена разрешения начинается: стабилизатор замирает (таймеры сняты, колбэки не запускают сбор), слой окон — сразу («неустойчиво»):
    /// экраны вот-вот сменят размер, и окна поедут вместе с ними.
    func beginModePause() {
        modePause = true
        pausedPower = []
        for task in timers.values { task.cancel() }
        timers.removeAll()
        phaseContinuation.yield(.unstable(since: wallTime()))
        state.unstablePublished = true
    }

    /// Смена разрешения кончилась: стабилизатор получает раскладку из файла (новую или возвращённую) и сразу, без тишины, сверяет с ней
    /// то, что стоит (`snapshot`). Уснули за время смены — узнаёт о сне; проснулись — собирает набор заново, как после пробуждения.
    /// - Parameter changed: сколько экранов смена поменяла и оставила так (0 — откат или отказ).
    func endModePause(snapshot: DisplaySnapshot, document: LayoutDocument, changed: Int) {
        modePause = false
        state.document = document
        state.autoApply = document.autoApply && !document.isReadOnly
        state.phase = .idle
        let power = pausedPower.last
        pausedPower = []
        if let power {
            handle(.hint(.power(power)))
        } else {
            handle(.ownerChangeFinished(snapshot, changed: changed))
        }
    }

    /// Последнее событие питания за время паузы — сон.
    var asleepDuringModePause: Bool {
        guard let last = pausedPower.last else { return false }
        return last == .sleep || last == .screensSleep
    }

    /// Проверка записи закончилась: стабилизатор оживает и заново оценивает набор экранов.
    func endCheckPause() {
        checking = false
        state.phase = .idle
        handle(.started)
    }

    /// Раскладки изменились (владелец сохранил профиль): перечитать.
    public func reloadDocument() async {
        let document = await store.current()
        // Пока идёт проверка записи или смена разрешения (или координатор остановлен), события не обрабатываются: документ
        // запоминаем, оценка — потом.
        guard !stopped, !checking, !modePause else {
            state.document = document
            state.autoApply = document.autoApply && !document.isReadOnly
            return
        }
        // Прежний документ остаётся в состоянии до обработки события: по нему стабилизатор видит, изменился ли подбор профиля.
        handle(.documentChanged(document))
    }

    public func setAutoApply(_ enabled: Bool) async throws {
        try await store.setAutoApply(enabled)
        guard !stopped else { return }
        if checking || modePause {
            // Идёт проверка записи: события не обрабатываются, но выбор владельца терять нельзя — иначе окно показывало бы «включено»,
            // а слой остался бы прежним до следующего сохранения раскладки. Запоминаем; набор оценят заново, когда проверка кончится.
            state.autoApply = enabled
            state.document.autoApply = enabled
            return
        }
        handle(.autoApplyChanged(enabled))
    }

    /// «Применить сейчас» с ожиданием итога: возвращается, когда цикл дошёл до конца (применено, уже верно, нет профиля, набор
    /// неполный, отказ, сон) или вышел срок. Просьба и ожидание — один шаг актора: итог чужого цикла, закончившегося до просьбы,
    /// не подменит ответ.
    public func applyNowAndWait(timeout: Duration = .seconds(90)) async -> DisplayLayerStatus {
        guard !stopped else { return .failed(.precondition("координатор остановлен")) }
        guard !checking else { return .failed(.precondition("идёт проверка записи")) }
        guard !hidingDuplicate else { return .failed(.precondition(HideRefusal.busyReason)) }
        guard !modePause else { return .failed(.precondition("идёт смена разрешения")) }
        let id = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<DisplayLayerStatus, Never>) in
            applyWaiters[id] = continuation
            let clock = self.clock
            applyWaiterTimers[id] = Task { [weak self] in
                do { try await clock.sleep(for: timeout) } catch { return }
                await self?.expireApplyWaiter(id)
            }
            handle(.applyNowRequested)
        }
    }

    /// Кто-то ждёт итога «Применить сейчас» или просьба ещё в силе: идёт применение по нажатию владельца.
    var applyRequested: Bool { !applyWaiters.isEmpty || state.forceApply }

    var isStopped: Bool { stopped }

    /// Идёт смена разрешения по выбору владельца: экраны вот-вот сменят размер, снимать их как раскладку нельзя.
    public var isChangingMode: Bool { modeChanging }

    /// Владелец прячет или показывает второй вход: набор вот-вот сменится, снимать его как раскладку и писать что-то ещё нельзя.
    public var isHidingDuplicate: Bool { hidingDuplicate }


    /// Срок ожидания вышел: ожидающий получает «не дождалась», а просьба снимается вместе с ним (если больше никто не ждёт). Цикл
    /// дальше идёт как обычно: при выключенном автоприменении он ничего не запишет, а владелец, увидев «не дождалась», нажмёт снова.
    private func expireApplyWaiter(_ id: UUID) {
        guard applyWaiters[id] != nil else { return }
        resolveApplyWaiter(id, with: .failed(.mismatch("не дождалась ответа")))
        if applyWaiters.isEmpty { handle(.applyNowWithdrawn) }
    }

    private func resolveApplyWaiter(_ id: UUID, with status: DisplayLayerStatus) {
        applyWaiterTimers.removeValue(forKey: id)?.cancel()
        applyWaiters.removeValue(forKey: id)?.resume(returning: status)
    }

    private func resolveApplyWaiters(with status: DisplayLayerStatus) {
        for id in Array(applyWaiters.keys) { resolveApplyWaiter(id, with: status) }
    }

    /// Владелец поправил паузы в настройках. Идущее ожидание не перезапускается: новые значения берёт следующее.
    public func updateConfig(_ change: @Sendable (inout StabilizerConfig) -> Void) {
        change(&config)
    }

    /// «Применить сейчас» (даже при выключенном автоприменении): перечитать набор и применить подходящий профиль.
    public func applyNow() {
        handle(.applyNowRequested)
    }

    public func stop() {
        stopped = true
        resolveApplyWaiters(with: .failed(.precondition("координатор остановлен")))
        for task in timers.values { task.cancel() }
        timers.removeAll()
        phaseContinuation.finish()
        statusContinuation.finish()
    }

    /// Для тестов и интерфейса: нынешнее состояние стабилизатора.
    public var currentState: StabilizerState { state }

    /// Идёт проверка записи (или строится её план): экраны сдвинуты или вот-вот сдвинутся, снимать их как раскладку нельзя.
    public var isChecking: Bool { checking || checkPlanning }

    // MARK: - Ход событий

    func handle(_ event: StabilizerEvent) {
        guard !stopped, !checking, !modePause else { return }
        let now = startInstant.duration(to: clock.now)
        let effects = Stabilizer.reduce(&state, event, now: now, wall: wallTime(), config: config)
        for effect in effects { run(effect) }
    }

    private func run(_ effect: StabilizerEffect) {
        switch effect {
        case .probe:
            probeSequence += 1
            let sequence = probeSequence
            let probe = self.probe
            Task { [weak self] in
                let snapshot = await probe.snapshot()
                await self?.deliver(snapshot, sequence: sequence)
            }
        case .probeModes(let ids):
            let modes = self.modes
            Task { [weak self] in
                var result: [UInt32: [ModeSpec]] = [:]
                for id in ids { result[id] = await modes.modes(for: id) }
                await self?.handleAsync(.modesProbed(result))
            }
        case .schedule(let timer, let after):
            timers[timer]?.cancel()
            let clock = self.clock
            timers[timer] = Task { [weak self] in
                do { try await clock.sleep(for: after) } catch { return }
                await self?.handleAsync(.timerFired(timer))
            }
        case .cancel(let timer):
            timers[timer]?.cancel()
            timers[timer] = nil
        case .apply(let plan):
            let applier = self.applier
            Task { [weak self] in
                let result = await applier.commit(plan)
                await self?.handleAsync(.applyFinished(result))
            }
        case .publish(let phase):
            phaseContinuation.yield(phase)
        case .status(let status):
            statusContinuation.yield(status)
            if status.endsCycle { resolveApplyWaiters(with: status) }
        case .log(let event):
            sink.record(event)
        }
    }

    private func deliver(_ snapshot: DisplaySnapshot, sequence: Int) {
        // Устаревший ответ пробы (успела уйти более новая) выбрасываем: состояние не должно откатываться назад.
        guard sequence == probeSequence else { return }
        handle(.probed(snapshot))
    }

    private func handleAsync(_ event: StabilizerEvent) {
        handle(event)
    }

}
