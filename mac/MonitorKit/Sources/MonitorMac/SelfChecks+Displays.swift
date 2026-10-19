import Foundation
import MonitorCore
import MonitorDisplays

// Самопроверки слоя экранов. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--smoke-displays`: только чтение — какие экраны видит программа, их ключи и набор. Этап M1.
    public static func displays() -> Int32 {
        print("--smoke-displays: ещё не реализовано (этап M1)")
        return skipped
    }

    /// `--dry-run-plan`: что программа сделала бы с сохранённой раскладкой; любая запись запрещена. Этап M3.
    public static func dryRunPlan() -> Int32 {
        print("--dry-run-plan: ещё не реализовано (этап M3)")
        return skipped
    }
}
