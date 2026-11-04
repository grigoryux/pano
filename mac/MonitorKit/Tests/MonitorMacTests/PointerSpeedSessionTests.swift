import Foundation
import MonitorCore
import Testing
@testable import MonitorMac

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума: порядок работы со ступенью на ПОДСТАВНОЙ системе (в памяти). Настоящий узел ввода, реестр
// устройств и launchctl здесь не трогаются: тесты ничего не меняют ни в скорости курсора, ни в фоновых задачах владельца.
// Что проверяется: чистое включение и выключение; сон (система вернула своё); ползунок системы ниже максимума; чужие кривые;
// сбои записи и откат «как было»; передача от прежней фоновой программы; и главное — выключенная PANO без своей записи системы
// не касается вовсе (так самопроверки гейта и отладочная копия не снимают чужую ступень).
// ═══════════════════════════════════════════════════════════════════════════════

private typealias Curve = PointerAccelerationCurve.Curve

/// Три штатные кривые из образца (нужны номера, усиления и порядок; полный набор — в тестах основы).
private let stockSample: [Curve] = [
    ["HIDAccelIndex": 0, "HIDAccelGainLinear": 65_536, "HIDAccelTangentSpeedLinear": 484_966, "HIDAccelTangentSpeedParabolicRoot": 1_376_256],
    [
        "HIDAccelIndex": 131_072, "HIDAccelGainLinear": 56_361, "HIDAccelGainParabolic": 95_027, "HIDAccelGainCubic": 15_729,
        "HIDAccelTangentSpeedLinear": 458_752, "HIDAccelTangentSpeedParabolicRoot": 917_504,
    ],
    [
        "HIDAccelIndex": 196_608, "HIDAccelGainLinear": 65_536, "HIDAccelGainParabolic": 123_208, "HIDAccelGainCubic": 23_593,
        "HIDAccelTangentSpeedLinear": 458_752, "HIDAccelTangentSpeedParabolicRoot": 786_432,
    ],
]

private func boosted(_ multiplier: Double) -> [Curve] {
    PointerAccelerationCurve.boosted(stockSample, multiplier: multiplier) ?? []
}

private let foreignCurves: [Curve] = [["HIDAccelIndex": 0, "HIDAccelGainLinear": 65_536], ["HIDAccelIndex": 65_536, "HIDAccelGainLinear": 99_999]]

private func on(_ percent: Int = 45) -> PointerSpeedSetting { PointerSpeedSetting(enabled: true, percent: percent) }
private let off = PointerSpeedSetting(enabled: false, percent: 45)

/// Система в памяти: что стоит, что выбрал ползунок, что записывали, и неисправности по заказу.
private final class FakePointerSystem: PointerSpeedSystem, @unchecked Sendable {
    var curves: [Curve] = []
    var acceleration: [PointerDevice: Double] = [.trackpad: 3.0, .mouse: 0.6875]
    var preferencesValues: [PointerDevice: Double] = [.trackpad: 3.0]
    var stock: [Curve]? = stockSample
    var recovery: PointerRecovery?
    var legacyInstalled = false

    /// Всё, что система делала по просьбе сессии, по порядку: записи и чтения (чтение — слова без «=»).
    var log: [String] = []
    var writes: [String] { log.filter { $0.contains(":") } }

    // Неисправности.
    var rejectCurveWrites = false
    var rejectAccelerationWrites = false
    /// Принимает запись кривых, но не хранит её (система «приняла, но не удержала»).
    var ignoreCurveWrites = false
    /// То же для скорости устройств.
    var ignoreAccelerationWrites = false
    /// Сколько записей кривых пройдёт, прежде чем система начнёт отказывать (`nil` — без предела).
    var curveWritesAllowed: Int?
    var retireFailure: PointerSpeedFailure?
    /// Что делает прежняя фоновая программа в момент остановки (успевает записать своё).
    var onRetire: (() -> Void)?

    func snapshot() throws -> PointerSnapshot {
        log.append("snapshot")
        return PointerSnapshot(curves: curves, acceleration: acceleration)
    }

    func stockCurves() throws -> [Curve] {
        log.append("stock")
        guard let stock else { throw PointerSpeedFailure.noStock }
        return stock
    }

