import Foundation
import MonitorCore
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Подставные службы: ими управляют тесты и листы состояний. Всё в памяти, ни экрана, ни окон, ни системы.
// Каждая запоминает вызовы (`calls`) — по ним тесты проверяют, что нажатие дошло до нужной службы и ровно один раз.
// ═══════════════════════════════════════════════════════════════════════════════

/// Ворота: пока закрыты, служба «думает». Тесты видят состояние «идёт действие» и проверяют, что второе
/// нажатие в это время ничего не запускает.
public actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func open() {
        isOpen = true
        let all = waiters
        waiters.removeAll()
        for waiter in all { waiter.resume() }
    }
}

// MARK: - Экраны

public final class FakeDisplayControl: DisplayControlling, @unchecked Sendable {
    public enum Call: Sendable, Equatable {
        case saveCurrentLayout
        case previewDiff
        case applyNow
        case setAutoApply(Bool)
        case setTuning(RestoreTuning)
        case deleteProfile(String)
        case checkWrite(WriteCheck)
        case setMode(String, SlotID)
        case startDisplayLink
        case installDisplayLink
        case hideDuplicate(SlotID)
        case notDuplicate(SlotID)
        case showDuplicate(SlotID)
    }

    private struct Config {
        var monitors: MonitorsCanvasModel
        var profiles: [DisplayProfileSummary]
        var diff: LayoutDiff?
        var modeOptions: [SlotID: [DisplayModeOption]] = MonitorFixtures.modeOptions()
        var setModeResult: ActionResult = .done()
        var startDisplayLinkResult: ActionResult = .done()
        var installDisplayLinkResult: ActionResult = .done()
        var installGate: Gate?
        var hideDuplicateResult: ActionResult = .done(count: 1)
        var notDuplicateResult: ActionResult = .done()
        var showDuplicateResult: ActionResult = .done(count: 1)
        var duplicateGate: Gate?
        /// Спрятанные вторые входы: место оригинала → плитка второго входа (её вернёт «Показать»).
        var hiddenTiles: [SlotID: CanvasMonitor] = [:]
        var saveResult: ActionResult = .done(count: 4)
        var applyResult: ActionResult = .done()
        var deleteResult: ActionResult = .done()
        var checkResult: ActionResult = .done(message: "macOS слушается: мониторы вернулись на места")
        var checkGate: Gate?
        var applyGate: Gate?
        var saveGate: Gate?
        var calls: [Call] = []
    }

    private let broadcast: StateBroadcast<DisplayLayerState>
    private let config: Mutex<Config>

    public init(
        state: DisplayLayerState = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
        monitors: MonitorsCanvasModel = MonitorFixtures.completeSet,
        profiles: [DisplayProfileSummary] = MonitorFixtures.profiles()
    ) {
        broadcast = StateBroadcast(state)
        config = Mutex(Config(monitors: monitors, profiles: profiles, diff: MonitorFixtures.swappedDiff))
    }

    // Управление из тестов.
    public var state: DisplayLayerState { broadcast.current }
    public func emit(_ state: DisplayLayerState) { broadcast.emit(state) }

    public var monitors: MonitorsCanvasModel {
        get { config.withLock { $0.monitors } }
        set { config.withLock { $0.monitors = newValue } }
    }

    public var profileList: [DisplayProfileSummary] {
        get { config.withLock { $0.profiles } }
        set { config.withLock { $0.profiles = newValue } }
    }

    public var diff: LayoutDiff? {
        get { config.withLock { $0.diff } }
        set { config.withLock { $0.diff = newValue } }
    }

    public var saveResult: ActionResult {
        get { config.withLock { $0.saveResult } }
        set { config.withLock { $0.saveResult = newValue } }
    }

    public var applyResult: ActionResult {
        get { config.withLock { $0.applyResult } }
        set { config.withLock { $0.applyResult = newValue } }
    }

    public var deleteResult: ActionResult {
        get { config.withLock { $0.deleteResult } }
        set { config.withLock { $0.deleteResult = newValue } }
    }

    public var checkResult: ActionResult {
        get { config.withLock { $0.checkResult } }
        set { config.withLock { $0.checkResult = newValue } }
    }

