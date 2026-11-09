import CoreGraphics
import Foundation
import MonitorCore

// Значения, которыми координатор окон разговаривает с остальной программой: режим, настройки, статус, отчёты.
// В статусе и отчётах только числа и перечисления — ни имён приложений, ни заголовков окон. Идентификатор пакета приложения есть
// лишь у призрака окна и у рабочих столов для окна программы (`DesksReport`): он нужен окну для значка и живёт в памяти.

/// Что делает координатор, когда восстановление запускается само.
public enum WindowMode: String, Sendable, Equatable, Codable {
    /// По умолчанию: считает план и пишет в журнал `window.shadow {would_move, pending, skipped}`, ничего не двигает.
    /// Первые дни программа работает только так: владелец сверяет журнал со своими действиями.
    case shadow
    /// Применяет план. Включает владелец.
    case active
}

/// Настройки координатора. Значения по умолчанию взяты из плана; условия снимка (20/10/30/120 с, 2/5 с) лежат в
/// `CaptureGate` и `CaptureCadence`.
public struct WindowSettings: Sendable, Equatable {
    /// Сколько ждать после подтверждения набора экранов, прежде чем читать окна и строить план.
    public var restoreSettleDelay: Duration = .seconds(1)
    /// Через сколько после применения проверить, что окна остались на местах.
    public var verificationDelay: Duration = .seconds(3)
    /// Предел применений на одну запись за одну эпоху экранов.
    public var maximumAppliesPerEpoch = 3
    /// Если окно ушло с места, куда мы его поставили, раньше этого срока и без перетаскивания мышью — это сделала
    /// система или приложение, и мы ставим его снова; позже — это владелец, и мы оставляем всё как есть.
    public var systemSettleWindow: Duration = .seconds(10)
    public var permissionRecheckWhenTrusted: Duration = .seconds(60)
    public var permissionRecheckWhenUntrusted: Duration = .seconds(10)
    /// Сколько ждём ответа одного перемещения: зависший порт не должен держать проход (и закрытые условия снимка) вечно.
    public var moveDeadline: Duration = .seconds(10)
    /// Период дешёвой сводки оконного сервера.
    public var tickInterval: Duration = .seconds(2)
    /// Через сколько после смены рабочего стола столы перечитываются ещё раз (первый раз — сразу): за время анимации перехода
    /// оконный сервер ещё не всё переложил. Пачка переключений склеивается в один такой пересчёт после последнего.
    public var spaceSettleDelay: Duration = .milliseconds(500)
    /// Сколько раз подряд автоматический проход откладывается из-за смены открытого стола во время опроса (повтор — через
    /// `spaceSettleDelay`). Дальше — не повторяем сами: отложенные ждут обычных поводов (смена стола, запуск приложения, пробуждение),
    /// а «Вернуть» работает всегда. Предел — против бесконечного опроса Accessibility, если раскладка столов «мигает».
    public var maximumDesktopPostponements = 5
    /// Через сколько правка «последнего хорошего» сдвигает прежнее поколение.
    public var generationRollInterval: TimeInterval = 30 * 60

    public init() {}
}

public enum CaptureState: Sendable, Equatable {
    case open
    case closed([CaptureBlock])
}

/// Итог последнего прохода восстановления (числа).
public struct RestoreSummary: Sendable, Equatable {
    public var at: Date
    /// `verified` — после подтверждения набора, `pending` — повтор отложенных, `verification` — проверка после
    /// применения, `manual` — по кнопке владельца.
    public var origin: String
    public var dryRun: Bool
    public var wouldMove: Int
    public var moved: Int
    public var clamped: Int
    public var refused: Int
    public var unresponsive: Int
    public var skipped: Int
    public var pending: Int
    public var aborted: Bool
    /// Почему записи не вернулись, по причинам (только числа): отложенные (`pending`) и пропущенные (`skipped`).
    public var pendingReasons: [PendingReason: Int]
    public var skippedReasons: [PlanSkipReason: Int]
    /// Отложенные «на столе N» — сколько записей ждёт каждый неоткрытый стол (место, номер; ключ стола — только память).
    public var pendingDesktops: [PendingDesktop: Int]

    public init(
        at: Date, origin: String, dryRun: Bool, wouldMove: Int = 0, moved: Int = 0, clamped: Int = 0, refused: Int = 0,
        unresponsive: Int = 0, skipped: Int = 0, pending: Int = 0, aborted: Bool = false,
        pendingReasons: [PendingReason: Int] = [:], skippedReasons: [PlanSkipReason: Int] = [:], pendingDesktops: [PendingDesktop: Int] = [:]
    ) {
        self.at = at
        self.origin = origin
        self.dryRun = dryRun
        self.wouldMove = wouldMove
        self.moved = moved
        self.clamped = clamped
        self.refused = refused
        self.unresponsive = unresponsive
        self.skipped = skipped
        self.pending = pending
        self.aborted = aborted
        self.pendingReasons = pendingReasons
        self.skippedReasons = skippedReasons
        self.pendingDesktops = pendingDesktops
    }
}

