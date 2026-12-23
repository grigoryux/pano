import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Общее состояние программы одним значением: его показывают значок в строке меню и крупная строка наверху
// окна и панели. Состояния слоёв экранов и окон и право «Универсальный доступ» сводятся сюда чистой функцией
// `RestoreStatus.derive` — её порядок и проверяют тесты.
// ═══════════════════════════════════════════════════════════════════════════════

/// Чем плох доступ к окнам.
public enum PermissionIssue: Sendable, Equatable {
    case notGranted
    /// Выдано прежней сборке: раньше право было, а сейчас не действует (выключено либо включено для прежней сборки).
    case grantedToEarlierBuild
}

/// Что сломалось.
public enum RestoreFailure: Sendable, Equatable {
    /// Файл раскладок или окон повреждён и отложен в сторону.
    case storeCorrupt
    /// Accessibility не отвечает.
    case axUnresponsive
    /// Слой экранов не работает совсем («слой не подключён»): кнопки группы «Экраны» не нажимаются.
    case displayLayer(reason: String)
    /// Раскладку применить не удалось («macOS вернула свою раскладку», «система отказала на записи»). Слой жив: сохранить,
    /// показать разницу и применить снова можно — это и есть выход из такого состояния.
    case displayApplyFailed(reason: String)
    /// Слой окон.
    case windowLayer(reason: String)
}

public enum RestoreStatus: Sendable, Equatable {
    /// Без «Универсального доступа» окна не вернуть.
    case needsPermission(PermissionIssue)
    /// Всё на месте, слежу.
    case idle
    /// Экраны только что менялись, жду тишины.
    case settling
    /// Возвращаю: `done` из `total` (экранов при записи раскладки или окон при расстановке).
    case restoring(done: Int, total: Int)
    /// Вернула; `at` — когда.
    case applied(at: Date?)
    /// Автовосстановление выключено: программа только записывает в журнал, что сделала бы.
    case paused
    /// Слой экранов в режиме тени (автовосстановление у него выключено), а экраны стоят не так, как запомнено: `changes` экранов
    /// сдвинула бы. Призыв «Применить сейчас».
    case layoutDiffers(changes: Int)
    /// Подключено `have` экранов из `want`, недостающий не пришёл за срок ожидания. Призыв «Сохранить для этого набора».
    case incompleteSet(have: Int, want: Int)
    /// Набор неполный: есть `have` экранов из `want`, ждём с момента `since`.
    case assembling(have: Int, want: Int, since: Date)
    /// Окна вернулись не все.
    case partial(placed: Int, total: Int, reasons: [PartialReason])
    /// Для этого набора экранов ничего не сохранено — призыв «Сохранить».
    case noProfile
    case failed(RestoreFailure)
}

extension RestoreStatus {
    /// Ждём монитор набора или сдались ждать («Ждём TriFold-M», «Подключено 3 из 4»): тут «не узнан» точнее «не подключён».
    var waitsForMonitor: Bool {
        switch self {
        case .assembling, .incompleteSet: true
        default: false
        }
    }

    /// Уступает шагу настройки DisplayLink (без драйвера монитор не появится вовсе): спокойные, «не запомнено», «нужен доступ», ожидание,
    /// неполный набор и частичный возврат. Не уступают — работа, «стоят не так» и сбои.
    var yieldsToSetup: Bool {
        switch self {
        case .idle, .paused, .applied, .noProfile, .needsPermission, .assembling, .incompleteSet, .partial: true
        case .settling, .restoring, .layoutDiffers, .failed: false
        }
    }

    /// Уступает вопросу про второй вход монитора («TriFold-M подключён дважды»): спокойные, «не запомнено», «нужен доступ», частичный
    /// возврат, «стоят не так» и неполный набор — до решения второй вход мешает запомнить мониторы и поставить окна. Не уступают — работа
    /// (мониторы подключаются, ждём недостающий, возвращаю) и сбои: там второй вход ещё не главное.
    var yieldsToDuplicate: Bool {
        switch self {
        case .idle, .paused, .applied, .noProfile, .needsPermission, .partial, .layoutDiffers, .incompleteSet: true
        case .settling, .restoring, .assembling, .failed: false
        }
    }

    /// Спокойное состояние: ничего не ждём и не чиним — «Всё на месте» (в том числе после возврата и при выключенном «Возвращать
    /// после сна»).
    var isCalm: Bool {
        switch self {
        case .idle, .paused, .applied: true
        default: false
        }
    }
}

