import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Строка состояния блока «Профили» (решение владельца 09.11.2026): какой профиль включён и что с ним сейчас — «Включён «Работа» · всё
// на месте». Чистая функция от общего состояния, числа сдвинутых окон и того, идёт ли возврат по нажатию.
//
// Вопросы системы — доступ к окнам, ожидание мониторов, сбои, DisplayLink, «не узнан», «подключён дважды» — говорит полоса над блоком
// (`SystemBanner`): строка их не повторяет и в такие минуты называет только профиль.
// ═══════════════════════════════════════════════════════════════════════════════

public struct ProfileStatusLine: Sendable, Equatable {
    /// «Включён «Работа» · всё на месте»; профилей нет — «У этих мониторов пока нет профилей».
    public var text: String
    /// Цвет точки: зелёный — всё на месте, оранжевый — что-то не на месте, синий — возвращаю, серый — профилей нет или говорит полоса.
    public var tone: StatusTone
    /// Что-то не на месте, и «Вернуть» это поправит: «Вернуть» — главная (синяя) кнопка блока.
    public var wantsReturn: Bool

    public init(text: String, tone: StatusTone, wantsReturn: Bool = false) {
        self.text = text
        self.tone = tone
        self.wantsReturn = wantsReturn
    }

    /// Профилей у этих мониторов нет.
    public static let noProfiles = ProfileStatusLine(text: "У этих мониторов пока нет профилей", tone: .neutral)

    /// - Parameters:
    ///   - profile: имя выбранного профиля; `nil` — профилей у этих мониторов нет.
    ///   - misplacedWindows: окна открытых столов не на своих местах (оранжевые рамки на схеме, `DesksSnapshot.misplacedOnOpenDesktops`).
    ///   - returning: идёт возврат по нажатию («Вернуть», нажатие на карточку) — слой может ещё не сказать «возвращаю».
    public static func make(status: RestoreStatus, profile: String?, misplacedWindows: Int = 0, returning: Bool = false) -> ProfileStatusLine {
        guard let profile else { return noProfiles }
        let head = "Включён «\(profile)»"
        func line(_ state: String, _ tone: StatusTone, wantsReturn: Bool = false) -> ProfileStatusLine {
            ProfileStatusLine(text: "\(head) · \(state)", tone: tone, wantsReturn: wantsReturn)
        }
        if returning { return line("возвращаю…", .progress) }
        switch status {
        case .restoring:
            return line("возвращаю…", .progress)
        case .partial(let placed, let total, _):
            let state = placed > 0 ? "вернула \(RussianText.windows(placed)) из \(total)" : "окна не вернулись"
            return line(state, .attention, wantsReturn: true)
        case .layoutDiffers:
            return line("мониторы стоят не так", .attention, wantsReturn: true)
        case .idle, .paused, .applied:
            guard misplacedWindows > 0 else { return line("всё на месте", .good) }
            return line("\(RussianText.windows(misplacedWindows)) не на месте", .attention, wantsReturn: true)
        case .needsPermission, .settling, .assembling, .incompleteSet, .noProfile, .failed:
            // Говорит полоса вопроса над блоком (или, у «не запомнено», сам блок): строка называет только профиль.
            return ProfileStatusLine(text: head, tone: .neutral)
        }
    }
}