    func preferences() -> [PointerDevice: Double] {
        log.append("preferences")
        return preferencesValues
    }

    func setCurves(_ new: [Curve]) throws {
        if let allowed = curveWritesAllowed {
            guard allowed > 0 else { throw PointerSpeedFailure.rejected }
            curveWritesAllowed = allowed - 1
        }
        if rejectCurveWrites { throw PointerSpeedFailure.rejected }
        log.append("curves:\(new.count)")
        if !ignoreCurveWrites { curves = new }
    }

    func setAcceleration(_ value: Double, for device: PointerDevice) throws {
        if rejectAccelerationWrites { throw PointerSpeedFailure.rejected }
        log.append("accel:\(device == .trackpad ? "trackpad" : "mouse")=\(value)")
        if !ignoreAccelerationWrites { acceleration[device] = value }
    }

    func loadRecovery() throws -> PointerRecovery? {
        log.append("loadRecovery")
        return recovery
    }

    func saveRecovery(_ value: PointerRecovery?) throws {
        log.append(value == nil ? "recovery:drop" : "recovery:save")
        recovery = value
    }

    var hasLegacyAgent: Bool { legacyInstalled }

    func retireLegacyAgent() throws {
        if let retireFailure { throw retireFailure }
        log.append("retire:agent")
        onRetire?()
        legacyInstalled = false
    }

    /// Состояние, которое оставила прежняя фоновая программа: её ступень в системе (сила 1,45), скорость 3,5, задача стоит во «Входе».
    func installLegacyBoost() {
        legacyInstalled = true
        curves = boosted(1.45)
        acceleration[.trackpad] = 3.5
    }
}

@Suite("Скорость курсора: включить и выключить")
struct PointerSpeedSessionTests {
    private let system = FakePointerSystem()
    private let session: PointerSpeedSession

    init() { session = PointerSpeedSession(system: system) }

    @Test("Чистое включение: сначала запись «систему менял я», потом ступень и скорость 3,5 только трекпаду; мышь не тронута")
    func cleanEnable() {
        #expect(session.configure(on()) == .active)
        #expect(system.curves == boosted(1.45))
        #expect(system.acceleration[.trackpad] == 3.5)
        #expect(system.acceleration[.mouse] == 0.6875, "ползунок мыши не на максимуме — своя скорость")
        #expect(system.recovery == PointerRecovery(acceleration: ["HIDTrackpadAcceleration": 3.0, "HIDMouseAcceleration": 0.6875]))
        #expect(system.writes == ["recovery:save", "curves:4", "accel:trackpad=3.5"], "запись до вмешательства, не после")
        #expect(session.lastFailureCode == nil)
    }

