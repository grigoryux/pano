import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума: порядок работы со ступенью. Числа кривых — в `MonitorCore/PointerSpeed.swift`, вызовы системы
// (IOKit, настройки, launchctl) — в `LivePointerSpeed.swift`; здесь только решения, поэтому всё проверяется на подставной системе.
//
// Правила, на которых держится безопасность (курсор общий для всего Mac, ступень живёт в системе до перезагрузки):
//   • Выключенная PANO системы не касается вовсе, пока рядом с её данными нет записи `PointerRecovery`. Запись появляется ДО
//     первого вмешательства и исчезает после проверенного возврата. Поэтому самопроверки гейта (другая папка данных), отладочная
//     копия и PANO, которой ступень не включали, ничьей ступени не снимают.
//   • Чужие кривые (не штатные + наша ступень) не трогаются: «Скоростью управляет другая программа».
//   • Каждый проход «включить» — одна сделка: либо система в нужном виде и это проверено повторным чтением, либо всё как было до
//     прохода. Прежняя фоновая программа останавливается ТОЛЬКО после того, как PANO сама поставила ступень и проверила, — иначе
//     при сбое записи владелец остался бы и без неё, и без PANO.
//   • Ползунок системы — хозяин ниже максимума: ступень стоит, лишь пока скорость устройства в «Системных настройках» на максимуме.
// ═══════════════════════════════════════════════════════════════════════════════

/// Устройства со своей скоростью в «Системных настройках» (ползунок «Скорость отслеживания»).
enum PointerDevice: String, CaseIterable, Sendable {
    case trackpad = "HIDTrackpadAcceleration"
    case mouse = "HIDMouseAcceleration"

    /// Где система хранит выбор ползунка (общий домен настроек).
    var preferenceKey: String {
        switch self {
        case .trackpad: "com.apple.trackpad.scaling"
        case .mouse: "com.apple.mouse.scaling"
        }
    }
}

/// То, что сейчас стоит в узле ввода: пользовательские кривые и скорость каждого устройства.
struct PointerSnapshot: Equatable {
    var curves: [PointerAccelerationCurve.Curve]
    var acceleration: [PointerDevice: Double]
}

/// Запись «PANO меняла скорость в системе». Лежит рядом с данными именно этой копии программы.
struct PointerRecovery: Codable, Equatable {
    /// Скорость каждого устройства до PANO (по `rawValue`): запасной ответ, если в настройках системы значения нет.
    var acceleration: [String: Double]
}

/// Отказ с меткой для журнала (коротко, без слов) и словами для владельца.
struct PointerSpeedFailure: Error, Equatable {
    let code: String
    let message: String

    static let unavailable = PointerSpeedFailure(code: "unavailable", message: "Система управления курсором не отвечает. Повторите попытку.")
    static let rejected = PointerSpeedFailure(code: "rejected", message: "macOS не приняла новую скорость. Повторите попытку.")
    static let unreadable = PointerSpeedFailure(code: "unreadable", message: "Не удалось прочитать скорость курсора. Повторите попытку.")
    static let noStock = PointerSpeedFailure(code: "no-stock", message: "Не нашла штатную кривую скорости. Нужен трекпад или мышь Apple.")
    static let unsupported = PointerSpeedFailure(code: "unsupported", message: "Этот Mac отдаёт кривую скорости в незнакомом виде — ускорение не включить.")
    static let foreign = PointerSpeedFailure(code: "foreign", message: "Скоростью курсора уже управляет другая программа. Выключите в ней ускорение и повторите.")
    static let notHeld = PointerSpeedFailure(code: "not-held", message: "macOS приняла скорость, но не удержала её. Повторите попытку.")
    static let restoreFailed = PointerSpeedFailure(code: "restore", message: "Не удалось вернуть прежнюю скорость. Нажмите «Повторить» или перезагрузите Mac.")
    static let legacyForeign = PointerSpeedFailure(code: "legacy-foreign", message: "Найден другой фоновый ускоритель курсора. Отключите его и повторите.")
    static let legacyStuck = PointerSpeedFailure(code: "legacy-stuck", message: "Не удалось остановить прежнюю фоновую программу. Повторите попытку.")
    static let unexpected = PointerSpeedFailure(code: "unexpected", message: "Не удалось изменить скорость курсора. Повторите попытку.")
}

