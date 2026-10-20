import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Выход из программы посреди проверки записи раскладки оставил бы экраны переставленными: возврат делает сама проверка в конце
// (около 25 секунд), а системный выход, «Перезапустить» и выход из системы идут мимо неё. Пока проверка идёт, выход откладывается
// до её итога; потом программа закрывается как обычно. Оболочка (`AppDelegate.applicationShouldTerminate`) отвечает системе
// «подожди» (`.terminateLater`) и снимает ответ, когда `waitUntilSafe` вернулся.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public enum QuitGate {
    /// Идёт ли то, что нельзя бросать на середине.
    public static func mustWait(_ model: AppModel) -> Bool {
        model.activity == .checkingWrite
    }

    /// Ждёт, пока проверка закончится (она сама возвращает экраны: около 25 секунд). `limit` — страховка от зависания: вышел срок —
    /// выходим как есть. Срок короче, чем у помощника перезапуска (он ждёт выхода программы 60 секунд, `Relaunch.defaultTicks`):
    /// иначе при зависшей проверке «Перезапустить» молча не открыл бы программу снова.
    public static func waitUntilSafe(model: AppModel, limit: Duration = .seconds(50), poll: Duration = .milliseconds(200)) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: limit)
        while mustWait(model), clock.now < deadline {
            try? await Task.sleep(for: poll)
        }
    }
}
