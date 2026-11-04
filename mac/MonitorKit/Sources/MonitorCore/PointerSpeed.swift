import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума macOS («10 из 9»). Ползунок «Скорость отслеживания» кончается на 9 из 9 (значение 3,0 в
// настройках). У трекпада десять кривых ускорения с номерами от 0 до 3,0, а фильтр указателя берёт последнюю кривую, чей номер
// не больше значения, — всё, что выше 3,0, он просто обрезает: «3,5» в настройках ничего не даёт (замер 27.10.2026).
// Что можно: передать системе ещё одну кривую — последнюю, умноженную на R на ВСЕХ скоростях, с номером 3,5 — и поставить
// скорость 3,5. Тогда курсор при том же движении руки проходит в R раз больше.
//
// Здесь только числа и правила; обращений к системе нет (они в `MonitorMac/Pointer/`).
//
// Почему умножение точное. Кривая по исходнику Apple (IOHIDAccelerationAlgorithm.cpp, `IOHIDParametricAcceleration`) состоит из
// трёх участков, и каждый умножается на R ровно, если усиления умножить так: линейное на R, параболическое на √R, кубическое
// на ∛R, четвёртой степени на ⁴√R.
//   1) до `TangentSpeedLinear`:  f₁(x) = L·x + (P·x)² + (C·x)³ + (Q·x)⁴ — каждое слагаемое растёт ровно в R раз;
//   2) касательная к f₁ — её наклон и значение в точке касания тоже вырастают в R раз, значит и прямая;
//   3) после `TangentSpeedParabolicRoot`:  f₃(x) = √(m₁·x + b₁), где m₁ = 2·y·m₀ и b₁ = y² − m₁·x₀ вырастают в R² раз — корень в R.
// Сами точки касания (`HIDAccelTangentSpeed…`) не меняются.
// ═══════════════════════════════════════════════════════════════════════════════

/// Выбор владельца: включена ли ступень над максимумом и насколько она круче.
public struct PointerSpeedSetting: Sendable, Equatable, Codable {
    /// Шаг и пределы ползунка, процентов; по умолчанию — полтора деления сверх максимума (так хотел владелец 27.10.2026).
    public static let step = 5
    public static let range = 5...100
    public static let standard = 45

    public var enabled: Bool
    /// На сколько процентов дальше проходит курсор, чем на максимуме macOS (при том же движении руки).
    public var percent: Int

    public init(enabled: Bool = false, percent: Int = PointerSpeedSetting.standard) {
        self.enabled = enabled
        self.percent = Self.clamped(percent)
    }

    /// Проценты приводятся к шагу и пределам: файл настроек могли править руками.
    public static func clamped(_ value: Int) -> Int {
        let bounded = min(max(value, range.lowerBound), range.upperBound)
        return Int((Double(bounded) / Double(step)).rounded()) * step
    }

    /// Во сколько раз курсор проходит больше, чем на максимуме macOS: 45 % — в 1,45 раза.
    public var multiplier: Double { 1 + Double(Self.clamped(percent)) / 100 }

    private enum CodingKeys: String, CodingKey { case enabled, percent }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
            percent: try values.decodeIfPresent(Int.self, forKey: .percent) ?? Self.standard
        )
    }
}

/// Что сейчас со ступенью в системе — для строки в «Настройках».
public enum PointerSpeedState: Sendable, Equatable {
    /// Выключено, системе PANO ничего не должна.
    case off
    /// Выключено, но прежняя отдельная фоновая программа «10 из 9» ещё стоит и даёт ту же ступень: при включении PANO её заменит.
    case legacyHelperRunning
    /// Ступень включена и стоит в системе.
    case active
    /// Включено, но ползунок скорости в «Системных настройках» ниже максимума — прибавки нет (ниже максимума система сама хозяйка).
    case needsMaximum
    /// Не вышло; текст — для владельца.
    case failed(String)
}