/// Система, как её видит сессия. Настоящая — `HIDPointerSystem` (IOKit, настройки, launchctl); в тестах — подставная.
protocol PointerSpeedSystem: AnyObject {
    func snapshot() throws -> PointerSnapshot
    /// Штатные кривые из реестра устройств (трекпад или мышь Apple).
    func stockCurves() throws -> [PointerAccelerationCurve.Curve]
    /// Выбор ползунков «Системных настроек»; устройства без значения в словаре нет.
    func preferences() -> [PointerDevice: Double]
    func setCurves(_ curves: [PointerAccelerationCurve.Curve]) throws
    func setAcceleration(_ value: Double, for device: PointerDevice) throws
    func loadRecovery() throws -> PointerRecovery?
    func saveRecovery(_ recovery: PointerRecovery?) throws
    /// Стоит ли прежняя фоновая программа «10 из 9» (отдельная задача во «Входе», которую поставили до PANO).
    var hasLegacyAgent: Bool { get }
    func retireLegacyAgent() throws
}

/// Все операции последовательны (в программе — внутри actor `LivePointerSpeed`).
final class PointerSpeedSession {
    /// Допуск при сравнении скорости: система хранит число в формате 16.16.
    static let tolerance = 0.0001

    private let system: any PointerSpeedSystem
    private var setting = PointerSpeedSetting()
    /// Метка отказа последнего прохода для журнала; `nil` — проход удался.
    private(set) var lastFailureCode: String?

    init(system: any PointerSpeedSystem) { self.system = system }

    func configure(_ setting: PointerSpeedSetting) -> PointerSpeedState {
        self.setting = setting
        return refresh()
    }

    /// Сверка с системой: включена — привести к нужному виду, выключена — вернуть своё, если было.
    func refresh() -> PointerSpeedState {
        lastFailureCode = nil
        do {
            if setting.enabled { return try apply() }
            try restore()
            return system.hasLegacyAgent ? .legacyHelperRunning : .off
        } catch let failure as PointerSpeedFailure {
            lastFailureCode = failure.code
            return .failed(failure.message)
        } catch {
            lastFailureCode = PointerSpeedFailure.unexpected.code
            return .failed(PointerSpeedFailure.unexpected.message)
        }
    }

    /// Выход из программы: ступень уходит вместе с PANO.
    func stop() -> PointerSpeedState {
        setting.enabled = false
        return refresh()
    }

    // MARK: Включить

    private func apply() throws -> PointerSpeedState {
        let stock = try system.stockCurves()
        guard let wanted = PointerAccelerationCurve.boosted(stock, multiplier: setting.multiplier) else {
            throw PointerSpeedFailure.unsupported
        }
        let before = try system.snapshot()
        // Свои кривые — штатные плюс ступень (в том числе оставшаяся от прежнего запуска или прежней фоновой программы, любой силы).
        // Всё остальное принадлежит другой программе, даже если форма похожа.
        guard before.curves.isEmpty || PointerAccelerationCurve.isBoost(before.curves, over: stock) else {
            throw PointerSpeedFailure.foreign
        }
        let preferences = system.preferences()
        let existing = try system.loadRecovery()
        let recovery = existing ?? PointerRecovery(acceleration: Self.original(before, preferences))
        if existing == nil { try system.saveRecovery(recovery) }
        do {
            // Пока стоит прежняя программа, ПЕРВЫЙ проход обязан записать: если у PANO та же сила, что у неё, писать было бы нечего, и
            // «проверка» ничего бы не доказала — а прежняя программа после остановки уже не вернёт ступень сама.
            var state = try converge(from: before, wanted: wanted, recovery: recovery, preferences: preferences, proving: system.hasLegacyAgent)
            if system.hasLegacyAgent {
                try system.retireLegacyAgent()
                // Прежняя программа могла успеть записать своё за миг до остановки: сверяем ещё раз.
                state = try converge(from: try system.snapshot(), wanted: wanted, recovery: recovery, preferences: system.preferences())
            }
            return state
        } catch {
            // Не вышло: система как была до этого прохода. Прежняя фоновая программа к этому моменту может быть уже остановлена (если
            // сорвалась вторая сверка): тогда её ступень остаётся до перезагрузки, а PANO скажет об отказе и предложит «Повторить».
            try rollback(to: before, dropRecovery: existing == nil)
            throw error
        }
    }

