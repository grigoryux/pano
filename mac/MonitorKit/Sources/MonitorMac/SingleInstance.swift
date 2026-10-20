import AppKit
import Darwin

// ═══════════════════════════════════════════════════════════════════════════════
// Одна копия программы за раз. После переименования в PANO на диске могут стоять две копии с одним идентификатором (прежняя Monitor.app
// и новая PANO.app, пока владелец не вышел из прежней): вдвоём они вели бы одни и те же экраны и окна и мешали бы друг другу (обе пишут
// раскладку, обе двигают окна). Вторая копия уходит сразу: значок первой уже в строке меню.
// ═══════════════════════════════════════════════════════════════════════════════

public enum SingleInstance {
    /// Чужие и живые процессы из списка. Чистая: проверяется без системы.
    public static func others(among pids: [Int32], me: Int32, isAlive: (Int32) -> Bool) -> [Int32] {
        pids.filter { $0 != me && isAlive($0) }
    }

    /// Работает ли другая копия этой программы (тот же идентификатор пакета, другой процесс).
    /// Недавно вышедшая копия (перезапуск: помощник открывает новую сразу за выходом старой) в списке системы может задержаться на доли
    /// секунды, поэтому, пока кто-то ещё числится, ждём до `grace` секунд, не исчезнет ли он на самом деле.
    public static func anotherIsRunning(grace: TimeInterval = 2) -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        let deadline = Date().addingTimeInterval(grace)
        while true {
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { !$0.isTerminated }
                .map(\.processIdentifier)
            if others(among: pids, me: me, isAlive: { kill($0, 0) == 0 }).isEmpty { return false }
            if Date() >= deadline { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
