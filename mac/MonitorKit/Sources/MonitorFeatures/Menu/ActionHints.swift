import Foundation

/// Почему кнопки сейчас не нажимаются — одной строкой под группой кнопок. Если всё доступно, подсказки нет.
/// Чистая функция от состояния: тексты проверяются без экрана.
///
/// «Занято» берётся из состояний слоёв (`ActionContext.displayBusy`, `windowsBusy`), а не из общего состояния: отказ одного слоя
/// прячет в общем состоянии работу другого, а кнопки при этом выключены, и подсказка обязана сказать почему.
public enum ActionHints {
    /// Подсказка к группе «Экраны».
    public static func displays(status: RestoreStatus, context: ActionContext) -> String? {
        switch status {
        case .failed(.displayLayer(let reason)): return StatusPresenter.capitalized(reason)
        case .failed(.storeCorrupt): return "Файл раскладок повреждён — сохраните раскладку заново"
        default: break
        }
        if context.displayBusy {
            switch status {
            case .assembling: return "Ждём остальные экраны набора"
            case .restoring: return "Идёт возврат — подождите"
            default: return "Подождите: экраны ещё меняются"
            }
        }
        if !context.hasLayoutProfile {
            // Раскладка на большее число экранов есть, ей просто не хватает подключённых: «ничего не сохранено» было бы неправдой.
            if !context.setIsComplete, context.savedLayoutWaitsForScreens {
                return "Набор неполный; сохранённая раскладка ждёт недостающие экраны"
            }
            return "Для этого набора экранов ничего не сохранено"
        }
        if !context.setIsComplete { return "Набор неполный — применять раскладку рано" }
        return nil
    }

    /// Подсказка у переключателя «Возвращать само», когда он недоступен.
    public static let autoRestoreUnavailable =
        "Сейчас переключить нельзя: часть программы, которая следит за экранами, не работает, или файл раскладок повреждён."

    /// Почему проверку записи в настройках сейчас не начать (нет — можно, или она уже идёт).
    public static func writeCheck(availability: ActionAvailability, context: ActionContext, isChecking: Bool) -> String? {
        guard !availability.writeCheck, !isChecking else { return nil }
        if context.displayBusy { return "Подождите: экраны ещё меняются." }
        if !context.hasLayoutProfile { return "Сначала нажмите «Запомнить» на главной странице: из сохранённой раскладки берутся места экранов." }
        if !context.setIsComplete { return "Набор неполный — подождите, пока подключатся все экраны." }
        return "Сейчас проверку не начать: часть программы, которая следит за экранами, не работает."
    }

    /// Подсказка к группе «Окна».
    public static func windows(status: RestoreStatus, context: ActionContext) -> String? {
        switch status {
        case .failed(.displayLayer), .failed(.storeCorrupt): return "Окна ждут, пока заработает та часть программы, что следит за экранами"
        case .failed(.displayApplyFailed): return "Окна ждут, пока раскладка экранов подтвердится"
        case .failed(.axUnresponsive): return "Система не отвечает на запросы к окнам"
        case .failed(.windowLayer(let reason)): return StatusPresenter.capitalized(reason)
        default: break
        }
        if context.displayBusy { return "Подождите: экраны ещё меняются" }
        if context.windowsBusy { return "Идёт возврат окон — подождите" }
        switch context.permission {
        case .notGranted: return "Нужен «Универсальный доступ» — откройте «Права»"
        case .grantedToEarlierBuild: return "Доступ выдан прежней сборке — откройте «Права»"
        case .granted, .unknown: break
        }
        if !context.setIsComplete { return "Окна записываются и возвращаются, когда все экраны на месте" }
        if !context.hasWindowProfile { return "Окна для этого набора ещё не записаны" }
        return nil
    }
}