/// Ход возврата окон: сколько перемещений из запланированных уже сделано (успешно или нет).
public struct RestoreProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// Состояние слоя окон для интерфейса: только числа и перечисления.
public struct WindowStatus: Sendable, Equatable {
    public var mode: WindowMode
    public var permission: Bool
    /// Номер подтверждённой эпохи экранов; `nil`, пока набор не подтверждён.
    public var epoch: Int?
    public var capture: CaptureState
    /// Сколько записей в слое, который пойдёт в восстановление.
    public var profileRecords: Int
    public var hasPinned: Bool
    public var pendingCount: Int
    public var lastRestore: RestoreSummary?
    /// Файл профилей записан более новой сборкой: записи не сохраняются.
    public var storeReadOnly: Bool
    /// Сколько окон видит Accessibility и сколько знает оконный сервер по последнему опросу (`nil`, пока опроса не было).
    public var seenWindows: Int?
    public var knownWindows: Int?
    /// Есть что отменять: журнал отмены последнего возврата в этом наборе экранов не пуст.
    public var canUndo: Bool
    /// Идёт возврат окон: `done` из `total` перемещений (публикуется при каждом перемещении); `nil` — возврат не идёт.
    public var restoring: RestoreProgress?
    /// Отпечаток подтверждённого набора экранов (тот же ключ, что у профилей); `nil`, пока набор не подтверждён. Номер эпохи для
    /// «тот же ли это набор» не годится: он растёт на каждое подтверждение, в том числе повторное подтверждение того же набора.
    public var fingerprint: String?
    /// Растёт при каждой смене того, что слой знает о рабочих столах (`desks()`): сменился открытый стол, появилось окно, переставили
    /// столы. Окно программы перечитывает столы по этому числу, а не по часам.
    public var desksRevision: Int

    public init(
        mode: WindowMode = .shadow, permission: Bool = false, epoch: Int? = nil, capture: CaptureState = .closed([.displaysUnknown]),
        profileRecords: Int = 0, hasPinned: Bool = false, pendingCount: Int = 0, lastRestore: RestoreSummary? = nil, storeReadOnly: Bool = false,
        seenWindows: Int? = nil, knownWindows: Int? = nil, canUndo: Bool = false, restoring: RestoreProgress? = nil,
        fingerprint: String? = nil, desksRevision: Int = 0
    ) {
        self.mode = mode
        self.permission = permission
        self.epoch = epoch
        self.capture = capture
        self.profileRecords = profileRecords
        self.hasPinned = hasPinned
        self.pendingCount = pendingCount
        self.lastRestore = lastRestore
        self.storeReadOnly = storeReadOnly
        self.seenWindows = seenWindows
        self.knownWindows = knownWindows
        self.canUndo = canUndo
        self.restoring = restoring
        self.fingerprint = fingerprint
        self.desksRevision = desksRevision
    }
}

/// Что показывает «призрак» окна на холсте. Берётся из ПОСЛЕДНЕГО плана восстановления (или опроса): новых опросов окон
/// для этого не делается.
public enum GhostState: String, Sendable, Equatable, CaseIterable {
    /// Окно стоит там, где записано (в том числе когда план его не трогает: владелец сдвигал, но окно у цели).
    case inPlace
    /// Окно стоит не там: восстановление сдвинет его сюда.
    case willMove
    /// Сейчас окно не вернуть: нет экрана, приложение не запущено, окно на другом столе, свёрнуто или во весь экран,
    /// владелец сдвинул его сам или исчерпан предел попыток (и окно не у цели). Так же показывается запись, которой план
    /// ещё не касался.
    case waiting
}

/// Запись активного слоя профиля текущего набора экранов — «призрак» окна на холсте. Числа, перечисления и идентификатор пакета
/// приложения (по нему окно программы берёт у системы значок): ни имени приложения, ни заголовка окна.
public struct GhostRecord: Sendable, Equatable, Identifiable {
    /// Номер записи (`WindowRecord.id` строкой): им же окно просит перенести призрака (`movePlacement`).
    public var id: String
    public var slot: SlotID
    /// Положение в долях экрана своего слота (ось Y вниз): x, y, ширина, высота.
    public var frac: CGRect
    /// Запись из закреплённого снимка (иначе из «последнего хорошего»).
    public var isPinned: Bool
    public var state: GhostState
    /// Идентификатор пакета приложения записи (`WindowRecord.bundleID`). Нужен только значку в окне программы и живёт в памяти:
    /// в журнал, статус и новые файлы он не попадает.
    public var bundleID: String
    /// Стол записи (`WindowRecord.desktopID`); `nil` — неизвестен.
    public var desktopID: String?