    @Test("Выключение возвращает всё: кривых нет, скорость трекпада — по ползунку (3,0), запись снята, мышь не тронута")
    func disableRestores() {
        _ = session.configure(on())
        system.log.removeAll()
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.acceleration[.mouse] == 0.6875)
        #expect(system.recovery == nil)
        #expect(system.writes == ["curves:0", "accel:trackpad=3.0", "recovery:drop"])
    }

    @Test("Выход из программы (stop) убирает ступень так же; без включения — ничего не меняет")
    func stopRestores() {
        _ = session.configure(on())
        #expect(session.stop() == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)

        let untouched = FakePointerSystem()
        #expect(PointerSpeedSession(system: untouched).stop() == .off)
        #expect(untouched.writes.isEmpty && untouched.log == ["loadRecovery"])
    }

    @Test("Сила меняется на ходу: кривая заменяется, запись одна; установившийся проход ничего не пишет и читает один раз")
    func strengthChangeAndSteadyState() {
        _ = session.configure(on(45))
        system.log.removeAll()
        #expect(session.configure(on(80)) == .active)
        #expect(system.curves == boosted(1.80))
        #expect(system.writes == ["curves:4"], "только кривая: скорость 3,5 уже стоит, запись «систему менял я» уже есть")

        system.log.removeAll()
        #expect(session.refresh() == .active)
        #expect(system.writes.isEmpty, "ничего не изменилось — ничего не пишем")
        #expect(system.log == ["stock", "snapshot", "preferences", "loadRecovery"], "один снимок: перечитывать после записи нечего")
    }

    @Test("Сон: система вернула свою скорость 3,0 — сверка ставит 3,5 снова; система стёрла и кривые — ставит и их")
    func wakeResetsSystemValue() {
        _ = session.configure(on())
        system.acceleration[.trackpad] = 3.0
        system.log.removeAll()
        #expect(session.refresh() == .active)
        #expect(system.writes == ["accel:trackpad=3.5"])

        system.acceleration[.trackpad] = 3.0
        system.curves = []
        system.log.removeAll()
        #expect(session.refresh() == .active)
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5)
        #expect(system.writes == ["curves:4", "accel:trackpad=3.5"])
    }

    @Test("Ползунок системы ниже максимума: ступени нет («нужен максимум»), ничего не пишется; вернули на максимум — ступень встаёт; снова ниже — уходит")
    func systemSliderBelowMaximum() {
        system.preferencesValues[.trackpad] = 2.0
        system.acceleration[.trackpad] = 2.0
        #expect(session.configure(on()) == .needsMaximum)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 2.0)
        #expect(system.writes == ["recovery:save"])

        system.preferencesValues[.trackpad] = 3.0
        system.acceleration[.trackpad] = 3.0
        system.log.removeAll()
        #expect(session.refresh() == .active)
        #expect(system.writes == ["curves:4", "accel:trackpad=3.5"])

        system.preferencesValues[.trackpad] = 2.0
        system.acceleration[.trackpad] = 2.0
        system.log.removeAll()
        #expect(session.refresh() == .needsMaximum)
        #expect(system.writes == ["curves:0"], "система сама поставила 2,0 — скорость не трогаем, убираем только кривую")
    }

    @Test("Мышь на максимуме тоже получает ступень: у обоих устройств 3,5; выключение возвращает обоим 3,0")
    func mouseAtMaximum() {
        system.preferencesValues[.mouse] = 3.0
        system.acceleration[.mouse] = 3.0
        #expect(session.configure(on()) == .active)
        #expect(system.acceleration[.trackpad] == 3.5 && system.acceleration[.mouse] == 3.5)
        #expect(session.configure(off) == .off)
        #expect(system.acceleration[.trackpad] == 3.0 && system.acceleration[.mouse] == 3.0)
    }

    @Test("Выключение берёт скорость из ПОЛЗУНКА системы сейчас, а не из прежней записи: владелец мог переставить его, пока PANO работала")
    func restoreFollowsSliderNow() {
        _ = session.configure(on())
        system.preferencesValues[.trackpad] = 2.0
        #expect(session.configure(off) == .off)
        #expect(system.acceleration[.trackpad] == 2.0)
    }

    @Test("Ползунка в настройках нет, а скорость на максимуме — устройство получает ступень по записанному «было» (запасной ответ)")
    func recordedLevelIsTheFallback() {
        system.preferencesValues = [:]
        system.acceleration[.trackpad] = 3.0
        #expect(session.configure(on()) == .active, "записанное «было» 3,0 — максимум")
        #expect(system.recovery?.acceleration["HIDTrackpadAcceleration"] == 3.0)
        #expect(system.acceleration[.trackpad] == 3.5)
        #expect(session.configure(off) == .off)
        #expect(system.acceleration[.trackpad] == 3.0, "и возвращается к записанному, ползунка по-прежнему нет")
    }

    @Test("Только мышь на максимуме, трекпад ниже: ступень включена ради мыши, трекпад живёт по своему ползунку")
    func mouseOnlyTarget() {
        system.preferencesValues = [.trackpad: 2.0, .mouse: 3.0]
        system.acceleration = [.trackpad: 2.0, .mouse: 3.0]
        #expect(session.configure(on()) == .active)
        #expect(system.curves == boosted(1.45))
        #expect(system.acceleration[.mouse] == 3.5 && system.acceleration[.trackpad] == 2.0)
    }

    @Test("Возврат проверяется: система «приняла» скорость, но не удержала — запись о вмешательстве остаётся, и следующий выход довершает")
    func restoreIsVerified() {
        _ = session.configure(on())
        system.ignoreAccelerationWrites = true
        #expect(session.configure(off) == .failed(PointerSpeedFailure.restoreFailed.message))
        #expect(system.recovery != nil, "запись цела: возврат ещё не завершён")
        #expect(system.acceleration[.trackpad] == 3.5)

        system.ignoreAccelerationWrites = false
        #expect(session.configure(off) == .off)
        #expect(system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
    }

    @Test("Устройство, чью скорость поставил кто-то другой (сторонняя утилита, ниже максимума), PANO не исправляет — ни при сверке, ни при выключении")
    func foreignSpeedOnUntouchedDeviceIsLeftAlone() {
        _ = session.configure(on())
        system.acceleration[.mouse] = 1.5
        system.log.removeAll()
        #expect(session.refresh() == .active)
        #expect(system.writes.isEmpty, "мышь не наша — спорить с утилитой каждые пять секунд незачем")
        #expect(session.configure(off) == .off)
        #expect(system.acceleration[.mouse] == 1.5 && system.acceleration[.trackpad] == 3.0)
    }

    @Test("А скорость выше максимума у устройства, которому ступень больше не положена (ползунок ушёл вниз), — след ступени: возвращается ползунку")
    func leftoverBoostOnNonTargetIsReset() {
        system.preferencesValues[.mouse] = 2.0
        system.acceleration[.mouse] = 3.5
        #expect(session.configure(on()) == .active)
        #expect(system.acceleration[.mouse] == 2.0 && system.acceleration[.trackpad] == 3.5)
    }

    @Test("Повреждённая запись (что стояло раньше — неизвестно) всё равно работает: ступень уходит, скорость — по ползунку")
    func emptyRecoveryStillRestores() {
        system.curves = boosted(1.45)
        system.acceleration[.trackpad] = 3.5
        system.recovery = PointerRecovery(acceleration: [:])
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
        #expect(system.acceleration[.mouse] == 0.6875, "у мыши нет ни ползунка, ни записи — не трогаем")
    }
}

