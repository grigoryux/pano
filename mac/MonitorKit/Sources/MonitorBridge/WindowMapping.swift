import Foundation
import MonitorFeatures
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Перевод значений слоя окон в значения для окна программы. Чистые функции.
//
// Имя `WindowStatus` есть и у слоя окон, и у окна программы, поэтому тут оно всегда с именем модуля:
// `MonitorWindows.WindowStatus` — что говорит слой, `MonitorFeatures.WindowStatus` — что видит владелец.
// ⛔ Ни в одном значении нет имён приложений и заголовков окон: только числа и причины словами. Единственное исключение —
// идентификатор пакета приложения у призрака окна, у «приложений по экранам», у окон профиля (картинка карточки) и у невернувшихся
// окон («Не вернула N окон»): он нужен окну, чтобы взять у системы значок и имя программы, и живёт в памяти. В журнал, в файлы
// раскладок и в тексты он не попадает (проверяет PrivacyPipelineTests); файл окон `windows.json` хранит его в записях окон с самого
// начала — это файл самого слоя.
// ═══════════════════════════════════════════════════════════════════════════════

enum WindowMapping {
    // MARK: Состояние

    /// Итог последнего прохода, в котором что-то произошло (окна сдвинуты или отказались двигаться). Проход-проверка, который
    /// нашёл всё на месте, прежний итог не затирает: иначе «вернула 9 окон» исчезало бы через три секунды.
    static func isEventful(_ summary: RestoreSummary) -> Bool {
        !summary.dryRun && !summary.aborted && summary.moved + summary.clamped + summary.refused + summary.unresponsive > 0
    }

    static func layerState(_ status: MonitorWindows.WindowStatus, lastReal: RestoreSummary?) -> WindowLayerState {
        let shown: MonitorFeatures.WindowStatus
        if status.storeReadOnly {
            shown = .unavailable(reason: "файл окон записан более новой версией PANO")
        } else if let progress = status.restoring {
            shown = .restoring(done: progress.done, total: progress.total)
        } else if let last = lastReal {
            let placed = last.moved + last.clamped
            let reasons = reasons(of: last)
            // «Из скольких»: вернули плюс всё, что не вернулось (отказы, молчащие приложения, ждущие окна, свёрнутые и на весь экран).
            let total = placed + reasons.reduce(0) { $0 + $1.count }
            shown = .restored(placed: placed, total: total, reasons: reasons, at: last.at)
        } else {
            shown = .idle
        }
        return WindowLayerState(
            status: shown,
            counts: WindowCounts(seen: status.seenWindows ?? 0, known: status.knownWindows ?? 0, saved: status.profileRecords),
            hasProfile: status.profileRecords > 0,
            canUndo: status.canUndo,
            desksRevision: status.desksRevision,
            confirmedSetID: status.fingerprint)
    }

    /// «Призрак» окна на холсте по записи слоя окон. Номер записи непрозрачный: имени приложения и заголовка в нём нет;
    /// идентификатор пакета приложения идёт только в значок.
    static func ghost(_ record: GhostRecord) -> WindowGhost {
        let state: WindowGhost.State = switch record.state {
        case .inPlace: .inPlace
        case .willMove: .willMove
        case .waiting: .waiting
        }
        return WindowGhost(
            id: record.id, slot: record.slot, fraction: record.frac, state: state, isPinned: record.isPinned, bundleID: record.bundleID,
            desktopID: record.desktopID)
    }

    // MARK: Рабочие столы

    /// Рабочие столы для окна по тому, что знает слой окон: источник (точно — ответ системы; приблизительно — файл настроек; нет),
    /// столы каждого экрана по порядку Mission Control (номер обычного стола, во весь экран, открытый) с приложениями, «на всех
    /// столах», «стол неизвестен» и окна для холста. Экраны идут по месту, порядок приложений и окон задал слой — переводчик его не
    /// меняет. Идентификатор пакета идёт только в значок, ключ стола — только в выбор стола; номер окна — непрозрачная строка.
    static func desks(_ report: DesksReport) -> DesksSnapshot {
        let source: DesktopsSource = switch report.source {
        case .exact: .exact
        case .file: .approximate
        case .none: .none
        }
        let screens = report.screens.sorted { $0.slot < $1.slot }.map { screen in
            ScreenDesktops(
                slot: screen.slot,
                desktops: screen.desktops.map { desk in
                    DesktopOnScreen(
                        id: desk.id, kind: desk.isFullScreen ? .fullScreen : .regular(number: desk.number), isCurrent: desk.isCurrent,
                        apps: desk.apps.map(appOnScreen))
                },
                everywhere: screen.everywhere.map(appOnScreen),
                unknown: screen.unknown.map(appOnScreen),
                sharedAcrossScreens: screen.sharedAcrossScreens)
        }
        let windows = report.windows.map { window in
            DeskWindow(
                id: String(window.number), slot: window.slot, frame: window.frame, desktopID: window.desktopID, bundleID: window.bundleID,
                order: window.order, misplacedGhostID: window.misplacedGhostID)
        }
        return DesksSnapshot(source: source, screens: screens, windows: windows, unseenMisplaced: report.unseenMisplaced)
    }

