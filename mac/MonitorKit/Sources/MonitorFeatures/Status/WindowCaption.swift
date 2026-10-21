import Foundation

extension WindowCounts {
    /// Подпись про окна, которых программа сейчас не видит: «Ещё 20 окон свёрнуты или на других столах» (видимые и так нарисованы на
    /// столе). Когда видно всё, объяснять нечего — «Видно все 9 окон». Нет сведений об окнах — подписи нет.
    var caption: String? {
        guard known > 0 else { return nil }
        if seen >= known {
            return known == 1 ? "Видно 1 окно" : "Видно все \(RussianText.windows(known))"
        }
        let rest = known - seen
        if rest == 1 { return "Ещё 1 окно свёрнуто или на другом столе" }
        let verb = RussianText.plural(rest, one: "свёрнуто", few: "свёрнуты", many: "свёрнуты")
        return "Ещё \(RussianText.windows(rest)) \(verb) или на других столах"
    }
}