@Suite("Скорость курсора: чужое не трогаем")
struct PointerSpeedSafetyTests {
    private let system = FakePointerSystem()
    private let session: PointerSpeedSession

    init() { session = PointerSpeedSession(system: system) }

    @Test("Выключенная PANO без своей записи системы не касается вовсе: ни чтения, ни записи — даже если в системе стоит чья-то ступень")
    func disabledWithoutRecoveryTouchesNothing() {
        system.curves = boosted(1.45)
        system.acceleration[.trackpad] = 3.5
        #expect(session.configure(off) == .off)
        #expect(system.log == ["loadRecovery"], "только проверка, есть ли запись; снимков и записей нет")
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5)
        #expect(session.refresh() == .off && session.stop() == .off)
        #expect(system.writes.isEmpty)
    }

    @Test("Ступень осталась от прежнего запуска и запись есть — выключенная PANO её убирает")
    func leftoverWithRecoveryIsRemoved() {
        system.curves = boosted(1.45)
        system.acceleration[.trackpad] = 3.5
        system.recovery = PointerRecovery(acceleration: ["HIDTrackpadAcceleration": 3.0, "HIDMouseAcceleration": 0.6875])
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
    }

    @Test("Чужие кривые при включении: отказ словами, в системе и в записи ничего не меняется")
    func foreignCurvesRefuse() {
        system.curves = foreignCurves
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.foreign.message))
        #expect(session.lastFailureCode == "foreign")
        #expect(system.curves == foreignCurves && system.recovery == nil && system.writes.isEmpty)
    }

    @Test("Чужой список ТОЙ ЖЕ формы (…, 3,0, 3,5), но не поверх штатных кривых, — тоже чужой: не затирается ни при включении, ни при выключении")
    func lookalikeIsForeign() {
        var lookalike = boosted(1.45)
        lookalike[1]["HIDAccelGainLinear"] = 1
        system.curves = lookalike
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.foreign.message))
        #expect(system.writes.isEmpty && system.recovery == nil)

        system.recovery = PointerRecovery(acceleration: ["HIDTrackpadAcceleration": 3.0])
        #expect(session.configure(off) == .off)
        #expect(system.curves == lookalike, "чужое осталось")
        #expect(system.recovery == nil)
    }

    @Test("Штатных кривых нет в реестре (трекпад отключён), а ступень стоит и запись есть: выключение всё равно убирает её — по форме")
    func restoreWithoutStockFallsBackToShape() {
        _ = session.configure(on())
        system.stock = nil
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.recovery == nil)
    }

    @Test("Другая программа заняла кривые, пока ступень стояла: сверка говорит об этом и не пишет; выключение отпускает запись, чужое не трогает")
    func foreignAppearsLater() {
        _ = session.configure(on())
        system.curves = foreignCurves
        system.log.removeAll()
        #expect(session.refresh() == .failed(PointerSpeedFailure.foreign.message))
        #expect(system.writes.isEmpty)
        #expect(session.configure(off) == .off)
        #expect(system.curves == foreignCurves, "чужие кривые остались")
        #expect(system.recovery == nil, "запись снята: PANO больше ничего не должна")
        #expect(system.writes == ["recovery:drop"])
    }

    @Test("Нет штатных кривых (ни трекпада, ни мыши Apple) или они не того вида — отказ, ничего не записано")
    func unsupportedStock() {
        system.stock = nil
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.noStock.message))
        #expect(session.lastFailureCode == "no-stock")
        system.stock = [stockSample[2]]
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.unsupported.message))
        #expect(session.lastFailureCode == "unsupported")
        #expect(system.writes.isEmpty && system.recovery == nil)
    }

    @Test("Запись о вмешательстве не легла на диск — до системы дело не доходит")
    func recoveryWriteFailure() {
        final class FailingRecovery: PointerSpeedSystem {
            let base = FakePointerSystem()
            func snapshot() throws -> PointerSnapshot { try base.snapshot() }
            func stockCurves() throws -> [Curve] { try base.stockCurves() }
            func preferences() -> [PointerDevice: Double] { base.preferences() }
            func setCurves(_ curves: [Curve]) throws { try base.setCurves(curves) }
            func setAcceleration(_ value: Double, for device: PointerDevice) throws { try base.setAcceleration(value, for: device) }
            func loadRecovery() throws -> PointerRecovery? { nil }
            func saveRecovery(_ recovery: PointerRecovery?) throws { throw StoreFile.Failure.io(28) }
            var hasLegacyAgent: Bool { false }
            func retireLegacyAgent() throws {}
        }
        let failing = FailingRecovery()
        let state = PointerSpeedSession(system: failing).configure(on())
        #expect(state == .failed(PointerSpeedFailure.unexpected.message))
        #expect(failing.base.writes.isEmpty, "система не тронута")
    }
}