    private static func appOnScreen(_ count: AppCount) -> AppOnScreen {
        AppOnScreen(bundleID: count.bundleID, windows: count.windows)
    }

    /// Причины, по которым окна итога не вернулись, по числам слоя окон.
    static func reasons(of summary: RestoreSummary) -> [PartialReason] {
        reasons(
            pending: summary.pendingReasons, skipped: summary.skippedReasons, refused: summary.refused, unresponsive: summary.unresponsive,
            desktops: summary.pendingDesktops)
    }

    // MARK: Профили окон

    /// Что записано для каждого набора экранов: сколько окон закреплено и в «последнем удачном» снимке и когда. Ключ — отпечаток набора
    /// (тот же, что у раскладки), поэтому окно склеивает раскладку и окна одного набора в одну строку.
    /// Расстановки набора — по порядку создания, выбранная отмечена, у каждой — её окна для картинки карточки (место, доли экрана — те же,
    /// что у призрака, — приложение для значка, во весь экран, свёрнуто, стол); «закреплено» (`pinnedCount`, `pinnedAt`, `pinnedDesktops`) —
    /// выбранной расстановки; места — где стоят окна всех расстановок (по ним окно решает, подойдут ли они новым мониторам). Имя
    /// расстановки — текст владельца: оно идёт только окну (из `windows.json`), в журнал не попадает.
    static func profileInfos(_ document: WindowsDocument) -> [WindowProfileInfo] {
        document.profiles.values.map { profile in
            WindowProfileInfo(
                setID: profile.fingerprint,
                pinnedCount: profile.pinned.map(\.count),
                pinnedAt: profile.pinnedAt,
                lastGoodCount: profile.lastGood.isEmpty ? nil : profile.lastGood.count,
                lastGoodAt: profile.lastGood.isEmpty ? nil : profile.lastGoodAt,
                pinnedDesktops: desktopCount(profile.pinned ?? []),
                arrangements: profile.arrangements.map { arrangement in
                    ArrangementInfo(
                        id: arrangement.id, name: arrangement.name, windows: arrangement.records.map(arrangementWindow),
                        desktops: desktopCount(arrangement.records), savedAt: arrangement.savedAt,
                        isActive: arrangement.id == profile.activeArrangementID)
                },
                slots: Set(profile.arrangements.flatMap { $0.records.map(\.placement.slot) }).sorted())
        }.sorted { $0.setID < $1.setID }
    }

    /// Окно расстановки для картинки карточки: номер записи — непрозрачной строкой, место и доли экрана — как у призрака окна.
    static func arrangementWindow(_ record: WindowRecord) -> ArrangementWindow {
        ArrangementWindow(
            id: record.id.uuidString, slot: record.placement.slot, fraction: record.placement.frac, bundleID: record.bundleID,
            isFullScreen: record.isFullScreen, isMinimized: record.isMinimized, desktopID: record.desktopID)
    }

    /// На скольких разных рабочих столах лежат записи («9 окон на 3 столах»); `nil` — ни у одной записи стол не известен.
    static func desktopCount(_ records: [WindowRecord]) -> Int? {
        let desktops = Set(records.compactMap(\.desktopID))
        return desktops.isEmpty ? nil : desktops.count
    }

    // MARK: Отчёты