    /// Приводит систему из состояния `current` к нужному виду. Пишет только то, что отличается, и только после записи читает
    /// повторно, чтобы проверить: в установившемся режиме проход — одно чтение. `proving` — записать нужное и там, где оно уже стоит
    /// (те же значения: курсор не меняется), чтобы доказать, что запись из PANO проходит.
    private func converge(
        from current: PointerSnapshot, wanted: [PointerAccelerationCurve.Curve], recovery: PointerRecovery,
        preferences: [PointerDevice: Double], proving: Bool = false
    ) throws -> PointerSpeedState {
        let level = { (device: PointerDevice) -> Double? in preferences[device] ?? recovery.acceleration[device.rawValue] }
        // Ступень получает устройство, у которого ползунок на максимуме; остальные живут по своему ползунку.
        let targets = current.acceleration.keys.filter { (level($0) ?? 0) >= PointerAccelerationCurve.systemMaximum }
        let curves = targets.isEmpty ? [] : wanted
        var wrote = false
        if current.curves != curves || proving {
            try system.setCurves(curves)
            wrote = true
        }
        for (device, live) in current.acceleration {
            if targets.contains(device) {
                if proving || abs(live - PointerAccelerationCurve.boostedValue) > Self.tolerance {
                    try system.setAcceleration(PointerAccelerationCurve.boostedValue, for: device)
                    wrote = true
                }
            } else if live > PointerAccelerationCurve.systemMaximum + Self.tolerance, let value = level(device), abs(live - value) > Self.tolerance {
                // Скорость выше максимума система сама не держит: это ступень (наша или оставшаяся) на устройстве, которому она больше не
                // положена, — возвращаем его ползунку. Устройство со скоростью ниже максимума не трогаем: чья она, неизвестно (владелец
                // или сторонняя утилита), и спорить с ней каждые пять секунд незачем.
                try system.setAcceleration(value, for: device)
                wrote = true
            }
        }
        let after = wrote ? try system.snapshot() : current
        guard after.curves == curves,
              targets.allSatisfy({ abs((after.acceleration[$0] ?? -1) - PointerAccelerationCurve.boostedValue) <= Self.tolerance }) else {
            throw PointerSpeedFailure.notHeld
        }
        return targets.isEmpty ? .needsMaximum : .active
    }

    /// Возврат к тому, что было до прохода. Не вышел сам возврат — запись остаётся, и следующий проход (или выход) довершит.
    private func rollback(to before: PointerSnapshot, dropRecovery: Bool) throws {
        do {
            let current = try system.snapshot()
            if current.curves != before.curves { try system.setCurves(before.curves) }
            for (device, value) in before.acceleration where abs((current.acceleration[device] ?? value) - value) > Self.tolerance {
                try system.setAcceleration(value, for: device)
            }
            if dropRecovery { try system.saveRecovery(nil) }
        } catch {
            throw PointerSpeedFailure.restoreFailed
        }
    }

    /// Что стояло у устройств до PANO. Выше штатного максимума система значений не знает: 3,5 — чья-то ступень, а не выбор владельца.
    private static func original(_ snapshot: PointerSnapshot, _ preferences: [PointerDevice: Double]) -> [String: Double] {
        var result: [String: Double] = [:]
        for (device, live) in snapshot.acceleration {
            result[device.rawValue] = min(preferences[device] ?? live, PointerAccelerationCurve.systemMaximum)
        }
        return result
    }

    // MARK: Выключить

    /// Убирает ступень, если её поставила эта копия PANO (запись есть). Записи нет — системы не касается вовсе. Чужие кривые не
    /// трогает; скорость возвращает только тем устройствам, у которых она выше максимума (так бывает лишь от ступени).
    private func restore() throws {
        guard let recovery = try system.loadRecovery() else { return }
        let current = try system.snapshot()
        // Штатные кривые нужны, чтобы не принять за свой чужой список похожей формы; нет их (трекпад отключён) — решает форма.
        let stock = try? system.stockCurves()
        guard current.curves.isEmpty || PointerAccelerationCurve.isBoost(current.curves, over: stock) else {
            // Кривые уже чужие: отпускаем, ничего не меняя.
            try system.saveRecovery(nil)
            return
        }
        let preferences = system.preferences()
        if !current.curves.isEmpty { try system.setCurves([]) }
        var expected: [PointerDevice: Double] = [:]
        for (device, live) in current.acceleration {
            guard live > PointerAccelerationCurve.systemMaximum + Self.tolerance,
                  let value = preferences[device] ?? recovery.acceleration[device.rawValue],
                  abs(live - value) > Self.tolerance else { continue }
            try system.setAcceleration(value, for: device)
            expected[device] = value
        }
        let after = try system.snapshot()
        // Запись снимается только после проверки: «система приняла, но не удержала» оставляет её, и возврат довершится.
        guard after.curves.isEmpty,
              expected.allSatisfy({ abs((after.acceleration[$0.key] ?? .infinity) - $0.value) <= Self.tolerance }) else {
            throw PointerSpeedFailure.restoreFailed
        }
        try system.saveRecovery(nil)
    }
}
