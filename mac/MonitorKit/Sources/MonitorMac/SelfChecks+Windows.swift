import ApplicationServices
import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows

// Самопроверки слоя окон. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--smoke-windows`: ТОЛЬКО ЧТЕНИЕ — сколько окон знает оконный сервер и сколько из них видит Accessibility, почему
    /// остальные не видны. Печатает числа; имена приложений и заголовки окон — только с флагом `--verbose-names`.
    /// Код 0 — проба права прошла и опрос выполнен; 75 — проверить нельзя не по вине программы (нет сессии пользователя,
    /// экран заблокирован или Accessibility не доверяет процессу, запущенному из оболочки); 1 — опрос завис (ошибка программы).
    public static func windows() -> Int32 {
        let verbose = CommandLine.arguments.contains("--verbose-names")
        print("--smoke-windows: только чтение (окна не двигаются, фокус не берётся)")
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session != nil else {
            print("нет сессии пользователя на экране — проверить нельзя")
            return skipped
        }
        if screenIsLocked(session: session) {
            print("экран заблокирован — Accessibility не отдаёт окна, проверить нельзя")
            return skipped
        }
        return windowsReport(timeout: windowsWatchdog, verbose: verbose) { () async -> WindowsProbe in
            let ports = LiveWindowPorts()
            guard await ports.permission.isTrusted() else { return (false, nil) }
            return (true, await ports.source.scan())
        }
    }

    /// Экран сеанса заблокирован (владелец ушёл, сработала блокировка). Пока он заблокирован, Accessibility отдаёт вместо окон
    /// приложений заглушки, и окна прочитать нельзя: это «проверить нельзя», а не ошибка программы. Без аргумента смотрит
    /// сеанс самого процесса.
    public static func screenIsLocked(session: [String: Any]? = CGSessionCopyCurrentDictionary() as? [String: Any]) -> Bool {
        (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.intValue == 1
    }

    /// Итог пробы: есть ли право и что увидел опрос.
    typealias WindowsProbe = (trusted: Bool, scan: WindowScan?)

    /// Сторожевой срок: шаг гейта держит общий замок, и повисшая проверка остановила бы всех. Проба права укладывается в
    /// ~8 с (`AXPermissionProbe.worstCaseSeconds`), опрос — в 12 с (`BoundedFanOut.defaultDeadline`, его собственный потолок),
    /// запас — вдвое с лишним. Не уложились — значит, завис сам опрос.
    static let windowsWatchdog: TimeInterval = 45

    /// Ждёт пробу не дольше `timeout` секунд и печатает отчёт. Зависание — НЕ «проверить нельзя»: проба и опрос держат свои
    /// потолки, поэтому превышение сторожевого срока означает ошибку программы, и шаг гейта должен быть красным (1), а не
    /// «пропущено» (75).
    static func windowsReport(timeout: TimeInterval, verbose: Bool, probe: @escaping @Sendable () async -> WindowsProbe) -> Int32 {
        guard let outcome = blocking(timeout: timeout, probe) else {
            print("опрос окон завис: не уложился в \(String(format: "%g", timeout)) с (проба права держит ~8 с, опрос — 12 с) — это ошибка программы")
            return 1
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

    /// Выполняет асинхронную работу и ждёт её на текущем потоке не дольше `timeout` секунд; `nil` — не дождались (работа при
    /// этом отменяется: послушная отмене на этом и кончится). Поток-ожидатель не из пула задач Swift, поэтому блокировка
    /// его ничему не мешает.
    private static func blocking<Result: Sendable>(timeout: TimeInterval, _ work: @escaping @Sendable () async -> Result) -> Result? {
        let box = ResultBox<Result>()
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            box.value = await work()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            task.cancel()
            return nil
        }
        return box.value
    }
}

/// Ячейка для результата: пишется до `signal`, читается после `wait`, поэтому гонки нет.
private final class ResultBox<Value: Sendable>: @unchecked Sendable {
    var value: Value?
}
