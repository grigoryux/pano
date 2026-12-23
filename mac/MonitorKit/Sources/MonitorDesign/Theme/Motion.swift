import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Движение. Всё со смыслом и коротко. Бесконечных анимаций нет. При «Уменьшить движение» переходы мгновенные.
// По мотивам `LimitsDesign/Theme/Motion.swift` (DeskOS, коммит 0e5337c).
// ═══════════════════════════════════════════════════════════════════════════════

public enum Motion {
    /// Появление элементов, смена состояния.
    public static let appear = Animation.smooth(duration: 0.5)
    /// Числа перекатываются.
    public static let number = Animation.snappy(duration: 0.45)
    /// Наведение.
    public static let hover = Animation.easeOut(duration: 0.18)
    /// Нажатие кнопки: короткий отклик.
    public static let press = Animation.easeOut(duration: 0.12)
    /// Переключатель и посадка перетаскиваемого окна: упругая пружина без раскачки.
    public static let spring = Animation.spring(response: 0.32, dampingFraction: 0.82)
    /// Окно или монитор едет на новое место макета, обводка — к другому профилю: пружина чуть перелетает и садится — видно, что предмет
    /// приехал, а не возник.
    public static let glide = Animation.spring(duration: 0.55, bounce: 0.16)
    /// Одна картинка сменяет другую на том же месте: другой рабочий стол на мониторе макета, открытое и закрытое окно.
    public static let swap = Animation.smooth(duration: 0.3)
    /// Снимок стола летит в карточку профиля: трогается мягко, у карточки тормозит.
    public static let flight = Animation.timingCurve(0.42, 0, 0.16, 1, duration: 0.75)

    /// Несколько окон едут одно за другим: каждое следующее трогается чуть позже, но длинный ряд не растягивается.
    public static func glide(after order: Int) -> Animation {
        order > 0 ? glide.delay(Double(min(order, 8)) * 0.045) : glide
    }
}

public extension EnvironmentValues {
    /// Живые анимации. Снимки ставят `false`: один неподвижный кадр.
    @Entry var liveAnimations: Bool = true
    /// Вид рисуется в PNG (`ImageRenderer`): стекло рисуется имитацией, AppKit-элементы не ставятся.
    @Entry var staticRender: Bool = false
    /// Снимок настоящего окна в PNG: всё настоящее, кроме стекла, — его на такой снимок не попадает, и вместо него рисованный двойник.
    @Entry var drawnGlass: Bool = false
    /// Картинка для страницы проекта: переключатель и ползунок тоже двойники — у окна тестов, которое не бывает действующим, системные серые.
    @Entry var drawnControls: Bool = false
}

public extension View {
    /// Анимация перехода, уважающая «Уменьшить движение».
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(ReducedMotionAnimation(animation: animation, value: value))
    }
}

private struct ReducedMotionAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
