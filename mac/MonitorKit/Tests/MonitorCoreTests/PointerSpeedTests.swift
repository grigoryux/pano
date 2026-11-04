import Foundation
import Testing
@testable import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума: числа. Образец штатных кривых — настоящий, снят с трекпада этого Mac (реестр, `HIDAccelCurves`,
// 29.10.2026). Формула Apple (`IOHIDParametricAcceleration` из открытого IOHIDFamily) повторена здесь как есть: тест не верит на слово, что
// «ступень ровно в R раз круче», а считает выход кривой на разных скоростях — по всем трём участкам.
// ═══════════════════════════════════════════════════════════════════════════════

typealias Curve = PointerAccelerationCurve.Curve

enum PointerFixtures {
    private static func curve(_ index: Int, _ linear: Int, tangentLinear: Int, tangentRoot: Int, parabolic: Int? = nil, cubic: Int? = nil) -> Curve {
        var result: Curve = [
            "HIDAccelIndex": index, "HIDAccelGainLinear": linear,
            "HIDAccelTangentSpeedLinear": tangentLinear, "HIDAccelTangentSpeedParabolicRoot": tangentRoot,
        ]
        if let parabolic { result["HIDAccelGainParabolic"] = parabolic }
        if let cubic { result["HIDAccelGainCubic"] = cubic }
        return result
    }

    /// Десять штатных кривых трекпада: номера 0 … 3,0 (деления ползунка 0 … 9).
    static let stock: [Curve] = [
        curve(0, 65536, tangentLinear: 484966, tangentRoot: 1376256),
        curve(8192, 64881, tangentLinear: 478413, tangentRoot: 1310720, parabolic: 32768, cubic: 5243),
        curve(32768, 64225, tangentLinear: 471859, tangentRoot: 1245184, parabolic: 43254, cubic: 6554),
        curve(45056, 62915, tangentLinear: 465306, tangentRoot: 1179648, parabolic: 54395, cubic: 7864),
        curve(57344, 61604, tangentLinear: 458752, tangentRoot: 1114112, parabolic: 65536, cubic: 9830),
        curve(65536, 60293, tangentLinear: 458752, tangentRoot: 1048576, parabolic: 75366, cubic: 11796),
        curve(98304, 58327, tangentLinear: 458752, tangentRoot: 983040, parabolic: 85197, cubic: 13763),
        curve(131072, 56361, tangentLinear: 458752, tangentRoot: 917504, parabolic: 95027, cubic: 15729),
        curve(163840, 54395, tangentLinear: 458752, tangentRoot: 851968, parabolic: 108790, cubic: 18350),
        curve(196608, 65536, tangentLinear: 458752, tangentRoot: 786432, parabolic: 123208, cubic: 23593),
    ]

    /// Выход кривой при скорости `v` — как считает `IOHIDParametricAcceleration::multiplier` (до множителя курсора), со всеми
    /// тремя случаями построения Apple: многочлен + касательная + корень, многочлен + касательная, один многочлен, и «корень без
    /// касательной» (`TangentSpeedLinear` = 0, `TangentSpeedParabolicRoot` ≠ 0).
    static func output(_ curve: Curve, at v: Double) -> Double {
        func gain(_ key: String) -> Double { Double(curve[key] ?? 0) / 65536 }
        let linear = gain("HIDAccelGainLinear"), parabolic = gain("HIDAccelGainParabolic")
        let cubic = gain("HIDAccelGainCubic"), quartic = gain("HIDAccelGainQuartic")
        let t1 = gain("HIDAccelTangentSpeedLinear"), t2 = gain("HIDAccelTangentSpeedParabolicRoot")
        func f1(_ x: Double) -> Double { linear * x + pow(parabolic * x, 2) + pow(cubic * x, 3) + pow(quartic * x, 4) }
        func slope(_ x: Double) -> Double { linear + 2 * x * pow(parabolic, 2) + 3 * pow(x, 2) * pow(cubic, 3) + 4 * pow(x, 3) * pow(quartic, 4) }
        if t1 != 0 {
            let m0 = slope(t1)
            let b0 = f1(t1) - m0 * t1
            if v <= t1 { return f1(v) }
            if t2 == 0 || v <= t2 { return m0 * v + b0 }
            let y1 = m0 * t2 + b0
            let m1 = 2 * y1 * m0
            let b1 = pow(y1, 2) - m1 * t2
            return (m1 * v + b1).squareRoot()
        }
        if t2 == 0 { return f1(v) }
        if v <= t2 { return f1(v) }
        let m1 = slope(t2)
        return (m1 * v + pow(f1(t2), 2) - m1 * t2).squareRoot()
    }
}

@Suite("Скорость курсора: выбор владельца")
struct PointerSpeedSettingTests {
    @Test("По умолчанию выключено, прибавка 45 % — полтора деления сверх максимума")
    func defaults() {
        let setting = PointerSpeedSetting()
        #expect(!setting.enabled && setting.percent == 45)
        #expect(PointerSpeedSetting.standard == 45 && PointerSpeedSetting.step == 5 && PointerSpeedSetting.range == 5...100)
        #expect(abs(setting.multiplier - 1.45) < 1e-12)
    }

    @Test("Проценты приводятся к шагу 5 и пределам 5…100; огромные и отрицательные — к краям")
    func clamping() {
        #expect(PointerSpeedSetting.clamped(0) == 5)
        #expect(PointerSpeedSetting.clamped(-400) == 5)
        #expect(PointerSpeedSetting.clamped(7) == 5)
        #expect(PointerSpeedSetting.clamped(8) == 10)
        #expect(PointerSpeedSetting.clamped(47) == 45)
        #expect(PointerSpeedSetting.clamped(48) == 50)
        #expect(PointerSpeedSetting.clamped(100) == 100)
        #expect(PointerSpeedSetting.clamped(1_000_000) == 100)
        #expect(PointerSpeedSetting(percent: 33).percent == 35, "и при создании")
    }

    @Test("В файл настроек пишется и читается; нет полей — выключено и 45; руками поставили 500 — 100")
    func codable() throws {
        let setting = PointerSpeedSetting(enabled: true, percent: 80)
        let data = try JSONEncoder().encode(setting)
        #expect(try JSONDecoder().decode(PointerSpeedSetting.self, from: data) == setting)

        let empty = try JSONDecoder().decode(PointerSpeedSetting.self, from: Data("{}".utf8))
        #expect(empty == PointerSpeedSetting(enabled: false, percent: 45), "файл без полей — значения по умолчанию")

        let edited = try JSONDecoder().decode(PointerSpeedSetting.self, from: Data(#"{"enabled": true, "percent": 500}"#.utf8))
        #expect(edited.enabled && edited.percent == 100)
        let low = try JSONDecoder().decode(PointerSpeedSetting.self, from: Data(#"{"percent": 1}"#.utf8))
        #expect(low.percent == 5 && !low.enabled)
    }
}

@Suite("Скорость курсора: кривая над максимумом")
struct PointerAccelerationCurveTests {
    let stock = PointerFixtures.stock
    let index = PointerAccelerationCurve.indexKey

    @Test("Из десяти штатных кривых получается одиннадцать: прежние на месте, новая — номер 3,5 и усиления в нужное число раз")
    func structure() throws {
        let curves = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.45))
        #expect(curves.count == 11)
        #expect(Array(curves.prefix(10)) == stock, "штатные кривые не тронуты")
        let extra = try #require(curves.last)
        #expect(extra[index] == 229_376, "номер 3,5 в формате 16.16")
        #expect(extra["HIDAccelGainLinear"] == 95_027, "65536 × 1,45")
        #expect(extra["HIDAccelGainParabolic"] == 148_362, "123208 × √1,45")
        #expect(extra["HIDAccelGainCubic"] == 26_704, "23593 × ∛1,45")
        #expect(extra["HIDAccelTangentSpeedLinear"] == 458_752 && extra["HIDAccelTangentSpeedParabolicRoot"] == 786_432, "точки касания те же")
        #expect(extra["HIDAccelGainQuartic"] == nil, "у штатной четвёртой степени нет — у новой тоже")
    }

    @Test("Ровно одно деление (×1,28) и два предела: ×1 (та же кривая под новым номером) и ×2")
    func strengths() throws {
        let one = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.28)?.last)
        #expect(one["HIDAccelGainLinear"] == 83_886 && one["HIDAccelGainParabolic"] == 139_394 && one["HIDAccelGainCubic"] == 25_617)
        let same = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.0)?.last)
        var top = try #require(stock.last)
        top[index] = 229_376
        #expect(same == top, "×1 — копия последней кривой с новым номером")
        let twice = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 2.0)?.last)
        #expect(twice["HIDAccelGainLinear"] == 131_072 && twice["HIDAccelGainParabolic"] == 174_242 && twice["HIDAccelGainCubic"] == 29_725)
    }

    @Test("Выход новой кривой в R раз больше штатной на ЛЮБОЙ скорости — по всем трём участкам формулы Apple (многочлен, касательная, корень)")
    func outputGrowsExactlyByR() throws {
        let top = try #require(stock.last)
        for multiplier in [1.05, 1.28, 1.45, 1.64, 2.0] {
            let extra = try #require(PointerAccelerationCurve.boosted(stock, multiplier: multiplier)?.last)
            // 7 — конец многочлена (TangentSpeedLinear), 12 — начало корня (TangentSpeedParabolicRoot).
            for speed in [0.05, 0.5, 1, 3, 6.9, 7, 7.1, 10, 11.9, 12, 12.1, 30, 100, 400] {
                let ratio = PointerFixtures.output(extra, at: speed) / PointerFixtures.output(top, at: speed)
                #expect(abs(ratio - multiplier) < 2e-5 * multiplier, "×\(multiplier) на скорости \(speed): получилось ×\(ratio)")
            }
        }
    }

    @Test("Нестандартные штатные кривые отвергаются: ничего не передаём, чтобы не сломать курсор")
    func rejectsUnexpectedStock() {
        func rejected(_ stock: [Curve], _ multiplier: Double = 1.45) -> Bool { PointerAccelerationCurve.boosted(stock, multiplier: multiplier) == nil }
        #expect(rejected([]))
        #expect(rejected([PointerFixtures.stock.last!]), "одной кривой мало")
        #expect(rejected(Array(PointerFixtures.stock.dropLast())), "верхняя штатная не 3,0")
        #expect(rejected(PointerFixtures.stock.reversed()), "по убыванию: фильтр выбирает «последнюю не больше значения» по порядку")
        var shuffled = PointerFixtures.stock
        shuffled.swapAt(2, 3)
        #expect(rejected(shuffled))
        var noGain = PointerFixtures.stock
        noGain[9]["HIDAccelGainCubic"] = nil
        #expect(rejected(noGain), "у верхней нет усиления, из которого считать")
        var noIndex = PointerFixtures.stock
        noIndex[4]["HIDAccelIndex"] = nil
        #expect(rejected(noIndex))
        var duplicate = PointerFixtures.stock
        duplicate[8]["HIDAccelIndex"] = 196_608
        #expect(rejected(duplicate), "номера не растут строго")
    }

    @Test("Кривая, у которой корень идёт без касательной по многочлену (Apple строит его другой формулой), отвергается: там множитель не точный")
    func rejectsNonHomogeneousBranch() throws {
        var odd = PointerFixtures.stock
        odd[9]["HIDAccelTangentSpeedLinear"] = 0
        #expect(PointerAccelerationCurve.boosted(odd, multiplier: 1.45) == nil, "T1 = 0, корень есть")
        // Почему отвергаем: если бы такую кривую умножили так же, выход рос бы в разное число раз на разных скоростях.
        var hypothetical = odd[9]
        for (power, key) in PointerAccelerationCurve.gainKeys.enumerated() {
            if let gain = hypothetical[key] { hypothetical[key] = Int((Double(gain) * pow(1.45, 1 / Double(power + 1))).rounded()) }
        }
        let near = PointerFixtures.output(hypothetical, at: 5) / PointerFixtures.output(odd[9], at: 5)
        let far = PointerFixtures.output(hypothetical, at: 400) / PointerFixtures.output(odd[9], at: 400)
        #expect(abs(near - far) > 0.01, "×\(near) у медленных и ×\(far) у быстрых движений — не «ровно в R раз»")
        var onlyPolynomial = PointerFixtures.stock
        onlyPolynomial[9]["HIDAccelTangentSpeedLinear"] = 0
        onlyPolynomial[9]["HIDAccelTangentSpeedParabolicRoot"] = 0
        let polynomial = try #require(PointerAccelerationCurve.boosted(onlyPolynomial, multiplier: 1.45)?.last, "один многочлен — однородный, годится")
        for speed in [0.5, 3, 30] {
            let ratio = PointerFixtures.output(polynomial, at: speed) / PointerFixtures.output(onlyPolynomial[9], at: speed)
            #expect(abs(ratio - 1.45) < 1e-4, "×\(ratio) на скорости \(speed)")
        }
        var noRoot = PointerFixtures.stock
        noRoot[9]["HIDAccelTangentSpeedParabolicRoot"] = 0
        #expect(PointerAccelerationCurve.boosted(noRoot, multiplier: 1.45) != nil, "многочлен и касательная — однородны")
    }

    @Test("Сила вне 1…2 и не число отвергается")
    func rejectsBadMultiplier() {
        for bad in [0.99, 0.0, -1.0, 2.01, 100.0, .nan, .infinity, -.infinity] {
            #expect(PointerAccelerationCurve.boosted(stock, multiplier: bad) == nil, "\(bad)")
        }
    }

    @Test("Усиление, которое не влезет в формат системы, отвергается, а не обрезается молча")
    func rejectsOverflow() {
        var huge = PointerFixtures.stock
        huge[9]["HIDAccelGainLinear"] = Int(Int32.max)
        #expect(PointerAccelerationCurve.boosted(huge, multiplier: 1.5) == nil)
    }

    @Test("Ступень узнаётся: штатные кривые плюс одна с номером 3,5 после штатной 3,0 — любой силы; всё остальное нет")
    func recognition() throws {
        for multiplier in [1.05, 1.28, 1.45, 2.0] {
            #expect(PointerAccelerationCurve.looksBoosted(try #require(PointerAccelerationCurve.boosted(stock, multiplier: multiplier))))
        }
        #expect(!PointerAccelerationCurve.looksBoosted([]))
        #expect(!PointerAccelerationCurve.looksBoosted(stock), "штатные — не ступень")
        #expect(!PointerAccelerationCurve.looksBoosted([stock.last!]), "одна кривая")
        var higher = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.45))
        higher[10][index] = 262_144
        #expect(!PointerAccelerationCurve.looksBoosted(higher), "номер 4,0 — чужая кривая")
        var gap = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.45))
        gap.remove(at: 9)
        #expect(!PointerAccelerationCurve.looksBoosted(gap), "перед 3,5 нет штатной 3,0")
        #expect(!PointerAccelerationCurve.looksBoosted([["HIDAccelGainLinear": 1], ["HIDAccelGainLinear": 2]]), "без номеров")
    }

    @Test("Строже: ступень — это ИМЕННО штатные кривые плюс одна; чужой список той же формы (…, 3,0, 3,5) не узнаётся, если штатные известны")
    func strictRecognition() throws {
        let ours = try #require(PointerAccelerationCurve.boosted(stock, multiplier: 1.45))
        #expect(PointerAccelerationCurve.isBoost(ours, over: stock))
        #expect(PointerAccelerationCurve.isBoost(ours, over: nil), "штатные неизвестны — решает форма")
        #expect(!PointerAccelerationCurve.isBoost(stock, over: stock) && !PointerAccelerationCurve.isBoost([], over: stock))

        var foreign = ours
        foreign[3]["HIDAccelGainLinear"] = 12_345
        #expect(PointerAccelerationCurve.looksBoosted(foreign), "по форме — та же")
        #expect(!PointerAccelerationCurve.isBoost(foreign, over: stock), "но штатные под ней не те — чужой список")
        var shorter = ours
        shorter.remove(at: 0)
        #expect(!PointerAccelerationCurve.isBoost(shorter, over: stock))
    }
}
