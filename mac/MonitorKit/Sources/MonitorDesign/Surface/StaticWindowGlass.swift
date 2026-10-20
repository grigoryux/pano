import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Стекло окна на листе состояний. В программе фон окна — размытие того, что под окном, а сверху подложка окна с плотностью
// из настройки «Стекло окна» (`WindowGlass` в окне программы, как в DeskOS). `ImageRenderer` не видит, что под окном,
// поэтому на листе — та же формула плотности поверх ровного «рабочего стола» (`SnapshotBackdrop`).
// ═══════════════════════════════════════════════════════════════════════════════

public enum WindowGlassRule {
    /// По умолчанию — как в DeskOS.
    public static let standard: Double = 0.55

    /// Насколько плотная подложка окна лежит поверх размытия: 1 − прозрачность, но не плотнее 92 % — даже самое плотное стекло
    /// чуть пропускает рабочий стол (сплошным окно становится только с «Уменьшить прозрачность»).
    public static func overlayOpacity(amount: Double, reduceTransparency: Bool) -> Double {
        reduceTransparency ? 1 : (1 - clamped(amount)) * 0.92
    }

    /// Пределы 0…1; не число — значение по умолчанию.
    public static func clamped(_ amount: Double) -> Double {
        guard amount.isFinite else { return standard }
        return min(max(amount, 0), 1)
    }
}

/// Имитация стекла окна для листа: «рабочий стол», чуть подсвеченный размытием, и подложка окна поверх.
public struct StaticWindowGlass: View {
    private let amount: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(amount: Double) {
        self.amount = amount
    }

    public var body: some View {
        let dark = scheme == .dark
        ZStack {
            SnapshotBackdrop.color(scheme)
            // Размытие под окном светлее и мягче самих обоев.
            Rectangle().fill(dark ? Color.white.opacity(0.05) : Color.white.opacity(0.22))
            Rectangle()
                .fill(dark ? Color(hex: 0x1E1E1E) : Color(hex: 0xECECEC))
                .opacity(WindowGlassRule.overlayOpacity(amount: amount, reduceTransparency: reduceTransparency))
        }
    }
}
