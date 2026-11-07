import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Слой экранов для окна программы. Окно разговаривает с портом `DisplayControlling`; здесь он исполняется поверх
// `DisplayCoordinator` (когда и что применять), `LayoutStore` (сохранённые раскладки) и пробы экранов (что стоит сейчас).
//
// Адаптер сам решений не принимает: сохранить, применить, показать разницу — всё делают нижние слои, он лишь переводит
// их значения в простые значения порта и держит поток состояний для окна (первым — текущее, дальше — каждое изменение).
//
// ⛔ Запись раскладки в систему идёт только через координатор. Адаптер экраны не двигает.
// ═══════════════════════════════════════════════════════════════════════════════

public final class DisplayControlAdapter<C: Clock>: DisplayControlling, Sendable where C.Duration == Duration {
    private struct Book {
        /// Состояние слоя до наложения состояния файла (для «ждём с такого-то момента»).
        var base: DisplayStatus
        var started = false
        var pump: Task<Void, Never>?
        /// Владелец уже сохранил раскладку после повреждения файла: «файл повреждён» больше не показываем.
        var corruptAcknowledged = false
        /// Хвост очереди публикаций: каждая следующая ждёт предыдущую.
        var publishTail: Task<Void, Never>?
        /// Как был подключён монитор места, когда его видели в этом запуске: у пропавшего (выключили DisplayLink, вынули провод) окно
        /// так и знает, что ждёт панель DisplayLink. Только память.
        var links: [SlotID: MonitorLink] = [:]
    }

    private let coordinator: DisplayCoordinator<C>
    private let store: LayoutStore
    private let probe: any DisplayProbe
    private let sink: any EventSink
    private let wall: @Sendable () -> Date
    private let autoApplyChanged: @Sendable (Bool) async -> Void
    private let connections: (any DisplayConnectionProbing)?
    private let installer: (any DisplayLinkInstalling)?
    private let broadcast: StateBroadcast<DisplayLayerState>
    private let book: Mutex<Book>

    /// - Parameters:
    ///   - autoApplyChanged: вызывается при каждом переключении «автовосстановления»: один переключатель ведёт и экраны, и окна.
    ///   - connections: как подключены мониторы и что с драйвером DisplayLink (только чтение); `nil` — окно об этом не узнаёт.
    ///   - installer: установка DisplayLink Manager с сайта производителя (по нажатию владельца); `nil` — установки нет.
    public init(
        coordinator: DisplayCoordinator<C>,
        store: LayoutStore,
        probe: any DisplayProbe,
        sink: any EventSink = NullEventSink(),
        wall: @escaping @Sendable () -> Date = { Date() },
        connections: (any DisplayConnectionProbing)? = nil,
        installer: (any DisplayLinkInstalling)? = nil,
        autoApplyChanged: @escaping @Sendable (Bool) async -> Void = { _ in }
    ) {
        self.coordinator = coordinator
        self.store = store
        self.probe = probe
        self.sink = sink
        self.wall = wall
        self.connections = connections
        self.installer = installer
        self.autoApplyChanged = autoApplyChanged
        // Пока слой ничего не сказал, честно: «экраны ещё разбираются».
        let initial = DisplayStatus.settling(since: wall())
        broadcast = StateBroadcast(DisplayLayerState(status: initial, hasProfile: false, setIsComplete: true))
        book = Mutex(Book(base: initial))
    }

    // MARK: Запуск

    /// Начинает слушать состояния координатора. Повторный вызов ничего не делает.
    public func start() {
        let first = book.withLock { book -> Bool in
            if book.started { return false }
            book.started = true
            return true
        }
        guard first else { return }
        let statuses = coordinator.statuses
        let pump = Task { [weak self] in
            for await status in statuses {
                guard let self else { return }
                await self.consume(status)
            }
        }
        book.withLock { $0.pump = pump }
        // Первое состояние даст сам слой: пока координатор не начал работу, его «покой» по умолчанию окну не показываем (мигнуло бы
        // «всё на месте»); до тех пор окно видит «экраны меняются» из начального значения потока.
    }

    public func stop() {
        book.withLock { book in
            book.pump?.cancel()
            book.pump = nil
            book.started = false
        }
    }

    // MARK: Поток состояний

