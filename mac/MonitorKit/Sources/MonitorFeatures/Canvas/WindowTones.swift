import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Цвета окна на макете: тело — графит (в светлой теме — белое), как у настоящих окон macOS, а цвет программы живёт в строке заголовка. Так
// окно узнаётся по цвету, а развёрнутые во весь экран окна не превращают макет в пёстрые заплаты.
//
// Цвет считается по восприятию (OKLCH), а не по RGB: при одинаковой светлоте жёлтое, синее и красное окно для глаза одинаково светлые.
// В HSB тёмно-жёлтое выходило оливковым, а тёмно-красное — бурым и ярче соседей. Сравнение на снимках — 24.12.2026.
// ═══════════════════════════════════════════════════════════════════════════════

/// Цвет, заданный так, как его видит глаз: светлота 0…1, насыщенность (0 — серый, 0,2 — сочный), оттенок в градусах.
struct PerceivedColor: Equatable {
    var lightness: Double
    var chroma: Double
    var hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    /// Красный, зелёный, синий от 0 до 1 (sRGB).
    init(red: Double, green: Double, blue: Double) {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(red), linear(green), linear(blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        chroma = (x * x + y * y).squareRoot()
        let degrees = atan2(y, x) * 180 / .pi
        hue = degrees < 0 ? degrees + 360 : degrees
    }

    var rgb: (red: Double, green: Double, blue: Double) {
        let angle = hue * .pi / 180
        let x = chroma * cos(angle)
        let y = chroma * sin(angle)
        let l = pow(lightness + 0.3963377774 * x + 0.2158037573 * y, 3)
        let m = pow(lightness - 0.1055613458 * x - 0.0638541728 * y, 3)
        let s = pow(lightness - 0.0894841775 * x - 1.2914855480 * y, 3)
        func gamma(_ value: Double) -> Double {
            let encoded = value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
            return min(max(encoded, 0), 1)
        }
        return (
            gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }

    var color: Color {
        let rgb = rgb
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// Цвета окна на макете.
enum WindowTones {
    static func body(_ tint: IconTint?) -> Tone {
        Tone(light: bodyShade(tint, dark: false).color, dark: bodyShade(tint, dark: true).color)
    }

    static func title(_ tint: IconTint?) -> Tone {
        Tone(light: titleShade(tint, dark: false).color, dark: titleShade(tint, dark: true).color)
    }

    /// Тело. В темноте холодным программам достаётся чуть их оттенка, тёплым — почти ничего: на графите он выходит бурым.
    static func bodyShade(_ tint: IconTint?, dark: Bool) -> PerceivedColor {
        let warm = tint.map { warmth(hue($0)) } ?? 0
        return dark ? shade(tint, lightness: 0.275, chroma: 0.009 * (1 - 0.8 * warm)) : shade(tint, lightness: 0.985, chroma: 0.005)
    }

    /// Строка заголовка. Тёплое (красный, оранжевый, жёлтый) — чуть светлее холодного: тёмно-оранжевое глаз читает коричневым.
    static func titleShade(_ tint: IconTint?, dark: Bool) -> PerceivedColor {
        let warm = tint.map { warmth(hue($0)) } ?? 0
        return dark
            ? shade(tint, lightness: 0.47 + 0.08 * warm, chroma: 0.095 + 0.010 * warm)
            : shade(tint, lightness: 0.86 + 0.025 * warm, chroma: 0.075)
    }

    /// Насколько оттенок тёплый: 1 — от красного до янтарного (10…90° круга восприятия), 0 — зелёные, синие и лиловые.
    static func warmth(_ hue: Double) -> Double {
        let distance = min(abs(hue - 50), 360 - abs(hue - 50))
        return max(0, min(1, (70 - distance) / 30))
    }

    /// Оттенок программы нужной светлоты. Программа без цвета (чёрно-белый значок) — нейтральная, чуть холодная, как окна macOS.
    static func shade(_ tint: IconTint?, lightness: Double, chroma: Double) -> PerceivedColor {
        guard let tint else { return PerceivedColor(lightness: lightness, chroma: 0.006, hue: 264) }
        // Бледный значок — и окно бледное: сочной строки заголовка у пастельной программы быть не должно.
        return PerceivedColor(lightness: lightness, chroma: chroma * min(1, tint.saturation / 0.45), hue: hue(tint))
    }

    /// Оттенок значка на круге восприятия. Жёлтое в темноте становится оливковым, поэтому уводится к янтарному.
    static func hue(_ tint: IconTint) -> Double {
        let pure = NSColor(hue: tint.hue, saturation: 0.8, brightness: 0.9, alpha: 1)
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        (pure.usingColorSpace(.sRGB) ?? pure).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let hue = PerceivedColor(red: red, green: green, blue: blue).hue
        return hue > 78 && hue < 125 ? max(hue - 22, 68) : hue
    }

    static let edge = Tone(light: Color.black.opacity(0.16), dark: Color.white.opacity(0.16))
    /// Короткая тень: окно приподнято над экраном, но не размыто по нему полосой.
    static let shadow = Color.black.opacity(0.30)
    // Жёлтый — чуть приглушённый: чистый системный (0xFEBC2E) проверка листов приняла бы за «запрещающий знак».
    static let lights: [UInt32] = [0xFF5F57, 0xF5BF4F, 0x28C840]
    static let lightOff = Tone(light: Color.black.opacity(0.16), dark: Color.white.opacity(0.24))
}