    public init(id: String, slot: SlotID, frac: CGRect, isPinned: Bool, state: GhostState, bundleID: String, desktopID: String? = nil) {
        self.id = id
        self.slot = slot
        self.frac = frac
        self.isPinned = isPinned
        self.state = state
        self.bundleID = bundleID
        self.desktopID = desktopID
    }
}

/// Сколько окон приложения лежит на столе или экране. Идентификатор пакета нужен только значку в окне программы: он живёт в памяти
/// и ни в журнал, ни в статус, ни в файлы не попадает.
public struct AppCount: Sendable, Equatable {
    public var bundleID: String
    public var windows: Int

    public init(bundleID: String, windows: Int) {
        self.bundleID = bundleID
        self.windows = windows
    }
}

public struct RestoreReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case applied
        case dryRun
        case noProfile
        case noPermission
        case displaysNotVerified
        /// Пришла новая фаза экранов, проход прерван.
        case aborted
        /// Другой проход ещё идёт.
        case busy
    }

    public var outcome: Outcome
    /// План (для сухого прогона — то, что «сдвинула бы»; для применения — то, что было запланировано).
    public var plan: RestorePlan?
    public var moved = 0
    public var clamped = 0
    public var refused = 0
    public var unresponsive = 0
    /// Перемещения плана, которые не удались: приложение отказалось или не ответило (по записям; числа — `refused`, `unresponsive`).
    public var failedMoves: [FailedMove] = []
    /// `.aborted` потому, что открытый рабочий стол сменился за время опроса настоящего прохода: окна опроса — с разных столов, пары
    /// по столам ненадёжны, и ничего не сдвинуто (автоматический проход повторится сам через `spaceSettleDelay`).
    public var desktopChanged: Bool

    public init(outcome: Outcome, plan: RestorePlan? = nil, desktopChanged: Bool = false) {
        self.outcome = outcome
        self.plan = plan
        self.desktopChanged = desktopChanged
    }

    public var wouldMove: Int { plan?.wouldMove ?? 0 }

    /// Окна записей, которые этот проход не вернул, и почему — по одному на запись: отложенные (программа закрыта, окно на другом столе,
    /// монитора нет…), пропущенные (свёрнуто, во весь экран, исчерпаны попытки) и не сдвинувшиеся. «Уже на месте» и «владелец сдвинул сам»
    /// сюда не входят: окно стоит, где стоит, по праву. Те же записи, что считает итог прохода числами (`RestoreSummary`).
    /// ⛔ Только память: в журнал, статус и файлы идут лишь числа.
    public var missed: [MissedRecord] {
        let pending = (plan?.pending ?? []).map {
            MissedRecord(recordID: $0.recordID, bundleID: $0.bundleID, reason: .pending($0.reason), desktop: $0.desktop)
        }
        let skipped = (plan?.skipped ?? []).filter(\.reason.leavesWindowBehind).map {
            MissedRecord(recordID: $0.recordID, bundleID: $0.bundleID, reason: .skipped($0.reason))
        }
        let failed = failedMoves.map { MissedRecord(recordID: $0.recordID, bundleID: $0.bundleID, reason: .move($0.outcome)) }
        return pending + skipped + failed
    }
}

/// Перемещение из плана, которое не удалось (отказ приложения или молчание): чья запись и чем кончилось.
public struct FailedMove: Sendable, Equatable {
    public var recordID: UUID
    public var bundleID: String
    public var outcome: MoveOutcome

    public init(recordID: UUID, bundleID: String, outcome: MoveOutcome) {
        self.recordID = recordID
        self.bundleID = bundleID
        self.outcome = outcome
    }
}