    /// «Проверка записи» ждёт, пока ворота не откроют.
    public var checkGate: Gate? {
        get { config.withLock { $0.checkGate } }
        set { config.withLock { $0.checkGate = newValue } }
    }

    /// «Применить сейчас» ждёт, пока ворота не откроют.
    public var applyGate: Gate? {
        get { config.withLock { $0.applyGate } }
        set { config.withLock { $0.applyGate = newValue } }
    }

    /// «Запомнить мониторы» ждёт, пока ворота не откроют: тест видит, что «Запомнить» идёт.
    public var saveGate: Gate? {
        get { config.withLock { $0.saveGate } }
        set { config.withLock { $0.saveGate = newValue } }
    }

    public var calls: [Call] { config.withLock { $0.calls } }

    private func record(_ call: Call) { config.withLock { $0.calls.append(call) } }

    // DisplayControlling
    public func stateUpdates() -> AsyncStream<DisplayLayerState> { broadcast.stream() }
    public func currentMonitors() async -> MonitorsCanvasModel { monitors }
    public func profiles() async -> [DisplayProfileSummary] { profileList }

    public func saveCurrentLayout() async -> ActionResult {
        record(.saveCurrentLayout)
        if let gate = saveGate { await gate.wait() }
        return saveResult
    }

    public func previewDiff() async -> LayoutDiff? {
        record(.previewDiff)
        return diff
    }

    public func applyNow() async -> ActionResult {
        record(.applyNow)
        if let gate = applyGate { await gate.wait() }
        return applyResult
    }

    public func setAutoApply(_ on: Bool) async { record(.setAutoApply(on)) }
    public func setTuning(_ tuning: RestoreTuning) async { record(.setTuning(tuning)) }

    public func checkWrite(_ check: WriteCheck) async -> ActionResult {
        record(.checkWrite(check))
        if let gate = checkGate { await gate.wait() }
        return checkResult
    }

    public func deleteProfile(_ id: String) async -> ActionResult {
        record(.deleteProfile(id))
        let result = deleteResult
        if result.isSuccess { config.withLock { $0.profiles.removeAll { $0.id == id } } }
        return result
    }

    /// Разрешения экранов (по местам) и итог «поставить разрешение» — управление из тестов.
    public var modeOptionsBySlot: [SlotID: [DisplayModeOption]] {
        get { config.withLock { $0.modeOptions } }
        set { config.withLock { $0.modeOptions = newValue } }
    }

    public var setModeResult: ActionResult {
        get { config.withLock { $0.setModeResult } }
        set { config.withLock { $0.setModeResult = newValue } }
    }

    public func modeOptions(for slot: SlotID) async -> [DisplayModeOption] {
        config.withLock { $0.modeOptions[slot] ?? [] }
    }

    public var startDisplayLinkResult: ActionResult {
        get { config.withLock { $0.startDisplayLinkResult } }
        set { config.withLock { $0.startDisplayLinkResult = newValue } }
    }

    /// Запуск DisplayLink Manager «как настоящий»: удался — драйвер на холсте отмечен запущенным.
    public func startDisplayLink() async -> ActionResult {
        record(.startDisplayLink)
        let result = startDisplayLinkResult
        if result.isSuccess { config.withLock { $0.monitors.displayLink?.running = true } }
        return result
    }

    public var installDisplayLinkResult: ActionResult {
        get { config.withLock { $0.installDisplayLinkResult } }
        set { config.withLock { $0.installDisplayLinkResult = newValue } }
    }

    /// «Установить DisplayLink» скачивает (доля 0,5), пока ворота не откроют, — тест видит, как идёт скачивание.
    public var installDisplayLinkGate: Gate? {
        get { config.withLock { $0.installGate } }
        set { config.withLock { $0.installGate = newValue } }
    }

    /// DisplayLink Manager установлен: так тест отмечает, что человек прошёл установщик до конца. Сама «установка» этого не делает — в
    /// жизни установщик заканчивается позже, чем служба отвечает. Состояния драйвера на холсте не было — появится (не запущен, адаптера нет).
    public var displayLinkInstalled: Bool {
        get { config.withLock { $0.monitors.displayLink?.installed ?? false } }
        set {
            config.withLock { config in
                if config.monitors.displayLink != nil {
                    config.monitors.displayLink?.installed = newValue
                } else if newValue {
                    config.monitors.displayLink = DisplayLinkState(installed: true, running: false, adapterConnected: false)
                }
            }
        }
    }