/// Числа кривых ускорения в формате системы (дробные значения 16.16 как целые). Здесь нет вызовов системы.
public enum PointerAccelerationCurve {
    public typealias Curve = [String: Int]

    public static let indexKey = "HIDAccelIndex"
    static let tangentLinearKey = "HIDAccelTangentSpeedLinear"
    static let tangentRootKey = "HIDAccelTangentSpeedParabolicRoot"
    /// Усиления по степеням скорости: линейное, параболическое, кубическое, четвёртой степени (последнего у кривых трекпада нет).
    public static let gainKeys = ["HIDAccelGainLinear", "HIDAccelGainParabolic", "HIDAccelGainCubic", "HIDAccelGainQuartic"]

    /// Последняя штатная кривая — деление 9 из 9.
    public static let systemMaximum = 3.0
    /// Номер добавленной кривой и значение скорости, которое её выбирает.
    public static let boostedValue = 3.5

    static func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }

    /// Штатные кривые плюс одна кривая в `multiplier` раз круче последней. `nil` — штатные кривые не те, что ожидаются (другой
    /// Mac, другая версия macOS): тогда ничего не передаём, чтобы не сломать курсор.
    public static func boosted(_ stock: [Curve], multiplier: Double) -> [Curve]? {
        guard multiplier.isFinite, (1.0...2.0).contains(multiplier),
              stock.count >= 2, stock.allSatisfy({ $0[indexKey] != nil }),
              let top = stock.last, top[indexKey] == fixed(systemMaximum),
              // Фильтр выбирает «последнюю кривую с номером не больше значения» по порядку в списке: список обязан расти.
              zip(stock, stock.dropFirst()).allSatisfy({ ($0[indexKey] ?? 0) < ($1[indexKey] ?? 0) }),
              gainKeys.prefix(3).allSatisfy({ top[$0] != nil }),
              // Без касательной по многочлену, но с корнем (`TangentSpeedLinear` = 0, `TangentSpeedParabolicRoot` ≠ 0) Apple строит корень
              // другой формулой, и умножение на R перестаёт быть точным; у настоящих кривых трекпада такого нет.
              !((top[tangentLinearKey] ?? 0) == 0 && (top[tangentRootKey] ?? 0) != 0) else { return nil }
        var extra = top
        extra[indexKey] = fixed(boostedValue)
        for (power, key) in gainKeys.enumerated() {
            guard let gain = top[key] else { continue }
            let scaled = (Double(gain) * pow(multiplier, 1 / Double(power + 1))).rounded()
            guard scaled.isFinite, (0...Double(Int32.max)).contains(scaled) else { return nil }
            extra[key] = Int(scaled)
        }
        return stock + [extra]
    }

    /// Похожи ли эти кривые на ступень «над максимумом» (штатные + одна с номером 3,5 после штатной 3,0). Нужно, чтобы узнать
    /// ступень, оставшуюся от прежнего запуска или от прежней фоновой программы, даже если сила у неё другая. По двум номерам узнаётся
    /// не всё: чужой список той же формы тоже подошёл бы — поэтому там, где штатные известны, спрашивайте `isBoost(_:over:)`.
    public static func looksBoosted(_ curves: [Curve]) -> Bool {
        guard curves.count >= 2, let last = curves.last?[indexKey], let before = curves[curves.count - 2][indexKey] else { return false }
        return last == fixed(boostedValue) && before == fixed(systemMaximum)
    }

    /// Ступень ли это: форма та же, и все кривые под последней — именно штатные (`stock`). Штатные неизвестны (нет трекпада Apple
    /// в реестре) — решает одна форма. Так PANO не примет за свою и не сотрёт чужой список, который лишь похож на её.
    public static func isBoost(_ curves: [Curve], over stock: [Curve]?) -> Bool {
        guard looksBoosted(curves) else { return false }
        guard let stock else { return true }
        return Array(curves.dropLast()) == stock
    }
}
