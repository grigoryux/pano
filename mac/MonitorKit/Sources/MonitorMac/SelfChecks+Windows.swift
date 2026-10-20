import ApplicationServices
import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows

// Самопроверки слоя окон. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--smoke-windows`: ТОЛЬКО ЧТЕНИЕ — сколько окон знает оконный сервер и сколько из них видит Accessibility, почему
    /// остальные не видны. Печатает числа; имена приложений и заголовки окон — только с флагом `--verbose-names`.
    /// Код 0 — проба права прошла и опрос выполнен; 75 — проверить нельзя не по вине программы (нет сессии пользователя
    /// или Accessibility не доверяет процессу, запущенному из оболочки).
    public static func windows() -> Int32 {
        let verbose = CommandLine.arguments.contains("--verbose-names")
        print("--smoke-windows: только чтение (окна не двигаются, фокус не берётся)")
        guard CGSessionCopyCurrentDictionary() != nil else {
            print("нет сессии пользователя на экране — проверить нельзя")
            return skipped
        }

        // Сторожевой срок: шаг гейта держит общий замок, и повисшая проверка остановила бы всех. Опрос сам укладывается
        // в 12 с, запас — на пробу права.
        guard let outcome = blocking(timeout: 45, { () async -> (trusted: Bool, scan: WindowScan?) in
            let ports = LiveWindowPorts()
            guard await ports.permission.isTrusted() else { return (false, nil) }
            return (true, await ports.source.scan())
        }) else {
            print("опрос окон не уложился в 45 с — проверить нельзя")
            return skipped
        }
        guard outcome.trusted, let scan = outcome.scan else {
            print("право Accessibility: нет (проба — чтение окон Finder не удалась)")
            print("выдаётся владельцем в Системных настройках; для процесса из оболочки право часто не наследуется")
            return skipped
        }

        let summary = scan.summary
        print("право Accessibility: есть (проба — чтение окон Finder)")
        print("приложений опрошено: \(summary.appsScanned), не ответило в срок: \(summary.unresponsiveApps)\(summary.deadlineHit ? ", опрос оборван по дедлайну" : "")")
        print("окон знает оконный сервер (слой 0, от 100 пт): \(summary.windowServerKnown)")
        print("окон видит Accessibility: \(summary.accessibilityVisible) (обычных \(summary.standard), служебных \(summary.nonStandard); свёрнутых \(summary.minimizedVisible), на весь экран \(summary.fullScreenVisible); попадают в профили: \(summary.tracked))")
        let invisible = summary.invisible
        print("не видны Accessibility: \(summary.invisibleTotal) — другой стол \(invisible[.otherSpace] ?? 0), свёрнуто \(invisible[.minimized] ?? 0), скрыто \(invisible[.hidden] ?? 0), служебные \(invisible[.nonStandard] ?? 0), на экране без доступа \(invisible[.notExposed] ?? 0)")

        if verbose {
            print("— имена (по флагу --verbose-names) —")
            var perApp: [String: Int] = [:]
            for window in scan.windows { perApp[window.bundleID, default: 0] += 1 }
            for (bundleID, count) in perApp.sorted(by: { $0.key < $1.key }) {
                print("  \(bundleID): окон \(count)")
            }
            for window in scan.windows where window.isTracked {
                print("  [\(window.bundleID)] «\(window.title)» \(Int(window.frame.width))×\(Int(window.frame.height)) в (\(Int(window.frame.minX)), \(Int(window.frame.minY)))")
            }
        }
        return 0
    }

    /// Выполняет асинхронную работу и ждёт её на текущем потоке не дольше `timeout` секунд; `nil` — не дождались.
    /// Поток-ожидатель не из пула задач Swift, поэтому блокировка его ничему не мешает.
    private static func blocking<Result: Sendable>(timeout: TimeInterval, _ work: @escaping @Sendable () async -> Result) -> Result? {
        let box = ResultBox<Result>()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await work()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return box.value
    }
}

/// Ячейка для результата: пишется до `signal`, читается после `wait`, поэтому гонки нет.
private final class ResultBox<Value: Sendable>: @unchecked Sendable {
    var value: Value?
}