    /// Установка DisplayLink Manager «как настоящая служба»: доля скачанного 0,5 и 1, итог — заданный. Удача — это «установщик открыт»,
    /// а не «установлен»: драйвер на холсте не меняется (`displayLinkInstalled` отмечает тест).
    public func installDisplayLink(progress: @escaping @Sendable (Double) -> Void) async -> ActionResult {
        record(.installDisplayLink)
        progress(0.5)
        if let gate = installDisplayLinkGate { await gate.wait() }
        progress(1)
        return installDisplayLinkResult
    }

    // MARK: Второй вход

    /// Итоги «Спрятать», «Это другой монитор», «Показать» — управление из тестов.
    public var hideDuplicateResult: ActionResult {
        get { config.withLock { $0.hideDuplicateResult } }
        set { config.withLock { $0.hideDuplicateResult = newValue } }
    }

    public var notDuplicateResult: ActionResult {
        get { config.withLock { $0.notDuplicateResult } }
        set { config.withLock { $0.notDuplicateResult = newValue } }
    }

    public var showDuplicateResult: ActionResult {
        get { config.withLock { $0.showDuplicateResult } }
        set { config.withLock { $0.showDuplicateResult = newValue } }
    }

    /// «Спрятать» и «Показать» ждут, пока ворота не откроют: тест видит, что действие идёт.
    public var duplicateGate: Gate? {
        get { config.withLock { $0.duplicateGate } }
        set { config.withLock { $0.duplicateGate = newValue } }
    }

    /// «Спрятать» «как настоящий слой»: удача — плитки второго входа на холсте больше нет, у оригинала — `hiddenDuplicate`. Плитка не
    /// второй вход — отказ, как у слоя.
    public func hideDuplicate(_ slot: SlotID) async -> ActionResult {
        record(.hideDuplicate(slot))
        guard config.withLock({ $0.monitors.monitors.contains { $0.slot == slot && $0.duplicateOf != nil } }) else {
            return .refused("это не второй вход монитора")
        }
        if let gate = duplicateGate { await gate.wait() }
        let result = hideDuplicateResult
        guard result.isSuccess else { return result }
        config.withLock { config in
            guard let index = config.monitors.monitors.firstIndex(where: { $0.slot == slot }),
                  let original = config.monitors.monitors[index].duplicateOf else { return }
            config.hiddenTiles[original] = config.monitors.monitors.remove(at: index)
            if let master = config.monitors.monitors.firstIndex(where: { $0.slot == original }) {
                config.monitors.monitors[master].hiddenDuplicate = true
            }
        }
        return result
    }

    /// «Это другой монитор» «как настоящий слой»: удача — у плитки больше нет пометки второго входа.
    public func notDuplicate(_ slot: SlotID) async -> ActionResult {
        record(.notDuplicate(slot))
        guard config.withLock({ $0.monitors.monitors.contains { $0.slot == slot && $0.duplicateOf != nil } }) else {
            return .refused("это не второй вход монитора")
        }
        let result = notDuplicateResult
        guard result.isSuccess else { return result }
        config.withLock { config in
            guard let index = config.monitors.monitors.firstIndex(where: { $0.slot == slot }) else { return }
            config.monitors.monitors[index].duplicateOf = nil
            config.monitors.monitors[index].duplicateHideRemembered = false
        }
        return result
    }

    /// «Показать» «как настоящий слой»: удача — второй вход снова на холсте обычным монитором, у оригинала пометки нет.
    public func showDuplicate(_ originalSlot: SlotID) async -> ActionResult {
        record(.showDuplicate(originalSlot))
        guard config.withLock({ $0.monitors.monitors.contains { $0.slot == originalSlot && $0.hiddenDuplicate } }) else {
            return .refused("у этого монитора нет спрятанного второго входа")
        }
        if let gate = duplicateGate { await gate.wait() }
        let result = showDuplicateResult
        guard result.isSuccess else { return result }
        config.withLock { config in
            if let master = config.monitors.monitors.firstIndex(where: { $0.slot == originalSlot }) {
                config.monitors.monitors[master].hiddenDuplicate = false
            }
            guard var tile = config.hiddenTiles.removeValue(forKey: originalSlot) else { return }
            tile.duplicateOf = nil
            tile.duplicateHideRemembered = false
            config.monitors.monitors.append(tile)
        }
        return result
    }

