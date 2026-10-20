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
        if !context.hasLayoutProfile { return "Для этого набора экранов ничего не сохранено" }
        if !context.setIsComplete { return "Набор неполный — применять раскладку рано" }
        return nil
    }

    /// Подсказка к группе «Окна».
    public static func windows(status: RestoreStatus, context: ActionContext) -> String? {
        switch status {
        case .failed(.displayLayer), .failed(.storeCorrupt): return "Окна ждут, пока заработает слой экранов"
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