/// Окно записи, которое проход не вернул, и почему (`RestoreReport.missed`). Идентификатор пакета нужен окну программы только для
/// значка и имени программы — в памяти; в журнал, статус и файлы он отсюда не попадает.
public struct MissedRecord: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Запись отложена: окна сейчас не вернуть (программа закрыта, окно на другом столе, монитора нет…).
        case pending(PendingReason)
        /// План её пропустил: свёрнуто, во весь экран, исчерпаны попытки.
        case skipped(PlanSkipReason)
        /// Перемещение не удалось: приложение отказалось или не ответило.
        case move(MoveOutcome)
    }

    public var recordID: UUID
    public var bundleID: String
    public var reason: Reason
    /// Для «на неоткрытом столе»: на каком столе ждёт окно (номер знает только точный источник столов).
    public var desktop: PendingDesktop?

    public init(recordID: UUID, bundleID: String, reason: Reason, desktop: PendingDesktop? = nil) {
        self.recordID = recordID
        self.bundleID = bundleID
        self.reason = reason
        self.desktop = desktop
    }
}

extension PlanSkipReason {
    /// Пропуск значит «окно не вернулось»: свёрнуто, во весь экран, исчерпаны попытки. «Уже на месте» и «владелец сдвинул сам» — нет.
    public var leavesWindowBehind: Bool {
        switch self {
        case .minimized, .fullScreen, .attemptLimit: true
        case .alreadyInPlace, .ownerOverridden: false
        }
    }
}

public struct SaveReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case saved
        case nothingToSave
        case noPermission
        case displaysNotVerified
        /// Автоматический снимок сейчас запрещён условиями.
        case captureClosed([CaptureBlock])
        /// Файл профилей записан более новой сборкой: сохранить нельзя.
        case readOnlyStore
        case aborted
        /// «Запомнить как новую»: имя длиннее `WindowArrangement.maximumNameLength` знаков.
        case nameTooLong
        /// Файл окон не записался: ничего не запомнено (в памяти всё как было).
        case notWritten
        /// Расстановку, которую запоминали, удалили, пока шёл опрос окон: ничего не запомнено.
        case arrangementGone
    }

    public var outcome: Outcome
    public var records: Int
    /// `.aborted` потому, что открытый рабочий стол сменился за время опроса (окна опроса — с разных столов).
    public var desktopChanged: Bool

    public init(outcome: Outcome, records: Int = 0, desktopChanged: Bool = false) {
        self.outcome = outcome
        self.records = records
        self.desktopChanged = desktopChanged
    }
}

public struct UndoReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case undone
        /// Журнала нет, или он записан при другом наборе экранов (по его координатам возвращать нельзя).
        case nothingToUndo
        case noPermission
        case busy
        case displaysNotVerified
        /// Пришла новая фаза экранов, отмена прервана.
        case aborted
    }

    public var outcome: Outcome
    public var restored = 0
    /// Окно с тех пор двигали, или его уже нет: возвращать не стали.
    public var skipped = 0
    public var failed = 0

    public init(outcome: Outcome) {
        self.outcome = outcome
    }
}

/// Итог «Перенести»: расстановки прежнего набора экранов — копиями в подтверждённый набор, у которого своих расстановок нет.
public struct AdoptReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case adopted
        /// Набор экранов не подтверждён: переносить некуда.
        case displaysNotVerified
        /// Файл окон записан более новой сборкой: менять нельзя.
        case readOnlyStore
        /// Просили перенести с того же набора, что подключён сейчас.
        case sameSet
        /// У прежнего набора нет расстановок или нет той, которую просили выбрать.
        case sourceNotFound
        /// У подключённого набора уже есть свои расстановки: перенос их не заменяет и не дублирует.
        case targetHasArrangements
        /// Меньше двух мест записей прежнего набора есть среди подключённых экранов: расстановки не подойдут.
        case placesDoNotMatch
        /// Пока читались столы, сменилась фаза экранов (или система уснула): ничего не перенесено.
        case aborted
        /// Файл окон не записался: ничего не перенесено (в памяти всё как было).
        case notWritten
    }

    public var outcome: Outcome
    /// Сколько расстановок перенесено.
    public var arrangements: Int
    /// Расстановка, выбранная после переноса: копия той, что просили, иначе копия выбранной у прежнего набора.
    public var selectedID: String?

    public init(outcome: Outcome, arrangements: Int = 0, selectedID: String? = nil) {
        self.outcome = outcome
        self.arrangements = arrangements
        self.selectedID = selectedID
    }
}

/// Итог выбора, переименования и удаления расстановки.
public enum ArrangementOutcome: Sendable, Equatable {
    case done
    /// Менять нечего: эта расстановка уже выбрана или имя то же.
    case unchanged
    /// Такой расстановки нет ни у одного набора экранов.
    case notFound
    /// Имя пустое после обрезки пробелов.
    case emptyName
    /// Имя длиннее `WindowArrangement.maximumNameLength` знаков.
    case nameTooLong
    /// Файл окон записан более новой сборкой: менять нельзя.
    case readOnlyStore
    /// Файл окон не записался: ничего не изменилось.
    case notWritten
}
