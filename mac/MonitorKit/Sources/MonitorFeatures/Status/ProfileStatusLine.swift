import Foundation
import MonitorDesign

// ═══════════════════════════════════════════════════════════════════════════════
// Что с выбранным профилем — крупной строкой наверху страницы: «Всё на месте», «2 окна не на месте», «Вернула 4 окна из 9», а под ней —
// какой профиль и когда вернула. Чистая функция от общего состояния, числа сдвинутых окон и того, идёт ли возврат по нажатию.
//
// Вопросы системы — доступ к окнам, ожидание мониторов, сбои, DisplayLink, «не узнан», «подключён дважды» — стоят на том же месте вместо
// неё (`DeskHeadline`): в такие минуты о профиле сказать нечего.
// ═══════════════════════════════════════════════════════════════════════════════

public struct ProfileStatusLine: Sendable, Equatable {
    /// Какая из главных кнопок заметная (синяя): та, что поправит состояние.
    public enum Main: Sendable, Equatable {
        case remember
        case restore
    }

    /// Состояние в несколько слов: «Всё на месте».
    public var title: String
    /// «Профиль «Работа» · вернула сегодня в 23:20».
    public var detail: String?
    /// То же для панели из строки меню: имени профиля там нет — выбранный отмечен капсулой, — зато сказано, почему вернулись не все окна
    /// (на странице это говорит список «Не вернула N окон»).
    public var note: String?
    /// Значок состояния (SF Symbols).
    public var symbol: String
    /// Цвет значка: зелёный — всё на месте, оранжевый — что-то не на месте, синий — возвращаю, серый — профилей нет.
    public var tone: StatusTone
    public var main: Main?
    /// Сказано, что окна не на месте: оранжевые кольца на макете подписи уже не требуют.
    public var explainsRings: Bool
    /// Сказано про возврат («вернула сегодня в 23:20», «Вернула 4 окна из 9»): рядом хватает слова «Отменить» — видно, что оно отменит.
    public var tellsReturn: Bool

    public init(
        title: String, detail: String? = nil, note: String? = nil, symbol: String, tone: StatusTone, main: Main? = nil,
        explainsRings: Bool = false, tellsReturn: Bool = false
    ) {
        self.title = title
        self.detail = detail
        self.note = note
        self.symbol = symbol
        self.tone = tone
        self.main = main
        self.explainsRings = explainsRings
        self.tellsReturn = tellsReturn
    }

    /// Профилей у этих мониторов нет: запомнить — карточкой «Новый профиль», а в панели из строки меню — «Запомнить».
    public static let noProfiles = ProfileStatusLine(
        title: "Профилей пока нет", detail: "Расставьте окна и нажмите «Новый профиль»", note: "Расставьте окна и нажмите «Запомнить»",
        symbol: PanoIcon.profiles, tone: .neutral)

    /// - Parameters:
    ///   - profile: имя выбранного профиля; `nil` — профилей у этих мониторов нет (тогда — «Профилей пока нет» или о самих мониторах).
    ///   - misplacedWindows: окна открытых столов не на своих местах (оранжевые рамки на макете, `DesksSnapshot.misplacedOnOpenDesktops`).
    ///   - returning: идёт возврат по нажатию («Вернуть», нажатие на карточку) — слой может ещё не сказать «возвращаю».
    ///   - autoRestore: включено ли «Возвращать после сна» — от него, что делать с окнами неоткрытого стола.
    ///   - now: «сейчас» — от него «сегодня в 23:20».
    public static func make(
        status: RestoreStatus, profile: String?, misplacedWindows: Int = 0, returning: Bool = false, autoRestore: Bool = false,
        now: Date = Date(), timeZone: TimeZone = .current
    ) -> ProfileStatusLine {
        let name = profile.map { "Профиль «\($0)»" }
        if returning { return progress(status, name: name) }
        switch status {
        case .restoring:
            return progress(status, name: name)
        case .layoutDiffers:
            return ProfileStatusLine(
                title: "Мониторы стоят не так", detail: name, symbol: "arrow.left.arrow.right.circle.fill", tone: .attention, main: .restore)
        default:
            break
        }
        // Положение мониторов запоминается и без профилей, поэтому «стоят не так» — выше: иначе страница звала бы запомнить неверное
        // положение поверх верного.
        guard let name else { return noProfiles }
        switch status {
        case .partial(let placed, let total, let reasons):
            let title = placed > 0 ? "Вернула \(RussianText.windows(placed)) из \(total)" : "Окна не вернулись"
            return ProfileStatusLine(
                title: title, detail: name, note: StatusPresenter.partialSubtitle(reasons, autoRestore: autoRestore), symbol: attention,
                tone: .attention, main: .restore, tellsReturn: true)
        case .idle, .paused, .applied:
            var when: String?
            if case .applied(let at) = status { when = at.map { RussianText.dayAndClock($0, now: now, timeZone: timeZone) } ?? "только что" }
            let detail = when.map { "\(name) · вернула \($0)" } ?? name
            let note = when.map { "Вернула \($0)" }
            guard misplacedWindows == 0 else {
                return ProfileStatusLine(
                    title: "\(RussianText.windows(misplacedWindows)) не на месте", detail: detail, note: note, symbol: attention, tone: .attention,
                    main: .restore, explainsRings: true, tellsReturn: when != nil)
            }
            return ProfileStatusLine(
                title: "Всё на месте", detail: detail, note: note, symbol: "checkmark.circle.fill", tone: .good, tellsReturn: when != nil)
        case .noProfile:
            // Окна в профиле есть, а положение мониторов не записано (файл потерялся): «Запомнить» запишет и его.
            return ProfileStatusLine(
                title: "Мониторы ещё не запомнены", detail: "\(name) · нажмите «Запомнить»", note: "Нажмите «Запомнить»", symbol: attention,
                tone: .attention, main: .remember)
        case .needsPermission, .settling, .assembling, .incompleteSet, .failed, .restoring, .layoutDiffers:
            // На этом месте стоит вопрос системы (`SystemBanner`); о возврате и о мониторах сказано выше.
            return ProfileStatusLine(title: name, symbol: PanoIcon.profiles, tone: .neutral)
        }
    }

    private static let attention = "exclamationmark.circle.fill"

    /// «Возвращаю на места…», а когда слой уже считает — «Возвращаю окна · 3 из 9».
    private static func progress(_ status: RestoreStatus, name: String?) -> ProfileStatusLine {
        var title = "Возвращаю на места…"
        if case .restoring(let done, let total) = status, done > 0 { title = "Возвращаю окна · \(RussianText.outOf(done, total))" }
        return ProfileStatusLine(title: title, detail: name, symbol: "arrow.counterclockwise.circle.fill", tone: .progress)
    }
}