    /// Ставит разрешение «как настоящий слой»: выбранное становится нынешним, а размер экрана на холсте — его размером.
    public func setMode(_ optionID: String, for slot: SlotID) async -> ActionResult {
        record(.setMode(optionID, slot))
        let result = setModeResult
        guard result.isSuccess else { return result }
        config.withLock { config in
            guard var options = config.modeOptions[slot], let chosen = options.first(where: { $0.id == optionID }) else { return }
            for index in options.indices { options[index].isCurrent = options[index].id == optionID }
            config.modeOptions[slot] = options
            if let index = config.monitors.monitors.firstIndex(where: { $0.slot == slot }) {
                config.monitors.monitors[index].bounds.size = CGSize(width: chosen.width, height: chosen.height)
            }
        }
        return result
    }
}

// MARK: - Окна

public final class FakeWindowControl: WindowControlling, @unchecked Sendable {
    public enum Call: Sendable, Equatable {
        case saveWindows(pinned: Bool)
        case restoreNow(dryRun: Bool)
        case undo
        case moveGhost(String, GhostPlacement)
        case deleteWindows(String)
        case saveNewArrangement(String)
        case selectArrangement(String)
        case renameArrangement(String, String)
        case deleteArrangement(String)
        case adoptArrangements(String, String?)
    }

    private struct Config {
        var ghosts: [WindowGhost]
        var desks: DesksSnapshot = MonitorFixtures.desks()
        var info: [WindowProfileInfo]
        var arrangementResult: ActionResult = .done(count: 9)
        var nextArrangement = 1
        /// Итог «Перенести», заданный тестом; `nil` — как у настоящего слоя.
        var adoptResult: ActionResult?
        var adoptGate: Gate?
        var nextAdopted = 1
        var saveResult: ActionResult = .done(count: 9)
        var undoResult: ActionResult = .done(count: 9)
        var moveResult: ActionResult = .done()
        var deleteResult: ActionResult = .done()
        var dryRunReport = WindowRestoreReport(dryRun: true, planned: 9, moved: 0)
        var restoreReport = WindowRestoreReport(dryRun: false, planned: 9, moved: 9)
        var dryRunGate: Gate?
        var restoreGate: Gate?
        var windowsToPin: [ArrangementWindow]?
        var desksGate: Gate?
        var calls: [Call] = []
        var watchChanges: [Bool] = []
    }

    private let broadcast: StateBroadcast<WindowLayerState>
    private let config: Mutex<Config>