    public func stateUpdates() -> AsyncStream<DisplayLayerState> {
        broadcast.stream()
    }

    private func consume(_ status: DisplayLayerStatus) async {
        await publish(status: status)
    }

    /// Перечитать состояние у слоя и отдать окну (после сохранения и удаления: сообщения слоя может не быть).
    private func refresh() async {
        await publish(status: nil)
    }

    /// Публикации идут строго по очереди, а состояние слоя читается уже внутри очереди: иначе две одновременные (сообщение слоя и
    /// «перечитать» после действия) могли бы выпустить значения в обратном порядке, и окно держало бы устаревшее состояние до
    /// следующего события. Последняя в очереди читает состояние позже всех, поэтому и остаётся в окне последней.
    /// - Parameter status: что сказал слой; `nil` — взять его нынешнее состояние.
    private func publish(status: DisplayLayerStatus?) async {
        let task: Task<Void, Never> = book.withLock { book in
            let previous = book.publishTail
            let task = Task { [self] in
                await previous?.value
                await emitCurrent(status: status)
            }
            book.publishTail = task
            return task
        }
        await task.value
    }

    private func emitCurrent(status given: DisplayLayerStatus?) async {
        let state = await coordinator.currentState
        let status = given ?? state.status
        let loadState = await store.loadState
        let now = wall()
        let value = book.withLock { book -> DisplayLayerState in
            let mapped = DisplayMapping.status(status, previous: book.base, now: now, lastApplyChanged: state.lastApplyChanged)
            book.base = mapped
            var shown = mapped
            switch loadState {
            case .corruptMovedAside where !book.corruptAcknowledged:
                shown = .storeCorrupt
            case .readOnlyNewerSchema:
                shown = .unavailable(reason: "файл раскладок записан более новой версией программы")
            default:
                break
            }
            return DisplayMapping.layerState(status: shown, snapshot: state.snapshot, document: state.document)
        }
        broadcast.emit(value)
    }

    // MARK: Что видно окну

