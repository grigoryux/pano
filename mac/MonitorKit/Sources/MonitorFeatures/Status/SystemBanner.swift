import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Полоса системного вопроса над профилями (решение владельца 09.11.2026): только когда что-то нужно от человека или от мониторов, и
// одна за раз — по тому же старшинству, что у строки состояния (`StatusPresenter.topic`): настройка DisplayLink, «TriFold-M не узнан»,
// «TriFold-M подключён дважды», нужен доступ к окнам, ожидание мониторов, сбои. Заголовок, пояснение и кнопки — те же, что у строки
// состояния; поменяно только то, что в полосе звучит иначе.
//
// Состояние ПРОФИЛЯ (всё на месте, окна не на месте, возвращаю, вернула не всё, мониторы стоят не так, профилей нет) полоса не
// показывает никогда: его говорит строка блока «Профили» (`ProfileStatusLine`). Нет вопроса — полосы нет (`nil`).
// ═══════════════════════════════════════════════════════════════════════════════

/// Где сказано: на странице окна или в панели из строки меню. В панели есть «Запомнить», но нет карточки «Новый профиль», а имя выбранного
/// профиля стоит на его капсуле.
public enum HeadlinePlace: Sendable, Equatable {
    case page
    case panel
}

public struct SystemBanner: Sendable, Equatable {
    public var title: String
    public var subtitle: String?
    /// Значок по смыслу (SF Symbols).
    public var symbol: String
    /// Подложка: внимание — оранжевая (`.attention`), сбой — красная (`.bad`), ожидание — нейтральная (`.neutral`).
    public var tone: StatusTone
    /// Одна главная кнопка; `nil` — нажимать нечего (ждём монитор, «не узнан» — помогает только кабель).
    public var primary: StatusCallToAction?
    /// Тихая ссылка рядом («Это другой монитор»).
    public var secondary: StatusCallToAction?

    public init(
        title: String, subtitle: String?, symbol: String, tone: StatusTone, primary: StatusCallToAction? = nil,
        secondary: StatusCallToAction? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tone = tone
        self.primary = primary
        self.secondary = secondary
    }

    /// Полоса для состояния; `nil` — вопроса к человеку нет.
    /// - Parameters:
    ///   - appName: как программа называется в списке «Универсального доступа» («PANO (dev)» у отладочной сборки): «Включите доступ
    ///     заново» говорит, кого выключить и включить.
    ///   - place: чем запомнить мониторы неполного набора — «Новым профилем» (страница) или «Запомнить» (панель).
    public static func make(
        _ status: RestoreStatus, now: Date, timeZone: TimeZone = .current, autoRestore: Bool = false,
        missing: StatusPresenter.MissingScreen? = nil, setup: DisplayLinkSetup? = nil, duplicate: StatusPresenter.DuplicateScreen? = nil,
        appName: String = "PANO", place: HeadlinePlace = .page
    ) -> SystemBanner? {
        let shown = StatusPresenter.present(
            status, now: now, timeZone: timeZone, autoRestore: autoRestore, missing: missing, setup: setup, duplicate: duplicate)
        func banner(_ tone: StatusTone, subtitle: String? = shown.subtitle, primary: StatusCallToAction? = shown.callToAction) -> SystemBanner {
            SystemBanner(
                title: shown.title, subtitle: subtitle, symbol: shown.symbol, tone: tone, primary: primary, secondary: shown.secondaryAction)
        }
        switch StatusPresenter.topic(status, missing: missing, setup: setup, duplicate: duplicate) {
        case .setup, .unrecognized, .duplicate: return banner(.attention)
        case .carryOver, .misplaced, .status: break
        }
        switch status {
        case .needsPermission(.notGranted):
            return banner(.attention)
        case .needsPermission(.grantedToEarlierBuild):
            // Пошаговое объяснение было в панели «Права», а она уходит (09.11.2026): что сделать в «Системных настройках», говорит полоса.
            return banner(.attention, subtitle: "macOS сбросила его после обновления: выключите и снова включите \(appName) в списке")
        case .settling:
            return banner(.neutral, primary: nil)
        case .assembling:
            // Ждём — нейтрально; выключен DisplayLink Manager — это уже дело человека (кнопка «Запустить DisplayLink Manager»).
            return banner(shown.callToAction == nil ? .neutral : .attention)
        case .incompleteSet(let have, let want):
            // «Запомнить» на странице стоит только у выбранного профиля, а у этих мониторов профилей нет: запомнить их — «Новый профиль».
            // Кнопка у вопроса — только когда без неё монитор не появится (выключен DisplayLink Manager).
            let remember = place == .page ? "создайте новый профиль" : "нажмите «Запомнить»"
            let subtitle = StatusPresenter.incompleteSubtitle(have: have, want: want, missing: missing, otherwise: remember)
            return banner(.attention, subtitle: subtitle, primary: missing?.displayLinkOff == true ? StatusPresenter.startDisplayLink : nil)
        case .failed(.storeCorrupt):
            return banner(.bad, subtitle: "Запомненное положение мониторов потерялось")
        case .failed:
            return banner(.bad)
        case .idle, .paused, .applied, .restoring, .layoutDiffers, .partial, .noProfile:
            return nil
        }
    }
}
