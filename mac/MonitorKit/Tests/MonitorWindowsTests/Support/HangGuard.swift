import Foundation
import Testing

// Потолок ожидания набора тестов — защита от зависания, а не мера скорости (правило проекта: тест без потолка держит общий замок
// гейта). На своём Маке — как задано. На машинах GitHub (`CI=true`) — втрое больше: там 3 ядра против 12 и наборы так же делят
// главный поток, поэтому тест, которому одному нужно 5 с, в общем прогоне шёл 25 с здесь и 65 с там и падал по минутному потолку,
// не зависнув (замер 08.12.2026). Файл одинаковый во всех тестовых целях: общей цели для тестов у пакета нет.

extension TimeLimitTrait.Duration {
    /// Минута; на GitHub — три.
    static var hangGuard: Self { hangGuard(minutes: 1) }

    /// `minutes`; на GitHub — втрое больше.
    static func hangGuard(minutes: Int) -> Self {
        .minutes(ProcessInfo.processInfo.environment["CI"] == "true" ? minutes * 3 : minutes)
    }
}
