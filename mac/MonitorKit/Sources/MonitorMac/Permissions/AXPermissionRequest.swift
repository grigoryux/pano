import ApplicationServices
import Foundation

/// Системный запрос права «Универсальный доступ»: macOS показывает окно с просьбой и ведёт в настройки.
///
/// ⛔ Вызывается ТОЛЬКО из нажатия владельца (кнопка «Выдать доступ…» в чек-листе прав): запрос выхватывает внимание.
/// Проба права и фоновые опросы его не вызывают никогда.
public enum AXPermissionRequest {
    /// Ключ `kAXTrustedCheckOptionPrompt`: сама константа — глобальная переменная C, которую строгая проверка Swift 6 не пускает.
    private static let promptKey = "AXTrustedCheckOptionPrompt"

    @MainActor
    public static func show() {
        _ = AXIsProcessTrustedWithOptions([promptKey as CFString: true] as CFDictionary)
    }
}