@Suite("Скорость курсора: сбои записи и откат «как было»")
struct PointerSpeedRollbackTests {
    private let system = FakePointerSystem()
    private let session: PointerSpeedSession

    init() { session = PointerSpeedSession(system: system) }

    @Test("Система отвергла кривые: отказ, всё как было, запись о вмешательстве снята (первое включение)")
    func curvesRejected() {
        system.rejectCurveWrites = true
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.rejected.message))
        #expect(session.lastFailureCode == "rejected")
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
        #expect(system.writes == ["recovery:save", "recovery:drop"])
    }

    @Test("Система приняла кривые, но не удержала: «не удержала», откат, запись снята")
    func curvesNotHeld() {
        system.ignoreCurveWrites = true
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.notHeld.message))
        #expect(session.lastFailureCode == "not-held")
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil, "скорость, которую успели поставить, тоже вернулась")
    }

    @Test("Кривые записаны, а скорость отвергнута: кривые откатываются, запись снята")
    func accelerationRejectedAfterCurves() {
        system.rejectAccelerationWrites = true
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.rejected.message))
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
        #expect(system.writes == ["recovery:save", "curves:4", "curves:0", "recovery:drop"])
    }

    @Test("Не вышел и сам откат: запись остаётся, и когда система снова отвечает, выключение довершает возврат")
    func rollbackFailsThenRecovers() {
        system.rejectAccelerationWrites = true
        system.curveWritesAllowed = 1
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.restoreFailed.message))
        #expect(session.lastFailureCode == "restore")
        #expect(system.curves == boosted(1.45), "кривая осталась")
        #expect(system.recovery != nil, "запись цела: по ней возврат довершится")

        system.rejectAccelerationWrites = false
        system.curveWritesAllowed = nil
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && system.recovery == nil)
    }

    @Test("Не вышло изменить силу на ходу: возвращается прежняя сила, а не «нет ступени»; запись остаётся (ступень стоит)")
    func failedStrengthChangeKeepsPrevious() {
        _ = session.configure(on(45))
        system.rejectAccelerationWrites = true
        system.acceleration[.trackpad] = 3.0
        system.log.removeAll()
        #expect(session.configure(on(80)) == .failed(PointerSpeedFailure.rejected.message))
        #expect(system.curves == boosted(1.45), "прежняя ступень на месте")
        #expect(system.recovery != nil)
    }

    @Test("Не удалось прочитать систему: отказ, ничего не записано")
    func unreadableSystem() {
        final class Broken: PointerSpeedSystem {
            func snapshot() throws -> PointerSnapshot { throw PointerSpeedFailure.unreadable }
            func stockCurves() throws -> [Curve] { stockSample }
            func preferences() -> [PointerDevice: Double] { [:] }
            func setCurves(_ curves: [Curve]) throws { Issue.record("записи быть не должно") }
            func setAcceleration(_ value: Double, for device: PointerDevice) throws { Issue.record("записи быть не должно") }
            func loadRecovery() throws -> PointerRecovery? { nil }
            func saveRecovery(_ recovery: PointerRecovery?) throws { Issue.record("записи быть не должно") }
            var hasLegacyAgent: Bool { false }
            func retireLegacyAgent() throws {}
        }
        let broken = PointerSpeedSession(system: Broken())
        #expect(broken.configure(on()) == .failed(PointerSpeedFailure.unreadable.message))
        #expect(broken.lastFailureCode == "unreadable")
    }
}

