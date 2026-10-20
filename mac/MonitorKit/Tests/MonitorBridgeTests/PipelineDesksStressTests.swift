import CoreGraphics
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

// Сквозной сценарий рабочих столов не виснет. Плавающее зависание проявляется под нагрузкой, а ожидание продолжения не прерывает
// ни `.timeLimit`, ни отмена: поэтому сценарий гоняется 50 раз одновременно, и у КАЖДОГО прогона потолок настоящего времени —
// гонка с таймером. Не уложился — тест красный с шагом, на котором прогон встал, а не прогон под общим замком гейта навсегда.

/// Выполняет `body` с потолком настоящего времени; `false` — не уложилось (задача брошена и отменена, прогон тестов идёт дальше).
func finishes(within seconds: Double, _ body: @escaping @Sendable () async -> Void) async -> Bool {
    let done = Locked(false)
    let task = Task {
        await body()
        done.withLock { $0 = true }
    }
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if done.withLock({ $0 }) { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    task.cancel()
    return done.withLock { $0 }
}

@Suite("Сквозной сценарий рабочих столов не виснет под нагрузкой")
struct PipelineDesksStressTests {
    /// Тот же день, что в «Рабочие столы сквозь мост»: сохранённая раскладка и окна, столы при закрытом окне программы, окно открыли и
    /// закрыли. Каждый шаг отмечается — по отметке видно, где встал зависший прогон.
    private static func scenario(step: Locked<String>) async -> Int {
        func at(_ name: String) { step.withLock { $0 = name } }
        let p = Pipeline()
        p.desktop.setCGOnly([
            CGOnlyWindow(number: 900, pid: 600, bundleID: "com.example.mail", bounds: CGRect(x: 100, y: -1100, width: 800, height: 600), classification: .otherSpace),
        ])
        at("запуск")
        await p.start()
        at("сбор набора")
        await p.drive(12)
        at("«Сохранить раскладку»")
        _ = await p.call { await p.displayAdapter.saveCurrentLayout() }
        await p.drive(8)
        at("«Сохранить окна»")
        _ = await p.call { await p.windowAdapter.saveWindows(pinned: true) }
        await p.drive(3)
        at("столы при закрытом окне")
        _ = await p.windowAdapter.desks()
        at("окно открыто")
        await p.windowAdapter.setDesksWatched(true)
        let open = await p.windowAdapter.desks()
        at("смена стола")
        p.send(.activeSpaceChanged)
        await p.drive(1)
        at("окно закрыто")
        await p.windowAdapter.setDesksWatched(false)
        _ = await p.windowAdapter.desks()
        at("конец")
        return open.windows.count
    }

    @Test("50 прогонов сквозного сценария одновременно: каждый укладывается в 60 с настоящего времени и видит окна")
    func fiftyRunsFinish() async {
        let outcomes = await withTaskGroup(of: (run: Int, finished: Bool, step: String, windows: Int).self) { group in
            for run in 0..<50 {
                group.addTask {
                    let step = Locked("не начат")
                    let windows = Locked(-1)
                    let finished = await finishes(within: 60) {
                        let count = await Self.scenario(step: step)
                        windows.withLock { $0 = count }
                    }
                    return (run, finished, step.withLock { $0 }, windows.withLock { $0 })
                }
            }
            var all: [(run: Int, finished: Bool, step: String, windows: Int)] = []
            for await outcome in group { all.append(outcome) }
            return all
        }
        let stuck = outcomes.filter { !$0.finished }
        #expect(stuck.isEmpty, "зависли прогоны: \(stuck.map { "№\($0.run) на шаге «\($0.step)»" })")
        #expect(outcomes.filter(\.finished).allSatisfy { $0.windows == 4 }, "окна для холста: \(outcomes.map(\.windows))")
    }
}