/// Всё, из чего складывается общее состояние.
public struct RestoreInputs: Sendable, Equatable {
    public var permission: PermissionState
    public var display: DisplayStatus
    public var windows: WindowStatus
    public var autoRestore: Bool

    public init(permission: PermissionState, display: DisplayStatus, windows: WindowStatus, autoRestore: Bool) {
        self.permission = permission
        self.display = display
        self.windows = windows
        self.autoRestore = autoRestore
    }
}

extension RestoreStatus {
    /// Сводит состояния слоёв и права в одно. Порядок (первое подходящее):
    /// 1. отказы (повреждённый файл, слой не работает, Accessibility молчит);
    /// 2. идёт работа: запись раскладки или окон → сбор набора → «экраны меняются»;
    /// 3. экраны стоят не так, как запомнено (слой экранов в режиме тени) или набор неполный и слой больше не ждёт;
    /// 4. нет права на окна;
    /// 5. окна вернулись не все;
    /// 6. для набора нет раскладки;
    /// 7. недавно вернули;
    /// 8. иначе — «выключено» (автовосстановление не включено) или «всё на месте».
    ///
    /// Работа стоит выше «нужен доступ»: сбор набора и запись раскладки не требуют Accessibility и быстро
    /// проходят — владельцу важнее видеть, что происходит, а запрос права от этого не исчезает.
    ///
    /// ⚠️ «Занято» из свёрнутого состояния выводить нельзя: отказы стоят выше работы, и отказ одного слоя спрятал бы, что другой
    /// слой в движении. Занятость каждого слоя кнопки берут из его собственного состояния (`ActionContext.displayBusy`/`windowsBusy`).
    public static func derive(_ input: RestoreInputs) -> RestoreStatus {
        switch input.display {
        case .storeCorrupt: return .failed(.storeCorrupt)
        case .unavailable(let reason): return .failed(.displayLayer(reason: reason))
        case .degraded(let reason): return .failed(.displayApplyFailed(reason: reason))
        default: break
        }
        switch input.windows {
        case .unavailable(let reason): return .failed(.windowLayer(reason: reason))
        case .axUnresponsive: return .failed(.axUnresponsive)
        default: break
        }

        if case .applying(let done, let total) = input.display { return .restoring(done: done, total: total) }
        if case .restoring(let done, let total) = input.windows { return .restoring(done: done, total: total) }
        if case .assembling(let have, let want, let since) = input.display {
            return .assembling(have: have, want: want, since: since)
        }
        if case .settling = input.display { return .settling }

        // Раскладку экранов можно поправить прямо сейчас (и без права на окна), поэтому «стоят не так» выше «нужен доступ».
        // «Стоят не так» слой выдаёт, только когда сам в режиме тени (см. стабилизатор): это его собственная истина, и флаг модели
        // её не прячет. Владелец включил переключатель — слой ещё мгновение говорит прежнее и принимает значение следом; окно в эту
        // секунду честно показывает «стоят не так» (безвредно), а не «всё на месте», когда слой так и не принял значение.
        if case .differs(let changes) = input.display { return .layoutDiffers(changes: changes) }
        if case .incomplete(let have, let want) = input.display { return .incompleteSet(have: have, want: want) }

        switch input.permission {
        case .notGranted: return .needsPermission(.notGranted)
        case .grantedToEarlierBuild: return .needsPermission(.grantedToEarlierBuild)
        case .granted, .unknown: break
        }

        if case .restored(let placed, let total, let reasons, _) = input.windows, !reasons.isEmpty || placed < total {
            return .partial(placed: placed, total: total, reasons: reasons)
        }
        if case .noProfile = input.display { return .noProfile }
        if case .applied(let at) = input.display { return .applied(at: at) }
        if case .restored(_, _, _, let at) = input.windows { return .applied(at: at) }
        return input.autoRestore ? .idle : .paused
    }

    /// Идёт ли работа, которую показывает общее состояние. Для кнопок не годится: отказы выше работы, и отказ одного слоя прячет
    /// занятость другого — кнопки берут занятость слоёв отдельно (`ActionContext.displayBusy`, `windowsBusy`).
    public var isBusy: Bool {
        switch self {
        case .settling, .assembling, .restoring: true
        default: false
        }
    }

    /// Зависит ли текст от времени (показывает «7 с»): тогда модели нужны секундные «тики». Остальные тексты
    /// от времени не зависят (время применения — «сегодня в 14:32», а не «5 мин назад»), и перерисовка по таймеру
    /// им не нужна.
    public var isTimeDependent: Bool {
        if case .assembling = self { return true }
        return false
    }
}
