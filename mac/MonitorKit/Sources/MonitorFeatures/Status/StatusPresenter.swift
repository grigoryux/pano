import Foundation
import MonitorCore
import MonitorDesign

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
    /// остальное (выдать доступ, проверить его, перезапустить, повторить, запустить DisplayLink Manager, взять профили) показывается отдельной
    /// строкой.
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
    /// Второй выход из состояния — тихой ссылкой рядом с призывом («Спрятать» · «Это другой монитор»): синяя кнопка на странице одна.
    public var secondaryAction: StatusCallToAction? = nil
    /// Состояние говорит о возврате («Вернула сегодня в 23:20», «Вернула 4 окна из 6»): рядом с пояснением — «Отменить» (если есть что
    /// отменять). Отмена привязана к тому, что отменяет, а не стоит второй кнопкой рядом с «Вернуть»: значок ↶ рядом с ↻ «Вернуть»
    /// владелец прочитал как две кнопки на одно действие (22.10.2026).
    public var offersUndo = false

    /// Подсказка к значку в строке меню: заголовок и пояснение одной строкой.
    public var help: String {
        guard let subtitle else { return title }
        return "\(title). \(subtitle)"
    }
}

/// Шаг настройки монитора через DisplayLink (новый Mac): установить DisplayLink Manager, запустить его, разрешить ему запись экрана. По
/// одному шагу за раз — заголовок и одна кнопка (владелец 22.10.2026: «минимум действий и когнитивной нагрузки»).
public enum DisplayLinkSetup: Sendable, Equatable {
    /// Адаптер DisplayLink подключён, а DisplayLink Manager не установлен.
    case notInstalled
    /// Установщик скачан и открыт — человек проходит его шаги.
    case installerOpened
    /// Установлен, но не запущен (и кого ждём, не известно — иначе об этом говорит «Ждём …»).
    case off
    /// Запущен и адаптер подключён, а монитор через DisplayLink так ни разу и не появился: почти всегда — нет разрешения на запись экрана.
    case noPicture
}

public enum StatusPresenter {
    /// Кого не хватает в наборе: по имени (когда понятно, кого), подключён ли он через DisplayLink (после сна такие мониторы приходят
    /// позже) и не выключен ли DisplayLink Manager (без него монитор не появится вовсе — тогда кнопка «Запустить DisplayLink Manager»).
    public struct MissingScreen: Sendable, Equatable {
        public var name: String
        public var viaDisplayLink: Bool
        public var displayLinkOff: Bool
        /// Монитор, скорее всего, подключён, но не узнан: вместо него стоит безымянный (macOS получила по кабелю запасной паспорт без имени).
        /// Помогает только вынуть и вставить кабель — а «Запомнить» запомнило бы набор с чужим монитором.
        public var unrecognized: Bool

        public init(name: String, viaDisplayLink: Bool, displayLinkOff: Bool, unrecognized: Bool = false) {
            self.name = name
            self.viaDisplayLink = viaDisplayLink
            self.displayLinkOff = displayLinkOff
            self.unrecognized = unrecognized
        }
    }

    /// Второй вход монитора, о котором владелец ещё не решил (`AppModel.undecidedDuplicate`): чей он и где его плитка.
    public struct DuplicateScreen: Sendable, Equatable {
        /// Имя оригинала: «TriFold-M».
        public var name: String
        /// Место плитки второго входа — его команды «Спрятать» (`hideDuplicate`) и «Это другой монитор» (`notDuplicate`).
        public var slot: SlotID

        public init(name: String, slot: SlotID) {
            self.name = name
            self.slot = slot
        }
    }

    /// Профили прежних мониторов, которые можно взять на эти (`AppModel.carryOverSource`).
    public struct CarryOverOffer: Sendable, Equatable {
        /// Набор прежних мониторов (команды «Взять» и «Не нужно»).
        public var setID: String
        /// Имена его профилей по порядку.
        public var names: [String]

        public init(setID: String, names: [String]) {
            self.setID = setID
            self.names = names
        }
    }

    /// Призыв «Запустить DisplayLink Manager» — полным именем программы, как она называется в «Программах» (словарь окна, проверка
    /// дизайна 21.10.2026): DisplayLink Manager выключен, а без него монитор через DisplayLink не появится.
    static let startDisplayLink = StatusCallToAction(title: "Запустить DisplayLink Manager", command: .startDisplayLink)

