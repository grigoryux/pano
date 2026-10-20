import AppKit
import Darwin

// ═══════════════════════════════════════════════════════════════════════════════
// Одна копия программы за раз. После переименования в PANO на диске могут стоять две копии с одним идентификатором (прежняя Monitor.app
// и новая PANO.app, пока владелец не вышел из прежней): вдвоём они вели бы одни и те же экраны и окна и мешали бы друг другу (обе пишут
// раскладку, обе двигают окна). Остаётся СТАРШАЯ копия (с меньшим номером процесса), младшая уходит сразу: значок старшей уже в строке
// меню. Правило нужно и тогда, когда две копии стартуют разом (вход в систему): каждая видит другую, и без правила ушли бы обе.
// ═══════════════════════════════════════════════════════════════════════════════

public enum SingleInstance {
    /// Старшие (меньший номер процесса) и живые копии из списка: если такая есть, эта копия лишняя. Чистая: проверяется без системы.
    public static func olderOthers(among pids: [Int32], me: Int32, isAlive: (Int32) -> Bool) -> [Int32] {
        pids.filter { $0 < me && isAlive($0) }
    }

    /// Работает ли более старая копия этой программы (тот же идентификатор пакета, процесс с меньшим номером).
    /// Недавно вышедшая копия (перезапуск: помощник открывает новую сразу за выходом старой) в списке системы может задержаться на доли
    /// секунды, поэтому, пока кто-то ещё числится, ждём до `grace` секунд, не исчезнет ли он на самом деле.
    public static func olderCopyIsRunning(grace: TimeInterval = 2) -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        let deadline = Date().addingTimeInterval(grace)
        while true {
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { !$0.isTerminated }
                .map(\.processIdentifier)
            if olderOthers(among: pids, me: me, isAlive: { kill($0, 0) == 0 }).isEmpty { return false }
            if Date() >= deadline { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