    /// Итог «Применить окна» (в том числе сухой прогон) по отчёту слоя.
    static func restoreReport(_ report: RestoreReport, dryRun: Bool) -> WindowRestoreReport {
        let refusal: String?
        switch report.outcome {
        case .applied, .dryRun: refusal = nil
        case .noProfile: refusal = "окна для этих мониторов ещё не запомнены"
        case .noPermission: refusal = "нужен доступ к окнам"
        case .displaysNotVerified: refusal = notSettled
        case .aborted where report.desktopChanged:
            refusal = "рабочий стол сменился посреди поиска окон — ничего не сдвинуто, нажмите «Вернуть» ещё раз"
        case .aborted: refusal = "мониторы изменились во время возврата окон — повторите"
        case .busy: refusal = "возврат окон уже идёт — подождите"
        }
        if let refusal { return WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, refusal: refusal) }
        return WindowRestoreReport(
            dryRun: dryRun,
            planned: report.wouldMove,
            moved: report.moved + report.clamped,
            reasons: reasons(plan: report.plan, refused: report.refused, unresponsive: report.unresponsive),
            missing: missing(report.missed))
    }

    /// Невернувшиеся окна по одному — те же причины, что у чисел (`reasons`): по порядку причин окна (`PartialReason.Kind`), окна
    /// неоткрытых столов — по номеру стола, дальше по приложению и номеру записи (одно и то же решение при каждом расчёте).
    static func missing(_ missed: [MissedRecord]) -> [MissingWindow] {
        let order = Dictionary(uniqueKeysWithValues: PartialReason.Kind.allCases.enumerated().map { ($0.element, $0.offset) })
        return missed.map(missingWindow).sorted { lhs, rhs in
            let left = (order[lhs.kind] ?? 0, lhs.desktop ?? 0, lhs.bundleID, lhs.id)
            let right = (order[rhs.kind] ?? 0, rhs.desktop ?? 0, rhs.bundleID, rhs.id)
            return left < right
        }
    }

    /// Окно, которое проход не вернул: причина — как у чисел. Стол — только у окна неоткрытого стола с известным номером.
    static func missingWindow(_ missed: MissedRecord) -> MissingWindow {
        let kind: PartialReason.Kind
        switch missed.reason {
        case .pending(let reason): kind = self.kind(of: reason)
        case .skipped(.minimized), .skipped(.fullScreen): kind = .minimizedOrFullscreen
        case .skipped: kind = .couldNotMove  // исчерпаны попытки (стоящих на месте сюда слой не кладёт)
        case .move(.appUnresponsive): kind = .appNotResponding
        case .move: kind = .couldNotMove
        }
        let desktop = missed.reason == .pending(.otherDesktop) ? missed.desktop?.number : nil
        return MissingWindow(id: missed.recordID.uuidString, bundleID: missed.bundleID, kind: kind, desktop: desktop)
    }

    /// Причины по плану и итогу перемещений: что не вернулось и почему.
    static func reasons(plan: RestorePlan?, refused: Int, unresponsive: Int) -> [PartialReason] {
        var pending: [PendingReason: Int] = [:]
        var desktops: [PendingDesktop: Int] = [:]
        for record in plan?.pending ?? [] {
            pending[record.reason, default: 0] += 1
            if record.reason == .otherDesktop, let desktop = record.desktop { desktops[desktop, default: 0] += 1 }
        }
        var skipped: [PlanSkipReason: Int] = [:]
        for skip in plan?.skipped ?? [] { skipped[skip.reason, default: 0] += 1 }
        return reasons(pending: pending, skipped: skipped, refused: refused, unresponsive: unresponsive, desktops: desktops)
    }

    /// Окна неоткрытых столов («на столе N», только у точного источника) — по одной причине на стол, с номером стола и местом экрана,
    /// которому стол принадлежит сейчас; в общий «другой стол» они не попадают (без двойной причины).
    static func reasons(
        pending: [PendingReason: Int], skipped: [PlanSkipReason: Int], refused: Int, unresponsive: Int, desktops: [PendingDesktop: Int] = [:]
    ) -> [PartialReason] {
        var counts: [PartialReason.Kind: Int] = [:]
        for (reason, count) in pending where reason != .otherDesktop { counts[kind(of: reason), default: 0] += count }
        let orphaned = (pending[.otherDesktop] ?? 0) - desktops.values.reduce(0, +)
        if orphaned > 0 { counts[.otherSpace, default: 0] += orphaned }  // стол не назван — прежний «другой стол»
        for (reason, count) in skipped {
            switch reason {
            case .minimized, .fullScreen: counts[.minimizedOrFullscreen, default: 0] += count
            case .attemptLimit: counts[.couldNotMove, default: 0] += count
            case .alreadyInPlace, .ownerOverridden: break  // не «не вернулось»: окно стоит на месте или владелец поставил его сам
            }
        }
        if refused > 0 { counts[.couldNotMove, default: 0] += refused }
        if unresponsive > 0 { counts[.appNotResponding, default: 0] += unresponsive }
        let perDesktop = desktops
            .sorted { ($0.key.slot, $0.key.number, $0.key.id) < ($1.key.slot, $1.key.number, $1.key.id) }
            .map { PartialReason(.otherSpace, $0.value, desktop: DesktopRef(number: $0.key.number, slot: $0.key.slot)) }
        var result: [PartialReason] = []
        for kind in PartialReason.Kind.allCases {
            if let count = counts[kind] { result.append(PartialReason(kind, count)) }
            if kind == .otherSpace { result += perDesktop }
        }
        return result
    }

    static func kind(of reason: PendingReason) -> PartialReason.Kind {
        switch reason {
        case .appNotRunning: .appNotRunning
        case .windowNotVisible, .otherDesktop: .otherSpace
        case .noMatch: .windowNotFound
        case .appUnresponsive: .appNotResponding
        case .displayMissing: .displayMissing
        }
    }

    /// Слой окон ждёт, пока набор мониторов подтвердится: для человека мониторы ещё меняются.
    static let notSettled = "мониторы ещё меняются — повторите через несколько секунд"

    /// Итог «Запомнить окна для этого набора».
    static func saveResult(_ report: SaveReport) -> ActionResult {
        switch report.outcome {
        case .saved: .done(count: report.records)
        case .nothingToSave: .refused("нет окон, которые можно запомнить, — откройте нужные программы")
        case .noPermission: .refused("нужен доступ к окнам")
        case .displaysNotVerified: .refused(notSettled)
        case .captureClosed: .refused("мониторы или окна ещё встают на места — повторите через несколько секунд")
        case .readOnlyStore: .failed("файл окон записан более новой версией PANO")
        case .aborted where report.desktopChanged:
            .failed("рабочий стол сменился, пока окна запоминались — нажмите «Запомнить» ещё раз")
        case .aborted: .failed("мониторы изменились, пока окна запоминались — повторите")
        case .nameTooLong: .refused("имя длиннее \(WindowArrangement.maximumNameLength) знаков")
        case .notWritten: .failed("не удалось записать файл окон — ничего не запомнено")
        case .arrangementGone: .failed("профиль удалили, пока окна запоминались — ничего не запомнено")
        }
    }

    /// Итог «Новый профиль»: как у «Запомнить», плюс отказ по имени; стол сменился во время опроса — «повторите».
    static func newArrangementResult(_ report: SaveReport) -> ActionResult {
        switch report.outcome {
        case .nameTooLong: .refused("имя длиннее \(WindowArrangement.maximumNameLength) знаков")
        case .aborted where report.desktopChanged: .failed("рабочий стол сменился, пока окна запоминались — повторите")
        default: saveResult(report)
        }
    }

    /// Итог «Взять» (перенос профилей прежних мониторов): перенесено — сколько профилей; отказ — коротко, словами для человека.
    static func adoptionResult(_ report: AdoptReport) -> ActionResult {
        switch report.outcome {
        case .adopted: .done(count: report.arrangements)
        case .displaysNotVerified: .refused(notSettled)
        case .sameSet: .nothingToDo
        case .targetHasArrangements: .refused("у этих мониторов уже есть свои профили")
        case .placesDoNotMatch: .refused("мониторы не совпадают с прежними — профили не подойдут")
        case .sourceNotFound: .failed("профили прежних мониторов не найдены")
        case .readOnlyStore: .failed("файл окон записан более новой версией PANO")
        case .notWritten: .failed("не удалось записать файл окон — ничего не перенесено")
        case .aborted: .failed("мониторы изменились — повторите")
        }
    }

    /// Итог выбора, переименования и удаления профиля.
    static func arrangementResult(_ outcome: ArrangementOutcome) -> ActionResult {
        switch outcome {
        case .done: .done()
        case .unchanged: .nothingToDo
        case .notFound: .failed("профиль не найден")
        case .emptyName: .refused("имя пустое")
        case .nameTooLong: .refused("имя длиннее \(WindowArrangement.maximumNameLength) знаков")
        case .readOnlyStore: .failed("файл окон записан более новой версией PANO")
        case .notWritten: .failed("не удалось записать файл окон — ничего не изменилось")
        }
    }

    /// Итог «Отменить».
    static func undoResult(_ report: UndoReport) -> ActionResult {
        switch report.outcome {
        case .undone:
            return .done(count: report.restored, message: undoText(report))
        case .nothingToUndo: return .nothingToDo
        case .noPermission: return .refused("нужен доступ к окнам")
        case .busy: return .refused("возврат окон ещё идёт — подождите")
        case .displaysNotVerified: return .refused(notSettled)
        case .aborted: return .failed("мониторы изменились во время отмены — повторите")
        }
    }

    private static func undoText(_ report: UndoReport) -> String? {
        let left = report.skipped + report.failed
        guard left > 0 else { return nil }
        return "Отменено \(report.restored); \(left) не тронуто: окно с тех пор двигали или его уже нет"
    }
}
