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

    /// Ждёт, пока проверка закончится (она сама возвращает экраны). `limit` — страховка от зависания: вышел срок — выходим как есть.
    public static func waitUntilSafe(model: AppModel, limit: Duration = .seconds(90), poll: Duration = .milliseconds(200)) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: limit)
        while mustWait(model), clock.now < deadline {
            try? await Task.sleep(for: poll)
        }
    }
}