@Suite("Скорость курсора: замена прежней фоновой программы")
struct PointerSpeedLegacyTests {
    private let system = FakePointerSystem()
    private let session: PointerSpeedSession

    init() {
        session = PointerSpeedSession(system: system)
        system.installLegacyBoost()
    }

    @Test("Пока PANO выключена, прежняя программа живёт: ничего не пишется, строка говорит, что скорость даёт она")
    func offWithLegacy() {
        #expect(session.configure(off) == .legacyHelperRunning)
        #expect(system.writes.isEmpty && system.legacyInstalled && system.curves == boosted(1.45))
    }

    @Test("Включение берёт на себя: ступень новой силы, прежняя задача остановлена ПОСЛЕ записи; прежняя скорость — по ползунку (3,0), не 3,5 прежней программы")
    func takeover() {
        #expect(session.configure(on(30)) == .active)
        #expect(system.curves == boosted(1.30) && system.acceleration[.trackpad] == 3.5)
        #expect(!system.legacyInstalled)
        #expect(system.writes == ["recovery:save", "curves:4", "accel:trackpad=3.5", "retire:agent"], "первый проход пишет и кривую, и скорость — доказывает запись; остановка прежней — после")
        #expect(system.recovery?.acceleration["HIDTrackpadAcceleration"] == 3.0)
        // После замены выключение даёт обычную скорость, а прежняя программа назад не возвращается.
        #expect(session.configure(off) == .off)
        #expect(system.curves.isEmpty && system.acceleration[.trackpad] == 3.0 && !system.legacyInstalled)
    }

    @Test("Прежняя программа успела записать своё за миг до остановки — вторая сверка возвращает ступень PANO")
    func legacyWritesAtLastMoment() {
        system.onRetire = { [system] in system.curves = boosted(1.45) }
        #expect(session.configure(on(30)) == .active)
        #expect(system.curves == boosted(1.30))
        #expect(system.writes == ["recovery:save", "curves:4", "accel:trackpad=3.5", "retire:agent", "curves:4"])
    }

