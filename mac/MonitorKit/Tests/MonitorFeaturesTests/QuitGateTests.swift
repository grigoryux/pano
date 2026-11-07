import Foundation
import Testing
@testable import MonitorFeatures

@MainActor
@Suite("Выход посреди проверки записи или смены разрешения откладывается до итога", .timeLimit(.minutes(1)))
struct QuitGateTests {
    @Test("Пока идёт проверка записи, смена разрешения, капсула расстановки, перенос или второй вход, выходить нельзя; другие действия выход не держат")
    func mustWaitOnlyForWriteCheck() {
        let rig = ModelRig()
        #expect(!QuitGate.mustWait(rig.model))
        rig.model.activity = .checkingWrite
        #expect(QuitGate.mustWait(rig.model))
        rig.model.activity = .settingMode
        #expect(QuitGate.mustWait(rig.model), "смена разрешения сама откатывает файл и экраны в конце — бросать её нельзя")
        for activity in [Activity.applyingArrangement, .carryingOver, .hidingDuplicate, .showingDuplicate, .decidingDuplicate] {
            rig.model.activity = activity
            #expect(QuitGate.mustWait(rig.model), "\(activity): бросать на середине нельзя")
        }
        rig.model.activity = .savingLayout
        #expect(!QuitGate.mustWait(rig.model), "сохранение раскладки выход не держит")
        rig.model.activity = nil
        #expect(!QuitGate.mustWait(rig.model))
    }

    @Test("Ожидание кончается, как только проверка закончилась, а не по сроку")
    func waitsUntilCheckEnds() async {
        let rig = ModelRig()
        rig.model.activity = .checkingWrite
        let finished = Locked(false)
        let waiter = Task { @MainActor in
            await QuitGate.waitUntilSafe(model: rig.model, limit: .seconds(30), poll: .milliseconds(5))
            finished.withLock { $0 = true }
        }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(!finished.withLock { $0 }, "проверка идёт — выход ждёт")
        rig.model.activity = nil
        await waiter.value
        #expect(finished.withLock { $0 })
    }

    @Test("Страховка: проверка «зависла» — по сроку выходим как есть")
    func giveUpAfterLimit() async {
        let rig = ModelRig()
        rig.model.activity = .checkingWrite
        let started = ContinuousClock.now
        await QuitGate.waitUntilSafe(model: rig.model, limit: .milliseconds(80), poll: .milliseconds(5))
        #expect(ContinuousClock.now - started >= .milliseconds(80))
        #expect(QuitGate.mustWait(rig.model), "проверка так и не кончилась — но ждать дольше нельзя")
    }
}

/// Флаг под замком для тестов выше.
private final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
