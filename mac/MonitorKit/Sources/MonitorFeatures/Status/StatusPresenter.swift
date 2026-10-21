import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Как состояние выглядит для человека: заголовок, пояснение, значок, смысл цвета, значок в строке меню с «3/4».
// Чистая функция от состояния и «сейчас»: тексты проверяются без экрана, а листы состояний и живая программа
// берут их отсюда же.
// ═══════════════════════════════════════════════════════════════════════════════

/// Смысл цвета. Цвет только по смыслу: зелёный — готово, оранжевый — нужно внимание, красный — сломалось,
/// синий — идёт работа или приглашение, серый — спокойно.
public enum StatusTone: Sendable, Equatable {
    case neutral
    case good
    case progress
    case attention
    case bad
}

/// Значок в строке меню: основной значок и необязательная пометка справа («3/4», галочка).
public struct MenuBarGlyph: Sendable, Hashable {
    public enum Badge: Sendable, Hashable {
        /// Короткий текст: «3/4».
        case text(String)
        /// SF Symbol: галочка, пауза, плюс.
        case symbol(String)
    }

    public var symbol: String
    public var badge: Badge?

    public init(symbol: String, badge: Badge? = nil) {
        self.symbol = symbol
        self.badge = badge
    }

    /// Основной значок программы: два монитора.
    public static let baseSymbol = "display.2"
}

/// Призыв к действию под состоянием: кнопка, которую стоит нажать.
public struct StatusCallToAction: Sendable, Equatable {
    public var title: String
    public var command: AppCommand

    public init(title: String, command: AppCommand) {
        self.title = title
        self.command = command
    }
}

public extension StatusCallToAction {
    /// «Запомнить» и «Вернуть» (главные кнопки окна и панели) уже делают то, что обещает призыв «Сохранить» / «Применить сейчас»;
    /// остальное (выдать доступ, открыть «Права», перезапустить, повторить, запустить DisplayLink Manager) показывается отдельной строкой.
    var isCoveredByMainButtons: Bool {
        switch command {
        case .saveLayout, .applyLayout, .remember, .restore: true
        default: false
        }
    }
}

public struct StatusPresentation: Sendable, Equatable {
    /// Строка состояния: «Ждём TriFold-R · 7 с из 45».
    public var title: String
    /// Пояснение: что происходит и что делать.
    public var subtitle: String?
    /// Короткий вариант для тесных мест (плашка внизу боковой панели).
    public var compact: String
    /// Значок состояния в окне (SF Symbols).
    public var symbol: String
    public var tone: StatusTone
    public var glyph: MenuBarGlyph
    public var callToAction: StatusCallToAction?

    /// Подсказка к значку в строке меню: заголовок и пояснение одной строкой.
    public var help: String {
        guard let subtitle else { return title }
        return "\(title). \(subtitle)"
    }
}

public enum StatusPresenter {
    /// Кого не хватает в наборе: по имени (когда понятно, кого), подключён ли он через DisplayLink (после сна такие мониторы приходят
    /// позже) и не выключен ли DisplayLink Manager (без него монитор не появится вовсе — тогда кнопка «Запустить DisplayLink Manager»).
    public struct MissingScreen: Sendable, Equatable {
        public var name: String
        public var viaDisplayLink: Bool
        public var displayLinkOff: Bool

        public init(name: String, viaDisplayLink: Bool, displayLinkOff: Bool) {
            self.name = name
            self.viaDisplayLink = viaDisplayLink
            self.displayLinkOff = displayLinkOff
        }
    }

    /// Призыв «Запустить DisplayLink Manager»: программа DisplayLink Manager выключена, а ждут монитор, подключённый через DisplayLink.
    static let startDisplayLink = StatusCallToAction(title: "Запустить DisplayLink Manager", command: .startDisplayLink)

    /// Значок в строке меню, когда нужен доступ к окнам: основной значок программы с восклицательным знаком (монитор с замком
    /// читался как «экран заблокирован»).
    static let permissionGlyph = MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark"))