    @Test("Запись PANO не вышла — прежняя программа НЕ останавливается, её ступень на месте (владелец не остаётся ни с чем)")
    func writeFailureKeepsLegacy() {
        system.rejectCurveWrites = true
        #expect(session.configure(on(30)) == .failed(PointerSpeedFailure.rejected.message))
        #expect(system.legacyInstalled, "задача стоит")
        #expect(!system.log.contains("retire:agent"))
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5, "её ступень цела")
        #expect(system.recovery == nil)
    }

    @Test("Остановить прежнюю программу не вышло — ступень возвращается к тому, что стояло (её же), отказ словами")
    func retireFailureRollsBack() {
        system.retireFailure = .legacyStuck
        #expect(session.configure(on(30)) == .failed(PointerSpeedFailure.legacyStuck.message))
        #expect(session.lastFailureCode == "legacy-stuck")
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5 && system.legacyInstalled)
        #expect(system.recovery == nil)
    }

    @Test("Чужой фоновый ускоритель — отказ с понятными словами, откат")
    func foreignAgent() {
        system.retireFailure = .legacyForeign
        #expect(session.configure(on()) == .failed(PointerSpeedFailure.legacyForeign.message))
        #expect(session.lastFailureCode == "legacy-foreign")
        #expect(system.curves == boosted(1.45) && system.recovery == nil)
    }

    @Test("Прежняя программа при ползунке ниже максимума: ступени у неё сейчас нет, PANO её всё равно заменяет и ждёт максимума")
    func legacyWithSliderBelowMaximum() {
        system.curves = []
        system.acceleration[.trackpad] = 2.0
        system.preferencesValues[.trackpad] = 2.0
        #expect(session.configure(on()) == .needsMaximum)
        #expect(!system.legacyInstalled)
        #expect(system.writes == ["recovery:save", "curves:0", "retire:agent"], "писать нечего, но запись доказана: пустой список кривых — как и стоял")
    }

    @Test("Та же сила, что у прежней программы (так у владельца): писать было бы нечего — PANO всё равно записывает те же значения ДО остановки прежней, чтобы доказать, что запись проходит")
    func identicalStrengthStillProvesWriting() {
        #expect(session.configure(on(45)) == .active)
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5, "курсор не изменился")
        #expect(system.writes == ["recovery:save", "curves:4", "accel:trackpad=3.5", "retire:agent"])
    }

    @Test("Запись из PANO не проходит, хотя значения те же: прежняя программа НЕ останавливается (без «доказательства» PANO бы этого не заметила и забрала бы единственную рабочую)")
    func blockedWritesWithIdenticalStateKeepLegacy() {
        system.rejectCurveWrites = true
        #expect(session.configure(on(45)) == .failed(PointerSpeedFailure.rejected.message))
        #expect(system.legacyInstalled && !system.log.contains("retire:agent"))
        #expect(system.curves == boosted(1.45) && system.acceleration[.trackpad] == 3.5 && system.recovery == nil)

        system.rejectCurveWrites = false
        system.rejectAccelerationWrites = true
        #expect(session.configure(on(45)) == .failed(PointerSpeedFailure.rejected.message), "и скорость тоже доказывается")
        #expect(system.legacyInstalled)
    }

    @Test("Без прежней программы доказывать нечем и незачем: то же значение второй раз не пишется")
    func noProofWithoutLegacy() {
        let plain = FakePointerSystem()
        let fresh = PointerSpeedSession(system: plain)
        _ = fresh.configure(on(45))
        plain.log.removeAll()
        #expect(fresh.configure(on(45)) == .active)
        #expect(plain.writes.isEmpty)
    }
}

@Suite("Скорость курсора: слой пишет в журнал смены, а не каждый проход", .timeLimit(.minutes(1)))
struct LivePointerSpeedLogTests {
    @Test("Событие — только когда состояние или причина отказа сменились; в нём короткие метки, без слов для владельца")
    func logsOnlyChanges() async {
        let system = FakePointerSystem()
        let log = MemoryEventLog()
        let live = LivePointerSpeed(system: system, sink: log)

        _ = await live.configure(on())
        _ = await live.refresh()
        _ = await live.refresh()
        #expect(log.events.count == 1)
        #expect(log.events.first?.kind == "pointer.speed" && log.events.first?.fields["state"] == "active")
        #expect(log.events.first?.fields["failure"] == nil)

        system.curves = foreignCurves
        _ = await live.refresh()
        _ = await live.refresh()
        #expect(log.events.count == 2)
        #expect(log.events.last?.fields["state"] == "failed" && log.events.last?.fields["failure"] == "foreign")

        system.curves = []
        _ = await live.refresh()
        #expect(log.events.last?.fields["state"] == "active" && log.events.count == 3)

        _ = await live.stop()
        #expect(log.events.last?.fields["state"] == "off" && log.events.count == 4)
        let words = log.events.flatMap(\.fields.values).filter { value in
            if case .string(let text) = value { text.contains(" ") } else { false }
        }
        #expect(words.isEmpty, "слов в журнале нет: только метки")
    }
}
