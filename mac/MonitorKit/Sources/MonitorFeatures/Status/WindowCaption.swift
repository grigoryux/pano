import Foundation

extension WindowCounts {
    /// Подпись над кнопками окон: сколько окон видно программе. Accessibility показывает не все — остальные на других столах,
    /// свёрнуты или служебные; а когда видно всё, объяснять нечего: «Видно 9 из 9: остальные на других столах…» было бы глупостью.
    /// Нет сведений об окнах — подписи нет.
    var caption: String? {
        guard known > 0 else { return nil }
        if seen >= known {
            return known == 1 ? "Видно 1 окно" : "Видно все \(RussianText.windows(known))"
        }
        return "Видно \(seen) из \(known): остальные на других столах, свёрнуты или служебные"
    }
}