    public init(
        state: WindowLayerState = WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false,
            confirmedSetID: MonitorFixtures.oldSetID),
        ghosts: [WindowGhost] = MonitorFixtures.windowGhosts(),
        info: [WindowProfileInfo] = MonitorFixtures.windowProfiles()
    ) {
        broadcast = StateBroadcast(state)
        config = Mutex(Config(ghosts: ghosts, info: info))
    }

    public var state: WindowLayerState { broadcast.current }
    public func emit(_ state: WindowLayerState) { broadcast.emit(state) }

    public var ghostList: [WindowGhost] {
        get { config.withLock { $0.ghosts } }
        set { config.withLock { $0.ghosts = newValue } }
    }

    public var desksSnapshot: DesksSnapshot {
        get { config.withLock { $0.desks } }
        set { config.withLock { $0.desks = newValue } }
    }

    public var infoList: [WindowProfileInfo] {
        get { config.withLock { $0.info } }
        set { config.withLock { $0.info = newValue } }
    }

    public var saveResult: ActionResult {
        get { config.withLock { $0.saveResult } }
        set { config.withLock { $0.saveResult = newValue } }
    }

    public var undoResult: ActionResult {
        get { config.withLock { $0.undoResult } }
        set { config.withLock { $0.undoResult = newValue } }
    }

    public var moveResult: ActionResult {
        get { config.withLock { $0.moveResult } }
        set { config.withLock { $0.moveResult = newValue } }
    }

    public var deleteResult: ActionResult {
        get { config.withLock { $0.deleteResult } }
        set { config.withLock { $0.deleteResult = newValue } }
    }

    public var dryRunReport: WindowRestoreReport {
        get { config.withLock { $0.dryRunReport } }
        set { config.withLock { $0.dryRunReport = newValue } }
    }

    public var restoreReport: WindowRestoreReport {
        get { config.withLock { $0.restoreReport } }
        set { config.withLock { $0.restoreReport = newValue } }
    }

    /// Сухой прогон («куда встанут окна») ждёт, пока ворота не откроют: тест видит прогон, который ещё идёт у слоя.
    public var dryRunGate: Gate? {
        get { config.withLock { $0.dryRunGate } }
        set { config.withLock { $0.dryRunGate = newValue } }
    }

    /// Один следующий вопрос о столах застрянет, пока ворота не откроют, и ответит тем, что было, когда спросили: тест видит, что опоздавший
    /// ответ не перетирает свежий.
    public var desksGate: Gate? {
        get { config.withLock { $0.desksGate } }
        set { config.withLock { $0.desksGate = newValue } }
    }

    /// Какие окна «Запомнить» запишет в выбранную расстановку (`nil` — остаются прежние): тест видит, что карточка узнала новые.
    public var windowsToPin: [ArrangementWindow]? {
        get { config.withLock { $0.windowsToPin } }
        set { config.withLock { $0.windowsToPin = newValue } }
    }

    /// Настоящий возврат окон ждёт, пока ворота не откроют: тест видит страницу, пока окна едут.
    public var restoreGate: Gate? {
        get { config.withLock { $0.restoreGate } }
        set { config.withLock { $0.restoreGate = newValue } }
    }

    public var calls: [Call] { config.withLock { $0.calls } }

    private func record(_ call: Call) { config.withLock { $0.calls.append(call) } }

    // WindowControlling
    public func stateUpdates() -> AsyncStream<WindowLayerState> { broadcast.stream() }
    public func ghosts() async -> [WindowGhost] { ghostList }
    public func desks() async -> DesksSnapshot {
        let (answer, gate) = config.withLock { config in
            defer { config.desksGate = nil }
            return (config.desks, config.desksGate)
        }
        await gate?.wait()
        return answer
    }
    /// Окно программы сказало «открыто/закрыто» (отдельно от `calls`: это не действие владельца).
    public var desksWatchChanges: [Bool] { config.withLock { $0.watchChanges } }
    public func setDesksWatched(_ watched: Bool) async { config.withLock { $0.watchChanges.append(watched) } }
    public func profileInfo() async -> [WindowProfileInfo] { infoList }

    /// Набор, по которому слой работает сейчас: отмеченный текущим, иначе подтверждённый (`state.confirmedSetID`) — его строки ещё нет
    /// (новые мониторы), она появляется, как у слоя после первой записи. Ни того ни другого — `nil` (набор не подтверждён).
    private static func workingSet(_ config: inout Config, confirmed: String?) -> Int? {
        if let current = config.info.firstIndex(where: \.isCurrent) { return current }
        guard let confirmed else { return nil }
        if let known = config.info.firstIndex(where: { $0.setID == confirmed }) { return known }
        config.info.append(WindowProfileInfo(setID: confirmed, isCurrent: true))
        return config.info.count - 1
    }

    /// «Запомнить» как у слоя окон: в выбранную расстановку набора, по которому слой работает (`workingSet`); расстановок у него нет —
    /// создаётся первая с именем по порядку («Первый») и становится выбранной.
    public func saveWindows(pinned: Bool) async -> ActionResult {
        record(.saveWindows(pinned: pinned))
        let result = saveResult
        guard pinned, result.isSuccess else { return result }
        let confirmed = state.confirmedSetID
        config.withLock { config in
            guard let index = Self.workingSet(&config, confirmed: confirmed) else { return }
            guard config.info[index].arrangements.isEmpty else {
                if let stood = config.windowsToPin, let chosen = config.info[index].arrangements.firstIndex(where: \.isActive) {
                    config.info[index].arrangements[chosen].windows = stood
                }
                return
            }
            let id = "pinned-\(config.nextArrangement)"
            config.nextArrangement += 1
            let first = ArrangementInfo(
                id: id, name: ArrangementNames.next(taken: []), windows: MonitorFixtures.workWindows(prefix: id), desktops: 4,
                isActive: true)
            config.info[index].arrangements = [first]
            config.info[index].pinnedCount = first.windowCount
            config.info[index].slots = Array(Set(first.windows.map(\.slot))).sorted()
        }
        return result
    }

    public func restoreNow(dryRun: Bool) async -> WindowRestoreReport {
        record(.restoreNow(dryRun: dryRun))
        if let gate = dryRun ? dryRunGate : restoreGate { await gate.wait() }
        return dryRun ? dryRunReport : restoreReport
    }

    public func undo() async -> ActionResult {
        record(.undo)
        return undoResult
    }

    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult {
        record(.moveGhost(id, placement))
        let result = moveResult
        if result.isSuccess {
            config.withLock { config in
                guard let index = config.ghosts.firstIndex(where: { $0.id == id }) else { return }
                config.ghosts[index].move(to: placement)
            }
        }
        return result
    }

    public func deleteWindows(setID: String) async -> ActionResult {
        record(.deleteWindows(setID))
        let result = deleteResult
        if result.isSuccess { config.withLock { $0.info.removeAll { $0.setID == setID } } }
        return result
    }

    /// Итог действий с расстановками — управление из тестов (успех меняет список, как настоящий слой).
    public var arrangementResult: ActionResult {
        get { config.withLock { $0.arrangementResult } }
        set { config.withLock { $0.arrangementResult = newValue } }
    }

    /// Новая расстановка — у набора, по которому слой работает сейчас (`workingSet`; у заготовок — полный), выбранной становится она.
    /// Пустое имя — по порядку («Третий»), первое свободное, имя длиннее 40 знаков — отказ, подтверждённого набора нет — отказ (как у слоя).
    /// Окна новой — настоящие окна заготовок (как у «Работы»).
    public func saveNewArrangement(named name: String) async -> ActionResult {
        record(.saveNewArrangement(name))
        let result = arrangementResult
        guard result.isSuccess else { return result }
        guard name.trimmingCharacters(in: .whitespacesAndNewlines).count <= 40 else { return .refused("имя длиннее 40 знаков") }
        let confirmed = state.confirmedSetID
        let saved = config.withLock { config -> Bool in
            guard let set = Self.workingSet(&config, confirmed: confirmed) else { return false }
            let id = "new-\(config.nextArrangement)"
            config.nextArrangement += 1
            var title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { title = ArrangementNames.next(taken: config.info[set].arrangements.map(\.name)) }
            for index in config.info[set].arrangements.indices { config.info[set].arrangements[index].isActive = false }
            config.info[set].arrangements.append(ArrangementInfo(
                id: id, name: title, windows: MonitorFixtures.workWindows(prefix: id), desktops: 4, savedAt: nil, isActive: true))
            return true
        }
        return saved ? result : .refused("мониторы ещё не подтверждены — подождите несколько секунд")
    }

    /// Есть ли такая расстановка у какого-нибудь набора (нет — «профиль не найден», как у слоя окон).
    private func knowsArrangement(_ id: String) -> Bool {
        config.withLock { config in config.info.contains { $0.arrangements.contains { $0.id == id } } }
    }

    /// Выбор: уже выбранная — «менять нечего» (как у слоя окон).
    public func selectArrangement(_ id: String) async -> ActionResult {
        record(.selectArrangement(id))
        let result = arrangementResult
        guard result.isSuccess else { return result }
        guard knowsArrangement(id) else { return .failed("профиль не найден") }
        let alreadyActive = config.withLock { config in
            config.info.contains { $0.arrangements.contains { $0.id == id && $0.isActive } }
        }
        if alreadyActive { return .nothingToDo }
        config.withLock { config in
            for set in config.info.indices where config.info[set].arrangements.contains(where: { $0.id == id }) {
                for index in config.info[set].arrangements.indices {
                    config.info[set].arrangements[index].isActive = config.info[set].arrangements[index].id == id
                }
            }
        }
        return result
    }

    /// Переименование, как у слоя окон: пробелы по краям обрезаются; пустое или длиннее 40 знаков — отказ; то же имя — «менять нечего».
    public func renameArrangement(_ id: String, to name: String) async -> ActionResult {
        record(.renameArrangement(id, name))
        let result = arrangementResult
        guard result.isSuccess else { return result }
        guard knowsArrangement(id) else { return .failed("профиль не найден") }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .refused("имя пустое") }
        guard title.count <= 40 else { return .refused("имя длиннее 40 знаков") }
        let same = config.withLock { config in
            config.info.contains { $0.arrangements.contains { $0.id == id && $0.name == title } }
        }
        if same { return .nothingToDo }
        config.withLock { config in
            for set in config.info.indices {
                for index in config.info[set].arrangements.indices where config.info[set].arrangements[index].id == id {
                    config.info[set].arrangements[index].name = title
                }
            }
        }
        return result
    }

    /// Итог «Перенести», заданный тестом (`nil` — как у настоящего слоя).
    public var adoptResult: ActionResult? {
        get { config.withLock { $0.adoptResult } }
        set { config.withLock { $0.adoptResult = newValue } }
    }

    /// «Перенести» ждёт, пока ворота не откроют: тест видит, что перенос идёт.
    public var adoptGate: Gate? {
        get { config.withLock { $0.adoptGate } }
        set { config.withLock { $0.adoptGate = newValue } }
    }

    /// «Перенести» как у слоя окон: в подтверждённый набор (`state.confirmedSetID`), у которого своих расстановок нет; копии получают
    /// номера `adopted-N`, выбранной становится копия `arrangementID` (без него — копия выбранной у прежнего набора), места окон —
    /// прежние; текущим становится набор, в который перенесли, и у слоя появляются окна. Набор не подтверждён, тот же набор, прежних
    /// расстановок нет, у нового уже свои — отказ теми же словами, что у моста.
    public func adoptArrangements(from setID: String, selecting arrangementID: String?) async -> ActionResult {
        record(.adoptArrangements(setID, arrangementID))
        if let gate = adoptGate { await gate.wait() }
        if let forced = adoptResult { return forced }
        guard let target = state.confirmedSetID else { return .refused("мониторы ещё меняются — повторите через несколько секунд") }
        guard target != setID else { return .nothingToDo }
        let outcome = config.withLock { config -> ActionResult in
            guard let source = config.info.first(where: { $0.setID == setID }), !source.arrangements.isEmpty,
                  arrangementID.map({ id in source.arrangements.contains { $0.id == id } }) ?? true
            else { return .failed("профили прежних мониторов не найдены") }
            if config.info.first(where: { $0.setID == target })?.arrangements.isEmpty == false {
                return .refused("у этих мониторов уже есть свои профили")
            }
            let chosen = arrangementID ?? source.activeArrangement?.id ?? source.arrangements[0].id
            var copies: [ArrangementInfo] = []
            for item in source.arrangements {
                var copy = item
                copy.id = "adopted-\(config.nextAdopted)"
                config.nextAdopted += 1
                copy.isActive = item.id == chosen
                copies.append(copy)
            }
            let active = copies.first(where: \.isActive)
            if let index = config.info.firstIndex(where: { $0.setID == target }) {
                config.info[index].arrangements = copies
                config.info[index].slots = source.slots
                config.info[index].pinnedCount = active?.windowCount
                config.info[index].pinnedAt = active?.savedAt
                config.info[index].pinnedDesktops = active?.desktops
            } else {
                config.info.append(WindowProfileInfo(
                    setID: target, pinnedCount: active?.windowCount, pinnedAt: active?.savedAt, pinnedDesktops: active?.desktops,
                    arrangements: copies, slots: source.slots))
            }
            for index in config.info.indices { config.info[index].isCurrent = config.info[index].setID == target }
            return .done(count: copies.count)
        }
        if outcome.kind == .done {
            var updated = state
            updated.hasProfile = true
            emit(updated)
        }
        return outcome
    }

    /// Удаление, как у слоя окон: удалили выбранную — выбранной становится предыдущая, у первой — следующая.
    public func deleteArrangement(_ id: String) async -> ActionResult {
        record(.deleteArrangement(id))
        let result = arrangementResult
        guard result.isSuccess else { return result }
        guard knowsArrangement(id) else { return .failed("профиль не найден") }
        config.withLock { config in
            for set in config.info.indices {
                guard let index = config.info[set].arrangements.firstIndex(where: { $0.id == id }) else { continue }
                let wasActive = config.info[set].arrangements[index].isActive
                config.info[set].arrangements.remove(at: index)
                let remaining = config.info[set].arrangements
                if wasActive, !remaining.isEmpty {
                    config.info[set].arrangements[max(index - 1, 0)].isActive = true
                }
            }
        }
        return result
    }
}