    /// Значок в строке меню, когда нужен доступ к окнам: основной значок программы с восклицательным знаком (монитор с замком
    /// читался как «экран заблокирован»).
    static let permissionGlyph = MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark"))

    /// Тексты — коротко (владелец 22.10.2026: «коротко и предельно понятно»): заголовок — состояние в несколько слов, пояснение — только
    /// когда без него непонятно, что делать.
    /// - Parameters:
    ///   - now: «сейчас» — от него считаются секунды ожидания.
    ///   - timeZone: пояс для «сегодня в 14:32» (в тестах задан явно).
    ///   - autoRestore: включено ли «Возвращать после сна». От него зависит, что обещают тексты: при выключенном программа мониторы
    ///     на места сама не ставит — обещать «поставлю» нельзя. Умолчание — выключено (так и в настройках).
    ///   - misplacedWindows: окна открытых столов не на своих местах (`DesksSnapshot.misplacedOnOpenDesktops`). В спокойном
    ///     состоянии заголовок тогда говорит про эти окна: зелёная галочка спорила бы с оранжевыми рамками на столе.
    ///   - missing: кого не хватает в наборе (для «Ждём TriFold-R» и «Подключено 3 из 4 мониторов»).
    ///   - setup: шаг настройки DisplayLink — важнее спокойных состояний, «не запомнено», «нужен доступ» и ожидания (без драйвера монитор
    ///     не появится вовсе); уступает только работе («Возвращаю…»), «стоят не так» и сбоям.
    ///   - duplicate: второй вход монитора, о котором не решено, — после настройки DisplayLink и «не узнан», но выше переноса и всего
    ///     спокойного (`RestoreStatus.yieldsToDuplicate`): пока он не решён, мониторы не запомнить.
    ///   - carryOver: профили прежних мониторов — только у «Мониторы ещё не запомнены»: «Взять» запомнит мониторы само.
    public static func present(
        _ status: RestoreStatus, now: Date, timeZone: TimeZone = .current, autoRestore: Bool = false, misplacedWindows: Int = 0,
        missing: MissingScreen? = nil, setup: DisplayLinkSetup? = nil, duplicate: DuplicateScreen? = nil, carryOver: CarryOverOffer? = nil
    ) -> StatusPresentation {
        switch topic(status, misplacedWindows: misplacedWindows, missing: missing, setup: setup, duplicate: duplicate, carryOver: carryOver) {
        case .setup(let setup): return displayLink(setup)
        case .unrecognized(let name): return unrecognized(name, status: status)
        case .duplicate(let duplicate): return Self.duplicate(duplicate)
        case .carryOver(let offer): return Self.carryOver(offer)
        case .misplaced(let count): return misplaced(count, status: status)
        case .status: return presentStatus(status, now: now, timeZone: timeZone, autoRestore: autoRestore, missing: missing)
        }
    }

    /// О чём говорит состояние — по старшинству (первое подходящее): шаг настройки DisplayLink, «не узнан», второй вход, перенос профилей,
    /// сдвинутые окна, само состояние. Одно правило у состояния (`present`) и у вопроса системы (`SystemBanner`).
    enum Topic: Equatable {
        case setup(DisplayLinkSetup)
        case unrecognized(String)
        case duplicate(DuplicateScreen)
        case carryOver(CarryOverOffer)
        case misplaced(Int)
        case status
    }

    static func topic(
        _ status: RestoreStatus, misplacedWindows: Int = 0, missing: MissingScreen? = nil, setup: DisplayLinkSetup? = nil,
        duplicate: DuplicateScreen? = nil, carryOver: CarryOverOffer? = nil
    ) -> Topic {
        // «Выключен» с известным пропавшим монитором точнее скажет само ожидание: «Ждём TriFold-R · 7 с / Выключен DisplayLink Manager…».
        if let setup, status.yieldsToSetup, !(setup == .off && missing?.displayLinkOff == true) { return .setup(setup) }
        if let missing, missing.unrecognized, status.waitsForMonitor { return .unrecognized(missing.name) }
        if let duplicate, status.yieldsToDuplicate { return .duplicate(duplicate) }
        if let carryOver, status == .noProfile { return .carryOver(carryOver) }
        if misplacedWindows > 0, status.isCalm { return .misplaced(misplacedWindows) }
        return .status
    }

