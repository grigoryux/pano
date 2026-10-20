import AppKit
import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Живая опись окон: Accessibility (заголовок, роль, положение, размер, свёрнуто, весь экран, документ) плюс оконный
// сервер без заголовков для классификации того, чего Accessibility не видит.
//
//   • приложения опрашиваются параллельно, не больше 6 за раз, общий дедлайн 12 с (`BoundedFanOut`): зависшее
//     приложение не задерживает остальные, его поздний ответ отбрасывается;
//   • окно сервера связывается с окном Accessibility по процессу и ТОЧНЫМ границам; непарные окна сервера
//     классифицируются: другой стол / свёрнуто / скрыто / служебное / на экране, но Accessibility не отдаёт.
// ═══════════════════════════════════════════════════════════════════════════════

/// Таблица `AppAX` по процессам. Окна, найденные при опросе, потом двигаются тем же актором, поэтому таблица одна на
/// опись и перемещатель.
final class AXRegistry: Sendable {
    final class Entry: Sendable {
        let ax: AppAX
        /// Обращение к приложению уже идёт (возможно, зависшее): второе не ставим в очередь за ним.
        let inFlight = Mutex(false)

        init(pid: pid_t) {
            ax = AppAX(pid: pid)
        }
    }

    private let entries = Mutex<[pid_t: Entry]>([:])

    func entry(for pid: pid_t) -> Entry {
        entries.withLock { entries in
            if let existing = entries[pid] { return existing }
            let created = Entry(pid: pid)
            entries[pid] = created
            return created
        }
    }

    func existingEntry(for pid: pid_t) -> Entry? {
        entries.withLock { $0[pid] }
    }

    /// Забывает завершившиеся процессы.
    func prune(alive: Set<pid_t>) {
        entries.withLock { entries in
            for pid in entries.keys where !alive.contains(pid) { entries[pid] = nil }
        }
    }

    /// Читает окна приложения, если прошлое обращение к нему уже закончилось.
    func read(_ target: AppTarget) async -> AppReading {
        let entry = entry(for: target.pid)
        let acquired = entry.inFlight.withLock { busy -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard acquired else { return AppReading(status: .unresponsive, windows: []) }
        defer { entry.inFlight.withLock { $0 = false } }
        return await entry.ax.readWindows()
    }
}

public final class AXWindowSource: WindowSource {
    private let registry: AXRegistry
    private let maxConcurrent: Int
    private let deadline: Duration

    init(registry: AXRegistry, maxConcurrent: Int = BoundedFanOut.defaultConcurrency, deadline: Duration = BoundedFanOut.defaultDeadline) {
        self.registry = registry
        self.maxConcurrent = maxConcurrent
        self.deadline = deadline
    }

    public func cgSnapshot() async -> CGWindowSnapshot {
        CGInventory.snapshot()
    }

    public func inventory() async -> [CGWindowEntry] {
        CGInventory.inventory()
    }

    /// Приложения с окнами: обычные (с Dock), у которых есть bundle id; сама программа не опрашивается.
    static func targets() -> [AppTarget] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app -> AppTarget? in
            guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier != ownPID,
                  let bundleID = app.bundleIdentifier else { return nil }
            return AppTarget(pid: app.processIdentifier, bundleID: bundleID, isHidden: app.isHidden)
        }
        .sorted { ($0.bundleID, $0.pid) < ($1.bundleID, $1.pid) }
    }

    public func scan() async -> WindowScan {
        let targets = Self.targets()
        registry.prune(alive: Set(targets.map(\.pid)))
        // Опись оконного сервера — ДО опроса приложений: опрос может идти секунды, и окна, сдвинутые за это время, иначе
        // не сошлись бы с Accessibility по точным границам (ложное «на экране без доступа»).
        let server = CGInventory.allWindows()
        let registry = registry
        let fan = await BoundedFanOut.run(targets, maxConcurrent: maxConcurrent, deadline: deadline, clock: ContinuousClock()) { target in
            await registry.read(target)
        }
        return ScanComposer.compose(
            targets: targets,
            reads: fan.completed.map { (target: $0.key, reading: $0.value) },
            timedOut: fan.timedOut,
            server: server
        )
    }
}
