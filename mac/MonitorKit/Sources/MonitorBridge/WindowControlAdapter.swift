import CoreGraphics
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Слой окон для окна программы. Окно разговаривает с портом `WindowControlling`; здесь он исполняется поверх координатора
// окон. Сам адаптер окна не двигает и решений не принимает: сохранить, вернуть, отменить делает координатор, адаптер
// переводит его значения в простые значения порта и держит поток состояний для окна.
//
// Координатор подключается через узкий протокол `WindowLayerBackend`: тесты ставят подставной, программа — настоящий.
// ⛔ Окна чужих программ двигает только `WindowMover` слоя окон (MonitorMac/Windows/); здесь записи в окна нет.
// ═══════════════════════════════════════════════════════════════════════════════

/// Что адаптеру нужно от слоя окон. Настоящий координатор подходит как есть.
public protocol WindowLayerBackend: Sendable {
    /// Состояния слоя: каждое изменение (только числа). Читает один потребитель.
    var statuses: AsyncStream<MonitorWindows.WindowStatus> { get }
    func status() async -> MonitorWindows.WindowStatus
    func saveNow(pinned: Bool) async -> SaveReport
    func restoreNow(dryRun: Bool) async -> RestoreReport
    func undoLastRestore() async -> UndoReport
    func setMode(_ mode: WindowMode) async
    /// «Призраки» окон для холста: записи активного слоя профиля текущего набора (по памяти, без опроса).
    func ghosts() async -> [GhostRecord]
    /// Рабочие столы: столы каждого экрана, приложения по столам и окна для холста (по памяти, без опроса).
    func desks() async -> DesksReport
    /// Окно программы открыто или закрыто: пока открыто, слой держит свежими приложения по столам и окна для холста.
    func setDesksWatched(_ watched: Bool) async
    /// Перенос призрака владельцем; `false` — записи нет, набор не подтверждён или файл не записался.
    func movePlacement(recordID: UUID, slot: SlotID, frac: CGRect) async -> Bool
    /// Удаляет окна набора экранов по отпечатку; `false` — для набора окон не записано или файл не записался.
    func deleteProfile(fingerprint: String) async -> Bool
    /// «Запомнить как новую»: снимок окон всех рабочих столов новой расстановкой с этим именем; она становится выбранной.
    func saveNewArrangement(named name: String) async -> SaveReport
    /// Выбрать расстановку (окна не двигаются), переименовать, удалить.
    func selectArrangement(_ id: String) async -> ArrangementOutcome
    func renameArrangement(_ id: String, to name: String) async -> ArrangementOutcome
    func deleteArrangement(_ id: String) async -> ArrangementOutcome
    /// «Перенести»: расстановки набора `source` — копиями в подтверждённый набор без своих расстановок; окна не двигаются.
    func adoptArrangements(from source: String, selecting arrangementID: String?) async -> AdoptReport
}

extension WindowCoordinator: WindowLayerBackend {}

