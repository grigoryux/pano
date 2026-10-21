import Foundation

/// Почему кнопки сейчас не нажимаются — одной строкой под группой кнопок. Если всё доступно, подсказки нет.
/// Чистая функция от состояния: тексты проверяются без экрана.
///
/// «Занято» берётся из состояний слоёв (`ActionContext.displayBusy`, `windowsBusy`), а не из общего состояния: отказ одного слоя
/// прячет в общем состоянии работу другого, а кнопки при этом выключены, и подсказка обязана сказать почему.
public enum ActionHints {
    /// Подсказка к группе «Мониторы».
    /// - Parameter missing: кого не хватает в наборе (тот же, что у состояния, — `AppModel.missingScreen`): «Вернуть» ждёт его по имени.
    public static func displays(status: RestoreStatus, context: ActionContext, missing: StatusPresenter.MissingScreen? = nil) -> String? {
        switch status {
        // Причину уже говорит состояние над кнопками: подсказка не повторяет её, а говорит, когда кнопки заработают.
        case .failed(.displayLayer): return "Кнопки заработают, когда PANO снова начнёт следить за мониторами"
        case .failed(.storeCorrupt): return "Файл с положением мониторов повреждён — нажмите «Запомнить», чтобы записать заново"
        default: break
        }
        if context.displayBusy {
            switch status {
            case .assembling: return missing.map { "Ждём \($0.name)" } ?? "Ждём остальные мониторы набора"
            case .restoring: return "Идёт возврат — подождите"
            default: return "Подождите: мониторы ещё меняются"
            }
        }
        // Набор неполный, а запомнен целиком (запомненному положению не хватает подключённых мониторов): «Вернуть» ждёт недостающий.
        // «Ничего не запомнено» было бы неправдой.
        if !context.setIsComplete, context.hasLayoutProfile || context.savedLayoutWaitsForScreens {
            return missing.map { "«Вернуть» заработает, когда подключится \($0.name)" }
                ?? "«Вернуть» заработает, когда подключатся все мониторы"
        }
        if !context.hasLayoutProfile { return "Этот набор мониторов ещё не запомнен" }
        return nil
    }

    /// Подсказка у переключателя «Возвращать само», когда он недоступен.
    public static let autoRestoreUnavailable =
        "Сейчас переключить нельзя: PANO не следит за мониторами или файл с их положением повреждён."

    /// Почему проверку мониторов в настройках сейчас не начать (нет — можно, или она уже идёт).
    public static func writeCheck(availability: ActionAvailability, context: ActionContext, isChecking: Bool) -> String? {
        guard !availability.writeCheck, !isChecking else { return nil }
        if context.displayBusy { return "Подождите: мониторы ещё меняются." }
        if !context.hasLayoutProfile { return "Сначала нажмите «Запомнить» на главной странице: проверке нужно запомненное положение мониторов." }
        if !context.setIsComplete { return "Набор неполный — подождите, пока подключатся все мониторы." }
        return "Сейчас проверку не начать: PANO не следит за мониторами."
    }

    /// Подсказка к группе «Окна».
    public static func windows(status: RestoreStatus, context: ActionContext) -> String? {
        switch status {
        case .failed(.displayLayer): return "Окна ждут, пока PANO снова начнёт следить за мониторами"
        case .failed(.storeCorrupt): return "Окна ждут, пока мониторы запомнят заново"
        case .failed(.displayApplyFailed): return "Окна ждут, пока мониторы встанут на места"
        case .failed(.axUnresponsive): return "macOS не отвечает на запросы к окнам"
        case .failed(.windowLayer(let reason)): return StatusPresenter.capitalized(reason)
        default: break
        }
        if context.displayBusy { return "Подождите: мониторы ещё меняются" }
        if context.windowsBusy { return "Идёт возврат окон — подождите" }
        switch context.permission {
        case .notGranted: return "Нужен «Универсальный доступ» — откройте «Права»"
        case .grantedToEarlierBuild: return "macOS забыла разрешение — откройте «Права»"
        case .granted, .unknown: break
        }
        if !context.setIsComplete { return "Окна запоминаются и возвращаются, когда все мониторы на месте" }
        if !context.hasWindowProfile { return "Окна для этого набора ещё не запомнены" }
        return nil
    }
}