    /// Само состояние, без вопросов поверх него.
    private static func presentStatus(
        _ status: RestoreStatus, now: Date, timeZone: TimeZone, autoRestore: Bool, missing: MissingScreen?
    ) -> StatusPresentation {
        switch status {
        case .needsPermission(.notGranted):
            return StatusPresentation(
                title: "Нужен доступ к окнам",
                subtitle: "Без него окна не вернуть",
                compact: "Нужен доступ",
                symbol: "accessibility",
                tone: .attention,
                glyph: permissionGlyph,
                // Сразу системный запрос, без захода в «Настройки»: показывает его только нажатие владельца (`requestPermission`).
                callToAction: StatusCallToAction(title: "Выдать доступ…", command: .requestPermission)
            )
        case .needsPermission(.grantedToEarlierBuild):
            return StatusPresentation(
                title: "Включите доступ заново",
                subtitle: "macOS сбросила его после обновления",
                compact: "Нужен доступ",
                symbol: "accessibility",
                tone: .attention,
                glyph: permissionGlyph,
                // Запрос тут не поможет (macOS его не покажет): нужен переключатель в «Системных настройках» — их и открываем.
                callToAction: StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings)
            )
        case .idle, .paused:
            // Само выключено — это видно по переключателю «Возвращать после сна» рядом и по паузе на значке в строке меню.
            return StatusPresentation(
                title: "Всё на месте",
                subtitle: nil,
                compact: "Всё на месте",
                symbol: "checkmark.circle.fill",
                tone: .good,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: status == .paused ? .symbol("pause.fill") : nil)
            )
        case .settling:
            return StatusPresentation(
                title: "Мониторы подключаются…",
                subtitle: nil,
                compact: "Подключаются…",
                symbol: "hourglass",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("ellipsis"))
            )
        case .restoring(0, _):
            // «0 из 2» не бывает настоящим числом: положение мониторов пишется одной транзакцией, и «сделано» у неё нет (а у окон в
            // самом начале возврата ещё ни одно не встало). Счётчик — только когда он правда считает.
            return StatusPresentation(
                title: "Возвращаю на места…",
                subtitle: nil,
                compact: "Возвращаю…",
                symbol: "arrow.counterclockwise",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("ellipsis"))
            )
        case .restoring(let done, let total):
            return StatusPresentation(
                title: "Возвращаю окна",
                subtitle: RussianText.outOf(done, total),
                compact: "Возвращаю · \(RussianText.outOf(done, total))",
                symbol: "arrow.counterclockwise",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(done)/\(total)"))
            )
        case .applied(let at):
            return StatusPresentation(
                title: "Всё на месте",
                subtitle: "Вернула " + (at.map { RussianText.dayAndClock($0, now: now, timeZone: timeZone) } ?? "только что"),
                compact: "Вернула",
                symbol: "checkmark.circle.fill",
                tone: .good,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("checkmark")),
                offersUndo: true
            )
        case .layoutDiffers:
            return StatusPresentation(
                title: "Мониторы стоят не так",
                // Само включено — встанут сами; выключено — нужна кнопка.
                subtitle: autoRestore ? nil : "Нажмите «Вернуть»",
                compact: "Мониторы не на местах",
                symbol: "arrow.left.arrow.right",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
                callToAction: StatusCallToAction(title: "Вернуть", command: .restore)
            )
        case .incompleteSet(let have, let want):
            let action = missing?.displayLinkOff == true ? Self.startDisplayLink : StatusCallToAction(title: "Запомнить", command: .remember)
            return StatusPresentation(
                title: "Подключено \(RussianText.monitorsOutOf(have, want))",
                subtitle: incompleteSubtitle(have: have, want: want, missing: missing, otherwise: "нажмите «Запомнить»"),
                compact: "Не все мониторы",
                symbol: "display.trianglebadge.exclamationmark",
                tone: .attention,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(have)/\(want)")),
                callToAction: action
            )
        case .assembling(let have, let want, let since):
            let waited = RussianText.elapsed(Int(now.timeIntervalSince(since)))
            // Не хватает одного и понятно, кого, — ждём его по имени: «Ждём TriFold-R», иначе — сколько ещё: «Ждём ещё 2 монитора».
            let named = want - have == 1 ? missing : nil
            let whom = named?.name ?? "ещё \(RussianText.monitors(max(1, want - have)))"
            var subtitle: String?
            var action: StatusCallToAction?
            if let missing, missing.displayLinkOff {
                subtitle = "Выключен DisplayLink Manager — без него \(missing.name) не появится"
                action = Self.startDisplayLink
            } else if let named, named.viaDisplayLink {
                subtitle = "Он через DisplayLink — появляется позже"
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
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("\(placed)/\(total)")),
                offersUndo: true
            )
        case .noProfile:
            return StatusPresentation(
                title: "Мониторы ещё не запомнены",
                // «Запомнить» запоминает и мониторы, и окна одним нажатием.
                subtitle: "Расставьте окна и нажмите «Запомнить»",
                compact: "Не запомнено",
                symbol: "square.and.arrow.down",
                tone: .progress,
                glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("plus")),
                callToAction: StatusCallToAction(title: "Запомнить", command: .remember)
            )
        case .failed(.storeCorrupt):
            return StatusPresentation(
                title: "Файл с мониторами повреждён",
                subtitle: "Нажмите «Запомнить» — запишу заново",
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Запомнить заново", command: .remember)
            )
        case .failed(.axUnresponsive):
            return StatusPresentation(
                title: "Окна не отвечают",
                subtitle: "Подождите или проверьте доступ",
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                // Проверка — настоящее чтение окон: доступ слетел — состояние сменится на «Нужен доступ» с его кнопкой.
                callToAction: StatusCallToAction(title: "Проверить доступ", command: .recheckPermission)
            )
        case .failed(.displayLayer(let reason)):
            return StatusPresentation(
                title: "PANO не видит мониторы",
                subtitle: capitalized(reason),
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Перезапустить PANO", command: .relaunch)
            )
        case .failed(.displayApplyFailed(let reason)):
            return StatusPresentation(
                title: "Мониторы не встали на места",
                subtitle: capitalized(reason),
                compact: "Ошибка",
                symbol: "exclamationmark.octagon.fill",
                tone: .bad,
                glyph: failureGlyph,
                callToAction: StatusCallToAction(title: "Повторить", command: .restore)
            )
        case .failed(.windowLayer(let reason)):
            return StatusPresentation(
                title: "PANO не видит окна",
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

    /// Пояснение к «Подключено 3 из 4 мониторов»: выключен DisplayLink Manager — почему монитора нет; иначе — подключить недостающий или
    /// (`otherwise`) запомнить эти мониторы отдельно: «нажмите «Запомнить»» в панели из строки меню, «создайте новый профиль» на
    /// странице. Большой набор при этом остаётся как был. Не хватает нескольких — во множественном числе (на снимке владельца
    /// 07.11.2026 при трёх пропавших было «недостающий монитор»).
    static func incompleteSubtitle(have: Int, want: Int, missing: MissingScreen?, otherwise: String) -> String {
        if let missing, missing.displayLinkOff { return "Выключен DisplayLink Manager — без него \(missing.name) не появится" }
        if let missing, missing.viaDisplayLink { return "Проверьте провод \(missing.name) или \(otherwise)" }
        let whom = missing?.name ?? (want - have > 1 ? "недостающие мониторы" : "недостающий монитор")
        return "Подключите \(whom) или \(otherwise)"
    }

    /// Шаг настройки DisplayLink: что не так — заголовком, почему это важно — пояснением, что сделать — одной кнопкой.
    static func displayLink(_ setup: DisplayLinkSetup) -> StatusPresentation {
        let why = "Без него монитор через DisplayLink не включится"
        let (title, subtitle, action): (String, String, StatusCallToAction) = switch setup {
        case .notInstalled:
            ("Нужен DisplayLink Manager", why, StatusCallToAction(title: "Установить", command: .installDisplayLink))
        case .installerOpened:
            ("Установите DisplayLink Manager", "Пройдите шаги установщика — он открыт", StatusCallToAction(title: "Скачать заново", command: .installDisplayLink))
        case .off:
            ("DisplayLink Manager выключен", why, startDisplayLink)
        case .noPicture:
            ("Монитор через DisplayLink не включился", "Разрешите DisplayLink Manager запись экрана",
             StatusCallToAction(title: "Открыть настройки", command: .openScreenRecordingSettings))
        }
        return StatusPresentation(
            title: title,
            subtitle: subtitle,
            compact: "Нужен DisplayLink",
            symbol: PanoIcon.displayLink,
            tone: .attention,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
            callToAction: action
        )
    }

    /// Монитор набора на месте, но не узнан: вместо него безымянный — macOS получила по кабелю запасной паспорт (замер 24.10.2026: после
    /// перезагрузки TriFold-M по HDMI пришёл как «Монитор» 1920×1080). Помогает одно: вынуть и вставить кабель — без кнопки, а «Запомнить»
    /// здесь не предлагается (запомнился бы набор с чужим монитором). Значок в строке меню — как у ожидания: «3/4».
    static func unrecognized(_ name: String, status: RestoreStatus) -> StatusPresentation {
        var badge: MenuBarGlyph.Badge?
        switch status {
        case .assembling(let have, let want, _), .incompleteSet(let have, let want): badge = .text("\(have)/\(want)")
        default: badge = nil
        }
        return StatusPresentation(
            title: "\(name) не узнан",
            subtitle: "Выньте и снова вставьте его кабель",
            compact: "\(name) не узнан",
            symbol: "display.trianglebadge.exclamationmark",
            tone: .attention,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: badge)
        )
    }

    /// Тот же монитор подключён дважды: второй вход средней панели идёт через DisplayLink и стоит невидимым экраном (замер 07.11.2026 —
    /// macOS увела на него 8 окон). Главное действие — «Спрятать» (видеоповтор оригинала), второе — тихой ссылкой «Это другой монитор».
    static func duplicate(_ duplicate: DuplicateScreen) -> StatusPresentation {
        StatusPresentation(
            title: "\(duplicate.name) подключён дважды",
            subtitle: "Второй вход через DisplayLink — его не видно",
            compact: "\(duplicate.name) дважды",
            symbol: PanoIcon.duplicate,
            tone: .attention,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("exclamationmark")),
            callToAction: StatusCallToAction(title: "Спрятать", command: .hideDuplicate(duplicate.slot)),
            secondaryAction: StatusCallToAction(title: "Это другой монитор", command: .notDuplicate(duplicate.slot))
        )
    }

    /// Новые мониторы на местах прежних (новый тройной монитор): у прежних есть профили — взять их одной кнопкой или отказаться (решение —
    /// навсегда). Один — по имени, два — оба по имени, больше — числом: «Взять 3 профиля?».
    static func carryOver(_ offer: CarryOverOffer) -> StatusPresentation {
        StatusPresentation(
            title: "Новые мониторы",
            subtitle: carryOverQuestion(offer.names),
            compact: "Новые мониторы",
            symbol: "display.2",
            tone: .progress,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .symbol("plus")),
            callToAction: StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: offer.setID)),
            secondaryAction: StatusCallToAction(title: "Не нужно", command: .declineCarryOver(offer.setID))
        )
    }

    /// «Взять профиль «Первая»?», «Взять профили «Первая» и «Вторая»?», «Взять 3 профиля?»; имён нет — «Взять профили прежних мониторов?».
    static func carryOverQuestion(_ names: [String]) -> String {
        switch names.count {
        case 0: "Взять профили прежних мониторов?"
        case 1: "Взять профиль «\(names[0])»?"
        case 2: "Взять профили \(RussianText.quotedNames(names))?"
        default: "Взять \(RussianText.profiles(names.count))?"
        }
    }

    /// Спокойно по мониторам, но окна открытых столов стоят не там, где запомнены (сдвинули руками, открыли новые) — теми же словами, что
    /// крупная строка (`ProfileStatusLine`). Пояснения нет: что делать, говорит синяя «Вернуть». Цвет — «не на месте», как рамки на макете.
    /// Окно сдвинули уже после возврата — «Отменить» никуда не девается: отменить можно и такой возврат.
    static func misplaced(_ count: Int, status: RestoreStatus) -> StatusPresentation {
        var returned = false
        if case .applied = status { returned = true }
        return StatusPresentation(
            title: "\(RussianText.windows(count)) не на месте",
            subtitle: nil,
            compact: "Окна не на месте",
            symbol: "exclamationmark.circle.fill",
            tone: .attention,
            glyph: MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol),
            offersUndo: returned
        )
    }

    /// Причины одной строкой: первые две, остальные — «и ещё N». Окна неоткрытого стола — с тем, что делать (по режиму).
    static func partialSubtitle(_ reasons: [PartialReason], autoRestore: Bool = false) -> String {
        let reasons = reasons.filter { $0.count > 0 }
        guard !reasons.isEmpty else { return "Остальные не нашла" }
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
