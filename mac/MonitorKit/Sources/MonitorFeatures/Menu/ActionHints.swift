import Foundation

/// Почему кнопки сейчас не нажимаются — одной строкой под группой кнопок. Если всё доступно, подсказки нет.
/// Чистая функция от состояния: тексты проверяются без экрана.
///
/// «Занято» берётся из состояний слоёв (`ActionContext.displayBusy`, `windowsBusy`), а не из общего состояния: отказ одного слоя
/// прячет в общем состоянии работу другого, а кнопки при этом выключены, и подсказка обязана сказать почему.
public enum ActionHints {
    /// Подсказка к группе «Мониторы».
    /// - Parameter missing: кого не хватает в наборе (тот же, что у состояния, — `AppModel.missingScreen`): «Вернуть» ждёт его по имени.
    /// - Parameter duplicate: чей второй вход ждёт решения (`AppModel.undecidedDuplicateName`): «Запомнить» до решения выключено.
    public static func displays(
        status: RestoreStatus, context: ActionContext, missing: StatusPresenter.MissingScreen? = nil, duplicate: String? = nil
    ) -> String? {
        switch status {
        // Причину уже говорит состояние над кнопками: подсказка не повторяет её, а говорит, когда кнопки заработают.
        case .failed(.displayLayer): return "Кнопки заработают, когда PANO снова увидит мониторы"
        case .failed(.storeCorrupt): return "Файл с мониторами повреждён — нажмите «Запомнить»"
        default: break
        }
        // Монитор набора подключён, но не узнан: ни ожидание, ни кнопки не помогут — только его кабель.
        if let missing, missing.unrecognized { return "Сначала переподключите \(missing.name)" }
        if context.displayBusy {
            switch status {
            case .assembling: return missing.map { "Ждём \($0.name)" } ?? "Ждём остальные мониторы"
            case .restoring: return "Возвращаю — подождите"
            default: return "Мониторы ещё подключаются"
            }
        }
        if context.duplicateUndecided { return duplicateFirst(duplicate) }
        // Набор неполный, а запомнен целиком (запомненному положению не хватает подключённых мониторов): «Вернуть» ждёт недостающий.
        // «Ничего не запомнено» было бы неправдой.
        if !context.setIsComplete, context.hasLayoutProfile || context.savedLayoutWaitsForScreens {
            return missing.map { "«Вернуть» заработает, когда подключится \($0.name)" }
                ?? "«Вернуть» заработает, когда подключатся все мониторы"
        }
        if !context.hasLayoutProfile { return "Мониторы ещё не запомнены" }
        return nil
    }

    /// «Сначала решите про второй вход TriFold-M» (имени нет — без него).
    static func duplicateFirst(_ name: String?) -> String {
        name.map { "Сначала решите про второй вход \($0)" } ?? "Сначала решите про второй вход монитора"
    }

    /// Почему профили прежних мониторов сейчас не взять (`ActionAvailability.carryOver` выключено); `nil` — нечего сказать.
    /// Положение мониторов не запомнено — не причина: «Взять» запомнит его само.
    public static func carryOver(
        status: RestoreStatus, context: ActionContext, missing: StatusPresenter.MissingScreen? = nil, duplicate: String? = nil
    ) -> String? {
        switch status {
        case .failed(.displayLayer): return "Кнопки заработают, когда PANO снова увидит мониторы"
        case .failed(.storeCorrupt): return "Файл с мониторами повреждён — нажмите «Запомнить»"
        case .failed(.displayApplyFailed): return "Сначала верните мониторы на места — «Вернуть»"
        case .failed(.axUnresponsive), .failed(.windowLayer): return windows(status: status, context: context)
        default: break
        }
        if let missing, missing.unrecognized { return "Сначала переподключите \(missing.name)" }
        if context.displayBusy { return "Мониторы ещё подключаются" }
        if context.duplicateUndecided { return duplicateFirst(duplicate) }
        if !context.setIsComplete { return "Подключены не все мониторы" }
        return nil
    }

    /// Подсказка у переключателя «Возвращать после сна», когда он недоступен.
    public static let autoRestoreUnavailable =
        "Сейчас не переключить: PANO не видит мониторы или файл с ними повреждён."

    /// Почему проверку мониторов в настройках сейчас не начать (нет — можно, или она уже идёт).
    public static func writeCheck(availability: ActionAvailability, context: ActionContext, isChecking: Bool) -> String? {
        guard !availability.writeCheck, !isChecking else { return nil }
        if context.displayBusy { return "Мониторы ещё подключаются." }
        if !context.hasLayoutProfile { return "Сначала нажмите «Запомнить»." }
        if !context.setIsComplete { return "Подключены не все мониторы." }
        return "Сейчас не начать: PANO не видит мониторы."
    }

    /// Подсказка к группе «Окна».
    public static func windows(status: RestoreStatus, context: ActionContext) -> String? {
        switch status {
        case .failed(.displayLayer): return "Окна ждут, пока PANO снова увидит мониторы"
        case .failed(.storeCorrupt): return "Окна ждут, пока мониторы запомнят заново"
        case .failed(.displayApplyFailed): return "Окна ждут, пока мониторы встанут на места"
        case .failed(.axUnresponsive): return "Окна не отвечают"
        case .failed(.windowLayer(let reason)): return StatusPresenter.capitalized(reason)
        default: break
        }
        if context.displayBusy { return "Мониторы ещё подключаются" }
        if context.windowsBusy { return "Возвращаю окна — подождите" }
        // Что нажать, говорит полоса вопроса над профилями («Выдать доступ…», «Открыть настройки»): подсказка называет шаг, а не панель.
        switch context.permission {
        case .notGranted: return "Сначала выдайте доступ к окнам"
        case .grantedToEarlierBuild: return "Сначала включите доступ к окнам заново"
        case .granted, .unknown: break
        }
        if !context.setIsComplete { return "Окна — когда подключатся все мониторы" }
        if !context.hasWindowProfile { return "Окна ещё не запомнены" }
        return nil
    }
}
