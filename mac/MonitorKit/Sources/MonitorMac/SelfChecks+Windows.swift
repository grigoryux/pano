import Foundation
import MonitorCore
import MonitorWindows

// Самопроверки слоя окон. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--smoke-windows`: только чтение — сколько окон видит Accessibility против оконного сервера. Этап M2.
    public static func windows() -> Int32 {
        print("--smoke-windows: ещё не реализовано (этап M2)")
        return skipped
    }
}
