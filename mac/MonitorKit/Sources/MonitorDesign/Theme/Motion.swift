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
}

public extension EnvironmentValues {
    /// Живые анимации. Снимки ставят `false`: один неподвижный кадр.
    @Entry var liveAnimations: Bool = true
    /// Вид рисуется в PNG (`ImageRenderer`): стекло рисуется имитацией, AppKit-элементы не ставятся.
    @Entry var staticRender: Bool = false
    /// Снимок настоящего окна в PNG: всё настоящее, кроме стекла, — его на такой снимок не попадает, и вместо него рисованный двойник.
    @Entry var drawnGlass: Bool = false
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
