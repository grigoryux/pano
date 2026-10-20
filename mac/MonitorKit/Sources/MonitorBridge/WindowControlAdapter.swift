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
}

extension WindowCoordinator: WindowLayerBackend {}

public final class WindowControlAdapter: WindowControlling, Sendable {
    private struct Book {
        var started = false
        var pump: Task<Void, Never>?
        /// Последний проход, в котором что-то произошло (см. `WindowMapping.isEventful`).
        var lastReal: RestoreSummary?
        /// Итог, после которого владелец уже нажал «Отменить»: пока не будет нового, отменять нечего.
        var undoneAt: Date?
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

    private func publish(_ status: MonitorWindows.WindowStatus) {
        let state = book.withLock { book -> WindowLayerState in
            if let last = status.lastRestore, WindowMapping.isEventful(last), last.at != book.lastReal?.at {
                book.lastReal = last
            }
            let canUndo = book.lastReal.map { real in
                real.moved + real.clamped > 0 && real.at > (book.undoneAt ?? .distantPast)
            } ?? false
            let state = WindowMapping.layerState(status, lastReal: book.lastReal, canUndo: canUndo)
            book.current = state
            return state
        }
        broadcast.emit(state)
    }

    // MARK: Что видно окну

    /// Призраки окон на холсте. Пока слой окон не отдаёт записи профиля по слотам — холст без призраков.
    public func ghosts() async -> [WindowGhost] { [] }

    public func profileInfo() async -> [WindowProfileInfo] {
        guard let windowsFile else { return [] }
        return WindowMapping.profileInfos(WindowsStore(url: windowsFile).load().document)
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
        if report.outcome == .undone {
            book.withLock { book in
                if let real = book.lastReal { book.undoneAt = real.at }
            }
        }
        publish(await backend.status())
        return WindowMapping.undoResult(report)
    }

    public func moveGhost(_ id: String, to placement: GhostPlacement) async -> ActionResult {
        .failed("перенос окна на холсте пока недоступен")
    }

    public func deleteWindows(setID: String) async -> ActionResult {
        .nothingToDo
    }
}