// MARK: - Право

public final class FakePermissionChecker: PermissionChecking, @unchecked Sendable {
    private struct Storage {
        var state: PermissionState
        var probeStarts = 0
        var probes = 0
        var requests = 0
        var settingsOpened = 0
        var probeGate: Gate?
    }

    private let storage: Mutex<Storage>

    public init(_ state: PermissionState = .granted) {
        storage = Mutex(Storage(state: state))
    }

    /// Что вернёт следующая проба. Тест «выдаёт право» этой строкой, как владелец в системных настройках.
    public var state: PermissionState {
        get { storage.withLock { $0.state } }
        set { storage.withLock { $0.state = newValue } }
    }

    /// Проба ждёт, пока ворота не откроют (видно «идёт проба»).
    public var probeGate: Gate? {
        get { storage.withLock { $0.probeGate } }
        set { storage.withLock { $0.probeGate = newValue } }
    }

    /// Сколько проб начато (в том числе ещё не закончившихся: ждущих ворота).
    public var probeStartCount: Int { storage.withLock { $0.probeStarts } }
    /// Сколько раз проверяли (проба тихая).
    public var probeCount: Int { storage.withLock { $0.probes } }
    /// Сколько раз показывали системный запрос — только по нажатию владельца.
    public var requestCount: Int { storage.withLock { $0.requests } }
    public var settingsOpenCount: Int { storage.withLock { $0.settingsOpened } }