public final class WindowControlAdapter: WindowControlling, Sendable {
    private struct Book {
        var started = false
        var pump: Task<Void, Never>?
        /// Последний проход, в котором что-то произошло (см. `WindowMapping.isEventful`).
        var lastReal: RestoreSummary?
        /// Какому набору экранов принадлежит этот проход (отпечаток набора). Пустая строка — набор тогда не был известен: такой итог
        /// скрывается при первом же подтверждённом наборе (лучше скрыть, чем показать итог про неизвестно какой набор).
        var lastRealSet: String?
        var current = WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false)
    }

    private let backend: any WindowLayerBackend
    private let windowsFile: URL?
    private let broadcast: StateBroadcast<WindowLayerState>
    private let book = Mutex(Book())

    /// - Parameter windowsFile: файл окон (`windows.json`): из него список профилей берёт, что записано по наборам экранов; без него
    ///   список показывал бы «окон нет» даже после «Сохранить окна». Файл только читается (пишет координатор окон).
    public init(backend: any WindowLayerBackend, windowsFile: URL? = nil) {
        self.backend = backend
        self.windowsFile = windowsFile
        broadcast = StateBroadcast(WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false))
    }

    // MARK: Запуск

    /// Начинает слушать состояния слоя окон. Повторный вызов ничего не делает.
    public func start() {
        let first = book.withLock { book -> Bool in
            if book.started { return false }
            book.started = true
            return true
        }
        guard first else { return }
        let statuses = backend.statuses
        let pump = Task { [weak self] in
            for await status in statuses {
                guard let self else { return }
                self.publish(status)
            }
        }
        book.withLock { $0.pump = pump }
        Task { [weak self] in
            guard let self else { return }
            self.publish(await self.backend.status())
        }
    }

    public func stop() {
        book.withLock { book in
            book.pump?.cancel()
            book.pump = nil
            book.started = false
        }
    }

    /// Один переключатель «Автовосстановление» ведёт и экраны, и окна: включено — окна возвращаются сами, выключено — слой лишь
    /// пишет в журнал, что сделал бы.
    public func setAutoRestore(_ on: Bool) async {
        await backend.setMode(on ? .active : .shadow)
    }

    // MARK: Поток состояний

    public func stateUpdates() -> AsyncStream<WindowLayerState> {
        broadcast.stream()
    }

    /// Переводит состояние слоя и рассылает его окну — только если оно отличается от прошлого: слой отдаёт состояние каждый такт
    /// (2 с), и одинаковые подряд заставляли бы окно перечитывать холст и файл окон впустую, даже закрытое.
    private func publish(_ status: MonitorWindows.WindowStatus) {
        let changed = book.withLock { book -> WindowLayerState? in
            if let last = status.lastRestore, WindowMapping.isEventful(last), last.at != book.lastReal?.at {
                book.lastReal = last
                book.lastRealSet = status.fingerprint ?? ""
            }
            // Итог принадлежит набору экранов, в котором окна возвращали. Подтвердился другой набор, а нового возврата ещё нет —
            // прежний итог не показываем: «вернула 7 из 9» про набор, которого уже нет, перекрывал бы призыв «сохранить» и вводил бы
            // в заблуждение. Повторное подтверждение ТОГО ЖЕ набора (сон, помеха) итог не прячет. Пока экраны меняются (набор не
            // подтверждён), итог остаётся.
            var shown = book.lastReal
            if let set = status.fingerprint, let boundTo = book.lastRealSet, set != boundTo { shown = nil }
            let state = WindowMapping.layerState(status, lastReal: shown)
            guard state != book.current else { return nil }
            book.current = state
            return state
        }
        if let changed { broadcast.emit(changed) }
    }

    // MARK: Что видно окну

    /// Призраки окон на холсте: записи активного слоя профиля текущего набора экранов и их состояние по последнему плану.
    public func ghosts() async -> [WindowGhost] {
        await backend.ghosts().map(WindowMapping.ghost)
    }

    /// Рабочие столы экранов, приложения по столам и окна для холста — что слой окон знает сейчас, без нового опроса. Идентификатор
    /// пакета нужен окну только для значка, ключ стола — только для выбора стола.
    public func desks() async -> DesksSnapshot {
        WindowMapping.desks(await backend.desks())
    }

    /// Окно программы открыто или закрыто: слой окон держит приложения по столам и окна для холста свежими только при открытом.
    public func setDesksWatched(_ watched: Bool) async {
        await backend.setDesksWatched(watched)
    }

    /// Окна по наборам из файла; набор, по которому слой работает сейчас (отпечаток подтверждённого набора), отмечен `isCurrent`:
    /// «подходящих» наборов (все экраны подключены) может быть несколько, а расстановки окна — только у этого.
    public func profileInfo() async -> [WindowProfileInfo] {
        guard let windowsFile else { return [] }
        let current = await backend.status().fingerprint
        return WindowMapping.profileInfos(WindowsStore(url: windowsFile).load().document).map { info in
            var info = info
            info.isCurrent = current != nil && info.setID == current
            return info
        }
    }

    // MARK: Действия владельца

    public func saveWindows(pinned: Bool) async -> ActionResult {
        let report = await backend.saveNow(pinned: pinned)
        publish(await backend.status())
        return WindowMapping.saveResult(report)
    }

    public func restoreNow(dryRun: Bool) async -> WindowRestoreReport {
        let report = await backend.restoreNow(dryRun: dryRun)
        publish(await backend.status())
        return WindowMapping.restoreReport(report, dryRun: dryRun)
    }

    public func undo() async -> ActionResult {
        let report = await backend.undoLastRestore()
        publish(await backend.status())
        return WindowMapping.undoResult(report)
    }

    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult {
        guard let recordID = UUID(uuidString: id) else { return .failed("такого окна среди записанных нет") }
        let moved = await backend.movePlacement(recordID: recordID, slot: placement.slot, frac: placement.fraction)
        publish(await backend.status())
        return moved ? .done() : .failed("не удалось сохранить новое место окна: мониторы ещё не подтверждены или файл окон не записывается")
    }

    public func deleteWindows(setID: String) async -> ActionResult {
        let removed = await backend.deleteProfile(fingerprint: setID)
        publish(await backend.status())
        return removed ? .done() : .nothingToDo
    }

    // MARK: Расстановки

    public func saveNewArrangement(named name: String) async -> ActionResult {
        let report = await backend.saveNewArrangement(named: name)
        publish(await backend.status())
        return WindowMapping.newArrangementResult(report)
    }

    public func selectArrangement(_ id: String) async -> ActionResult {
        let outcome = await backend.selectArrangement(id)
        publish(await backend.status())
        return WindowMapping.arrangementResult(outcome)
    }

    public func renameArrangement(_ id: String, to name: String) async -> ActionResult {
        let outcome = await backend.renameArrangement(id, to: name)
        publish(await backend.status())
        return WindowMapping.arrangementResult(outcome)
    }

    public func deleteArrangement(_ id: String) async -> ActionResult {
        let outcome = await backend.deleteArrangement(id)
        publish(await backend.status())
        return WindowMapping.arrangementResult(outcome)
    }

    public func adoptArrangements(from setID: String, selecting arrangementID: String?) async -> ActionResult {
        let report = await backend.adoptArrangements(from: setID, selecting: arrangementID)
        publish(await backend.status())
        return WindowMapping.adoptionResult(report)
    }
}