    public func currentMonitors() async -> MonitorsCanvasModel {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        let state = await coordinator.currentState
        let waitingSince: Date?
        switch state.status {
        case .assembling(_, _, let since): waitingSince = since
        default: waitingSince = nil
        }
        // Подключения читаются один раз: по ним и места одноимённых мониторов на холсте, и подпись «через DisplayLink».
        guard let connections else {
            return DisplayMapping.canvas(snapshot: snapshot, document: document, waitingSince: waitingSince)
        }
        async let outputs = connections.nativeOutputs()
        async let driver = connections.driverStatus()
        let (nativeOutputs, status) = await (outputs, driver)
        let kinds = DisplayConnections.classify(snapshot.displays, outputs: nativeOutputs)
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: document, waitingSince: waitingSince, connections: kinds)
        return withConnections(canvas, snapshot: snapshot, document: document, kinds: kinds, driver: status)
    }

    /// Как подключён каждый монитор холста и что с драйвером DisplayLink. Подключённым — по видеовыходам Mac; неподключённым — как
    /// их видели в этом запуске (окно знает, что ждёт панель DisplayLink, даже когда её нет).
    private func withConnections(
        _ canvas: MonitorsCanvasModel, snapshot: DisplaySnapshot, document: LayoutDocument, kinds: [UInt32: DisplayConnection],
        driver status: DriverStatus
    ) -> MonitorsCanvasModel {
        let slots = DisplayMapping.slotsByDisplay(snapshot: snapshot, document: document, connections: kinds)
        var seen: [SlotID: MonitorLink] = [:]
        for display in snapshot.active {
            guard let slot = slots[display.runtimeID] else { continue }
            seen[slot] = DisplayMapping.link(kinds[display.runtimeID] ?? .unknown, driver: status)
        }
        let remembered = book.withLock { book -> [SlotID: MonitorLink] in
            for (slot, link) in seen where link != .unknown { book.links[slot] = link }
            return book.links
        }
        var result = canvas
        for index in result.monitors.indices {
            let slot = result.monitors[index].slot
            if result.monitors[index].presence == .active {
                result.monitors[index].link = seen[slot] ?? .unknown
            } else {
                result.monitors[index].link = remembered[slot] ?? .unknown
            }
        }
        if status.installed || status.adapterConnected {
            result.displayLink = DisplayLinkState(installed: status.installed, running: status.running, adapterConnected: status.adapterConnected)
        }
        return result
    }

    public func profiles() async -> [DisplayProfileSummary] {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        return DisplayMapping.summaries(snapshot: snapshot, document: document)
    }

    public func previewDiff() async -> LayoutDiff? {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        return DisplayMapping.diff(snapshot: snapshot, document: document)
    }

    // MARK: Действия владельца

    public func saveCurrentLayout() async -> ActionResult {
        // Во время проверки записи экраны сдвинуты нарочно: снимок попал бы в раскладку как «так надо». Окно сюда не пускает (идёт
        // действие), но защита не должна держаться только на окне.
        if await coordinator.isChecking { return .refused("идёт проверка мониторов — подождите, пока она закончится") }
        // Смена разрешения сама переписывает раскладку и ждёт итога: снимок посреди неё записал бы экраны наполовину сменившими размер.
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        // Второй вход вот-вот станет повтором (или перестанет): снимок посреди этого записал бы его своим экраном набора.
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        // Посреди сборки набора, записи или проверки сохранить нельзя: в раскладку попал бы наполовину собранный набор. Окно такие
        // моменты не пропускает, но состояние «файл повреждён» подменяет статус слоя, и окно перестаёт видеть, что слой занят.
        switch await coordinator.currentState.phase {
        case .collecting, .planningModes, .applying, .verifying:
            return .refused("мониторы ещё меняются — подождите несколько секунд и повторите")
        case .idle, .watching, .degraded, .suspended:
            break
        }
        let snapshot = await probe.snapshot()
        // Имя из паспорта — часть ключа экрана. Пока система его не прислала, ключ был бы пустым, и раскладка потом не нашла бы своих экранов.
        // Обычно имя приходит через долю секунды; держится пустым — macOS получила по кабелю запасной паспорт без имени (замер 24.10.2026),
        // и помогает только переподключение кабеля.
        if snapshot.active.contains(where: { !$0.evidence.isBuiltin && $0.evidence.name.isEmpty }) {
            return .refused("не запомнила — монитор не узнан, выньте и снова вставьте его кабель")
        }
        // Как подключены мониторы — тем же чтением, что у холста: одноимённый монитор напрямую получает запомненное место, а не номер.
        let kinds = await connectionKinds(snapshot)
        // Второй вход, о котором владелец ещё не решил, попал бы в набор своим экраном («средняя 2»): набор запоминается только после
        // решения — «Спрятать» или «Это другой монитор».
        let document = await store.current()
        if let suspect = DuplicateSuspicion.suspects(in: snapshot, connections: kinds, decisions: document.duplicates).first(where: \.isUndecided) {
            return .refused(DisplayTexts.duplicateUndecided(DisplayMapping.label(for: suspect.original)))
        }
        do {
            let profile = try await store.saveCurrent(snapshot: snapshot, connections: kinds)
            book.withLock { $0.corruptAcknowledged = true }
            await coordinator.reloadDocument()
            await refresh()
            return .done(count: profile.layouts.count)
        } catch {
            return .failed(Self.storeProblem(error))
        }
    }

    public func applyNow() async -> ActionResult {
        // Смена разрешения сама пишет раскладку и ждёт итога: «Вернуть» посреди неё подождёт.
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        let end = await coordinator.applyNowAndWait()
        await refresh()
        return DisplayTexts.applyResult(end)
    }

    public func setAutoApply(_ on: Bool) async {
        do {
            try await coordinator.setAutoApply(on)
        } catch {
            sink.record(LogEvent("settings.auto_apply_failed", ["on": .bool(on), "error": .string(Self.storeProblem(error))], at: wall()))
        }
        await autoApplyChanged(on)
    }

    public func setTuning(_ tuning: RestoreTuning) async {
        let levels = Self.quietLevels(base: tuning.settleSeconds)
        let afterWake = Duration.seconds(tuning.settleAfterWakeSeconds)
        let unknown = Duration.seconds(tuning.unknownSetSeconds)
        let partial = Duration.seconds(tuning.partialSetSeconds)
        await coordinator.updateConfig { config in
            config.quietLevels = levels
            config.quietAfterWake = afterWake
            config.unknownSetTimeout = unknown
            config.partialTimeout = partial
        }
    }

    public func deleteProfile(_ id: String) async -> ActionResult {
        // Посреди смены разрешения раскладка набора переписана и, если система не примет, вернётся прежней: удалять её сейчас нельзя.
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        let document = await store.current()
        guard let profile = document.profiles.first(where: { $0.fingerprint == id }) else { return .nothingToDo }
        do {
            try await store.delete(profile: profile.id)
            await coordinator.reloadDocument()
            await refresh()
            return .done()
        } catch {
            return .failed(Self.storeProblem(error))
        }
    }

    // MARK: Проверка записи

    /// Живая проверка записи: что именно сдвигать, выбирается по подключённым экранам (обмен двух панелей одного размера или
    /// сдвиг крайней правой). Экраны на несколько секунд меняются — вызывать только по нажатию владельца, после подтверждения.
    public func checkWrite(_ check: WriteCheck) async -> ActionResult {
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        let snapshot = await probe.snapshot()
        let document = await store.current()
        switch WriteCheckChoice.kind(for: check, snapshot: snapshot, document: document) {
        case .refuse(let why):
            return .refused(why)
        case .run(let kind):
            return await runWriteCheck(kind)
        }
    }

    /// Сама проверка: сдвинуть экраны на сеанс, подождать `hold`, вернуть.
    func runWriteCheck(_ kind: WriteCheckKind, hold: Duration = .seconds(20)) async -> ActionResult {
        let report = await coordinator.runWriteCheck(kind, hold: hold)
        await refresh()
        return DisplayTexts.writeCheckResult(report)
    }

    // MARK: Мелочи

    /// Паузы перед проверкой раскладки: с каждой помехой растут (3 → 6 → 12 → 30 с при настройках по умолчанию).
    static func quietLevels(base: Int) -> [Duration] {
        let first = max(1, base)
        return [
            .seconds(first),
            .seconds(max(6, first * 2)),
            .seconds(max(12, first * 4)),
            .seconds(max(30, first * 10)),
        ]
    }

    // MARK: Разрешение

    /// Варианты разрешения подключённого экрана — только чтение. Место ищется так же, как на холсте (назначенное владельцем или
    /// предложенное по имени), поэтому варианты есть и у набора, раскладка которого ещё не запомнена; поставить их можно только на
    /// подтверждённом наборе (`setMode`).
    public func modeOptions(for slot: SlotID) async -> [DisplayModeOption] {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        let slots = DisplayMapping.slotsByDisplay(snapshot: snapshot, document: document, connections: await connectionKinds(snapshot))
        guard let display = snapshot.active.first(where: { slots[$0.runtimeID] == slot }) else { return [] }
        return await coordinator.modeChoices(for: display).map(DisplayMapping.option)
    }

    /// Подключение каждого экрана снимка — одно чтение видеовыходов Mac (как у холста). Без чтения подключений — пусто: тогда одноимённые
    /// мониторы-соперники получают номера мест.
    private func connectionKinds(_ snapshot: DisplaySnapshot) async -> [UInt32: DisplayConnection] {
        guard let connections else { return [:] }
        return DisplayConnections.classify(snapshot.displays, outputs: await connections.nativeOutputs())
    }

    /// Поставить разрешение по нажатию владельца: слой экранов записывает его в раскладку набора, применяет и проверяет по факту
    /// (`DisplayCoordinator.changeMode`); здесь — только перевод итога в слова.
    public func setMode(_ optionID: String, for slot: SlotID) async -> ActionResult {
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        let report = await coordinator.changeMode(of: slot, to: optionID)
        await refresh()
        return DisplayTexts.modeResult(report)
    }

    // MARK: Второй вход

    /// «Спрятать» по нажатию владельца: плитка холста `slot` должна быть вторым входом (строгое подозрение, `DuplicateSuspicion`) —
    /// тем же чтением подключений и мест, что у холста; дальше пишет и проверяет слой (`DisplayCoordinator.hideDuplicate`), решение
    /// запоминает он же. Здесь — только перевод места в ключи и итога в слова.
    public func hideDuplicate(_ slot: SlotID) async -> ActionResult {
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        guard let suspect = await suspect(at: slot) else { return .refused(DisplayTexts.notADuplicate) }
        let report = await coordinator.hideDuplicate(suspect.duplicate.key, of: suspect.original.key)
        await refresh()
        return DisplayTexts.hideResult(report)
    }

    /// «Это другой монитор»: запомнить «не прятать» для пары плитки `slot`; экраны не меняются, слой перечитывает решения.
    public func notDuplicate(_ slot: SlotID) async -> ActionResult {
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        guard let suspect = await suspect(at: slot) else { return .refused(DisplayTexts.notADuplicate) }
        do {
            try await store.setDuplicateDecision(DuplicateDecision(
                duplicate: suspect.duplicate.key, original: suspect.original.key, hide: false, decidedAt: wall()))
        } catch {
            return .failed(Self.storeProblem(error))
        }
        await coordinator.reloadDocument()
        await refresh()
        return .done()
    }

    /// «Показать»: снять повтор со спрятанного второго входа монитора `originalSlot` (решение «прятать», повтор оригинала есть) и
    /// запомнить «не прятать» — пишет и проверяет слой (`DisplayCoordinator.showDuplicate`).
    public func showDuplicate(_ originalSlot: SlotID) async -> ActionResult {
        if await coordinator.isChangingMode { return .refused(DisplayTexts.modeChangeBusy) }
        if await coordinator.isHidingDuplicate { return .refused(DisplayTexts.duplicateBusy) }
        let snapshot = await probe.snapshot()
        let document = await store.current()
        let slots = DisplayMapping.slotsByDisplay(snapshot: snapshot, document: document, connections: await connectionKinds(snapshot))
        guard let original = snapshot.active.first(where: { slots[$0.runtimeID] == originalSlot }),
              let decision = document.duplicates.first(where: {
                  $0.hide && $0.original == original.key && DuplicateHides.isHidden($0, in: snapshot)
              }) else { return .refused(DisplayTexts.nothingHidden) }
        let report = await coordinator.showDuplicate(decision.duplicate, of: decision.original)
        await refresh()
        return DisplayTexts.hideResult(report)
    }

    /// Пара «второй вход — оригинал», у которой второй вход стоит на холсте местом `slot` (места и подключения — как у холста).
    private func suspect(at slot: SlotID) async -> DuplicateSuspect? {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        let kinds = await connectionKinds(snapshot)
        let slots = DisplayMapping.slotsByDisplay(snapshot: snapshot, document: document, connections: kinds)
        return DuplicateSuspicion.suspects(in: snapshot, connections: kinds, decisions: document.duplicates)
            .first { slots[$0.duplicate.runtimeID] == slot }
    }

    // MARK: DisplayLink

    public func startDisplayLink() async -> ActionResult {
        guard let connections else { return .failed("запуск DisplayLink Manager не подключён") }
        let status = await connections.driverStatus()
        guard status.installed else { return .failed("DisplayLink Manager не установлен") }
        if status.running { return .nothingToDo }
        sink.record(LogEvent("displaylink.start", [:], at: wall()))
        return await connections.startDriver()
            ? .done()
            : .failed("DisplayLink Manager не запустился — откройте его из папки «Программы»")
    }

    /// Установка DisplayLink Manager по нажатию владельца: служба скачивает официальный установщик с сайта производителя, проверяет
    /// подпись и открывает его. Уже установлен — «менять нечего», служба не зовётся. В журнал — только метка итога (`installer` / `page` /
    /// `failed`): ни адресов, ни путей, ни причины словами (подробности службы — её событие `displaylink.download`).
    public func installDisplayLink(progress: @escaping @Sendable (Double) -> Void) async -> ActionResult {
        guard let installer else { return .failed("установка DisplayLink не подключена") }
        if let connections, await connections.driverStatus().installed { return .nothingToDo }
        let label: String
        let result: ActionResult
        switch await installer.install(progress: progress) {
        case .openedInstaller:
            label = "installer"
            result = .done()
        case .openedDownloadPage:
            label = "page"
            result = .refused("не получилось скачать — открыла страницу DisplayLink, скачайте оттуда")
        case .failed(let reason):
            label = "failed"
            result = .failed(reason)
        }
        sink.record(LogEvent("displaylink.install", ["outcome": .string(label)], at: wall()))
        return result
    }

    static func storeProblem(_ error: any Error) -> String {
        guard let error = error as? LayoutStore.StoreError else { return String(describing: error) }
        return DisplayTexts.storeProblem(error)
    }
}