    /// - Parameters:
    ///   - now: «сейчас» — от него считаются секунды ожидания.
    ///   - timeZone: пояс для «сегодня в 14:32» (в тестах задан явно).
    ///   - autoRestore: включено ли «Возвращать само». От него зависит, что обещают тексты: при выключенном программа мониторы
    ///     на места не ставит, а только показывает, что изменится, — обещать «поставлю» нельзя. Умолчание — выключено (так и в настройках).
    ///   - misplacedWindows: окна открытых столов не на своих местах (`DesksSnapshot.misplacedOnOpenDesktops`). В спокойном
    ///     состоянии («всё на месте», «расстановка возвращена») заголовок тогда говорит про эти окна: зелёная галочка спорила бы
    ///     с оранжевыми рамками на столе. Остальные состояния важнее и остаются как есть.
    /// - Parameter arrangement: выбранная расстановка, когда их у набора несколько: «Расстановка «Работа» возвращена» — видно, какая
    ///   вернулась после сна (ради этого их и заводят). Одна — без имени.
    /// - Parameter missing: кого не хватает в наборе (для «Ждём TriFold-R» и «Подключено N из M мониторов»).
    /// - Parameter waitLimit: сколько секунд программа ждёт недостающий монитор (настройка «Ожидание недостающего монитора»):
    ///   «Ждём TriFold-R · 7 с из 45». `nil` — без предела: «7 с».
    public static func present(
        _ status: RestoreStatus, now: Date, timeZone: TimeZone = .current, autoRestore: Bool = false, misplacedWindows: Int = 0,
        arrangement: String? = nil, missing: MissingScreen? = nil, waitLimit: Int? = nil
    ) -> StatusPresentation {
        if misplacedWindows > 0, status.isCalm { return misplaced(misplacedWindows) }
        switch status {
        case .needsPermission(.notGranted):
            return StatusPresentation(
                title: "Нужен доступ к окнам",
                subtitle: "Выдайте «Универсальный доступ» — без него окна не вернуть",
                compact: "Нужен доступ",
                symbol: "accessibility",
                tone: .attention,
                glyph: permissionGlyph,
                // Сразу системный запрос, без захода в «Права»: показывает его только нажатие владельца (`requestPermission`).
                callToAction: StatusCallToAction(title: "Выдать доступ…", command: .requestPermission)
            )
        case .needsPermission(.grantedToEarlierBuild):
            return StatusPresentation(
                title: "Нужно включить доступ заново",
                subtitle: "macOS забыла разрешение после обновления. Выключите и снова включите PANO в списке «Универсальный доступ»",
                compact: "Нужен доступ",
                symbol: "accessibility",
                tone: .attention,
                glyph: permissionGlyph,
                // Запрос тут не поможет (macOS его не покажет): нужен переключатель в настройках — к нему ведёт панель «Права».
                callToAction: StatusCallToAction(title: "Открыть «Права»", command: .openWindow(.permissions))
            )
        case .idle:
            return StatusPresentation(
                title: "Всё на месте",
                subtitle: "Слежу за мониторами и окнами",
                compact: "Всё на месте",
                symbol: "checkmark.circle.fill",
                tone: .good,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol)
            )
        case .settling:
            return StatusPresentation(
                title: "Мониторы меняются",
                subtitle: "Жду, пока всё успокоится",
                compact: "Мониторы меняются",
                symbol: "hourglass",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("ellipsis"))
            )
        case .restoring(0, _):
            // «0 из 2» не бывает настоящим числом: положение мониторов пишется одной транзакцией, и «сделано» у неё нет (а у окон в
            // самом начале возврата ещё ни одно не встало). Счётчик — только когда он правда считает; иначе просто «Возвращаю…».
            // Это и мониторы, и окна, поэтому заголовок — про всё сразу.
            return StatusPresentation(
                title: "Возвращаю всё на места",
                subtitle: nil,
                compact: "Возвращаю…",
                symbol: "arrow.counterclockwise",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("ellipsis"))
            )
        case .restoring(let done, let total):
            return StatusPresentation(
                title: "Возвращаю расстановку" + (arrangement.map { " «\($0)»" } ?? ""),
                subtitle: RussianText.outOf(done, total),
                compact: "Возвращаю · \(RussianText.outOf(done, total))",
                symbol: "arrow.counterclockwise",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(done)/\(total)"))
            )
        case .applied(let at):
            let when = at.map { capitalized(RussianText.dayAndClock($0, now: now, timeZone: timeZone)) } ?? "Только что"
            return StatusPresentation(
                title: "Расстановка" + (arrangement.map { " «\($0)»" } ?? "") + " возвращена",
                subtitle: when,
                compact: "Вернула",
                symbol: "checkmark.circle.fill",
                tone: .good,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("checkmark"))
            )
        case .paused:
            return StatusPresentation(
                title: "Само не возвращаю",
                subtitle: "Без «Вернуть» ничего не двигаю. Включите «Возвращать само», когда проверите",
                compact: "Выключено",
                symbol: "pause.circle.fill",
                tone: .neutral,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("pause.fill"))
            )
        case .layoutDiffers(let changes):
            return StatusPresentation(
                title: "Мониторы стоят не так, как запомнено",
                subtitle: autoRestore
                    ? "Сдвинула бы \(RussianText.monitors(changes))"
                    : "Само не возвращаю: сдвинула бы \(RussianText.monitors(changes)). Нажмите «Вернуть»",
                compact: "Мониторы не на местах",
                symbol: "arrow.left.arrow.right",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
                callToAction: StatusCallToAction(title: "Вернуть", command: .restore)
            )
        case .incompleteSet(let have, let want):
            let subtitle: String
            var action = StatusCallToAction(title: "Запомнить", command: .remember)
            if let missing, missing.displayLinkOff {
                subtitle = "Нет \(missing.name): выключен DisplayLink Manager — без него этот монитор не появится"
                action = Self.startDisplayLink
            } else if let missing, missing.viaDisplayLink {
                subtitle = "Нет \(missing.name) — он работает через DisplayLink: проверьте его провод USB-C. Если так и надо, нажмите «Запомнить»"
            } else {
                // «Запомнить» на неполном наборе запоминает его отдельно: большой набор остаётся как был.
                let whom = missing?.name ?? "недостающий монитор"
                subtitle = "Подключите \(whom) или нажмите «Запомнить» — этот набор мониторов запомнится отдельно"
            }
            return StatusPresentation(
                title: "Подключено \(RussianText.monitorsOutOf(have, want))",
                subtitle: subtitle,
                compact: "Неполный набор",
                symbol: "display.trianglebadge.exclamationmark",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(have)/\(want)")),
                callToAction: action
            )
        case .assembling(let have, let want, let since):
            let waited = RussianText.elapsed(Int(now.timeIntervalSince(since)), of: waitLimit)
            // Не хватает одного и понятно, кого, — ждём его по имени: «Ждём TriFold-R», иначе — сколько ещё: «Ждём ещё 2 монитора».
            let named = want - have == 1 ? missing : nil
            let whom = named?.name ?? "ещё \(RussianText.monitors(max(1, want - have)))"
            let subtitle: String
            var action: StatusCallToAction?
            if let missing, missing.displayLinkOff {
                subtitle = "Выключен DisplayLink Manager — без него \(missing.name) не появится"
                action = Self.startDisplayLink
            } else if let missing, missing.viaDisplayLink {
                subtitle = "\(missing.name) работает через DisplayLink — после сна такие мониторы появляются позже. "
                    + (autoRestore ? "Мониторы поставлю на места, когда он появится" : "Когда появится, покажу, что изменится")
            } else {
                subtitle = autoRestore
                    ? "Мониторы поставлю на места, когда подключатся все"
                    : "Когда подключатся все мониторы, покажу, что изменится"
            }
            return StatusPresentation(
                title: "Ждём \(whom) · \(waited)",
                subtitle: subtitle,
                compact: "Ждём \(whom)",
                symbol: "display.2",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(have)/\(want)")),
                callToAction: action
            )
        case .partial(let placed, let total, let reasons):
            return StatusPresentation(
                title: "Вернула \(RussianText.windows(placed)) из \(total)",
                subtitle: partialSubtitle(reasons, autoRestore: autoRestore),
                compact: "Вернула \(RussianText.outOf(placed, total))",
                symbol: "exclamationmark.triangle.fill",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(placed)/\(total)"))
            )
        case .noProfile:
            return StatusPresentation(
                title: "Этот набор мониторов ещё не запомнен",
                // «Запомнить» запоминает и мониторы, и окна одним нажатием.
                subtitle: "Расставьте окна как нужно и нажмите «Запомнить»",
                compact: "Не запомнено",
                symbol: "square.and.arrow.down",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("plus")),
                callToAction: StatusCallToAction(title: "Запомнить", command: .remember)
            )
        case .failed(.storeCorrupt):
            return StatusPresentation(
                title: "Файл с положением мониторов повреждён",
                subtitle: "Старый файл отложен в сторону, само не возвращаю. Нажмите «Запомнить», чтобы записать заново",
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Запомнить заново", command: .remember)
            )
        case .failed(.axUnresponsive):
            return StatusPresentation(
                title: "Окна не отвечают",
                subtitle: "macOS не ответила на запрос к окнам. Подождите или проверьте доступ",
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Открыть «Права»", command: .openWindow(.permissions))
            )
        case .failed(.displayLayer(let reason)):
            return StatusPresentation(
                title: "PANO не следит за мониторами",
                subtitle: capitalized(reason),
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Перезапустить PANO", command: .relaunch)
            )
        case .failed(.displayApplyFailed(let reason)):
            return StatusPresentation(
                title: "Не получилось поставить мониторы на места",
                subtitle: capitalized(reason),
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Повторить", command: .restore)
            )
        case .failed(.windowLayer(let reason)):
            return StatusPresentation(
                title: "PANO не следит за окнами",
                subtitle: capitalized(reason),
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Перезапустить PANO", command: .relaunch)
            )
        }
    }

    private static let failureGlyph = MenuBarGlyph(symbol: "display.trianglebadge.exclamationmark")

    /// Спокойно по мониторам, но окна открытых столов стоят не там, где запомнены (сдвинули руками, открыли новые): что делать —
    /// выбор владельца, поэтому обе кнопки названы, а ни одна не навязана. Цвет — «не на месте», как рамки на столе.
    static func misplaced(_ count: Int) -> StatusPresentation {
        let one = RussianText.plural(count, one: true, few: false, many: false)
        return StatusPresentation(
            title: one ? "\(RussianText.windows(count)) не на своём месте" : "\(RussianText.windows(count)) не на своих местах",
            subtitle: one
                ? "«Вернуть» поставит его обратно, «Запомнить» запомнит так"
                : "«Вернуть» поставит их обратно, «Запомнить» запомнит так",
            compact: "Окна не на местах",
            symbol: "macwindow",
            tone: .attention,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol)
        )
    }

    /// Причины одной строкой: первые две, остальные — «и ещё N». Окна неоткрытого стола — с тем, что делать (по режиму).
    static func partialSubtitle(_ reasons: [PartialReason], autoRestore: Bool = false) -> String {
        let reasons = reasons.filter { $0.count > 0 }
        guard !reasons.isEmpty else { return "Остальные окна не нашлись" }
        let shown = reasons.prefix(2).map { $0.text(autoRestore: autoRestore) }.joined(separator: "; ")
        let rest = reasons.count - 2
        return rest > 0 ? "\(shown); и ещё \(rest)" : shown
    }

    static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        // «macOS» пишется только так: «MacOS» — ошибка в названии системы.
        if text.hasPrefix("macOS") { return text }
        return first.uppercased() + text.dropFirst()
    }
}