    public func probe() async -> PermissionState {
        let gate = storage.withLock { storage -> Gate? in
            storage.probeStarts += 1
            return storage.probeGate
        }
        if let gate { await gate.wait() }
        return storage.withLock {
            $0.probes += 1
            return $0.state
        }
    }

    @MainActor public func requestFromOwnerAction() {
        storage.withLock { $0.requests += 1 }
    }

    @MainActor public func openAccessibilitySettings() {
        storage.withLock { $0.settingsOpened += 1 }
    }
}

// MARK: - Вход при загрузке

@MainActor
public final class FakeLoginItem: LoginItemControlling {
    public private(set) var state: LoginItemState
    public private(set) var setCalls: [Bool] = []
    public private(set) var refreshCount = 0
    /// Сколько раз открывали «Объекты входа» (только по нажатию владельца).
    public private(set) var settingsOpenCount = 0
    /// Если задано, `set` не получается и показывает этот текст.
    public var failure: String?
    /// Как у настоящей системы, когда запуск при входе ещё не разрешён: `set(true)` оставляет «ждёт разрешения».
    public var requiresApproval = false

    public init(enabled: Bool = false) {
        state = LoginItemState(enabled: enabled)
    }

    public func set(_ on: Bool) {
        setCalls.append(on)
        if let failure {
            state = LoginItemState(enabled: state.enabled, problem: failure)
        } else if on, requiresApproval {
            state = LoginItemState(enabled: false, needsApproval: true)
        } else {
            state = LoginItemState(enabled: on)
        }
    }

    public func refresh() {
        refreshCount += 1
    }

    public func openSettings() {
        settingsOpenCount += 1
    }

    /// Владелец разрешил запуск при входе в «Системных настройках»: при следующем `refresh` программа это увидит.
    public func approve() {
        requiresApproval = false
        if state.needsApproval { state = LoginItemState(enabled: true) }
    }
}

