import Foundation
import MonitorFeatures
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Перевод значений слоя окон в значения для окна программы. Чистые функции.
//
// Имя `WindowStatus` есть и у слоя окон, и у окна программы, поэтому тут оно всегда с именем модуля:
// `MonitorWindows.WindowStatus` — что говорит слой, `MonitorFeatures.WindowStatus` — что видит владелец.
// ⛔ Ни в одном значении нет имён приложений и заголовков окон: только числа и причины словами.
// ═══════════════════════════════════════════════════════════════════════════════

enum WindowMapping {
    // MARK: Состояние

    /// Итог последнего прохода, в котором что-то произошло (окна сдвинуты или отказались двигаться). Проход-проверка, который
    /// нашёл всё на месте, прежний итог не затирает: иначе «вернула 9 окон» исчезало бы через три секунды.
    static func isEventful(_ summary: RestoreSummary) -> Bool {
        !summary.dryRun && !summary.aborted && summary.moved + summary.clamped + summary.refused + summary.unresponsive > 0
    }

    static func layerState(_ status: MonitorWindows.WindowStatus, lastReal: RestoreSummary?, canUndo: Bool) -> WindowLayerState {
        let shown: MonitorFeatures.WindowStatus
        if status.storeReadOnly {
            shown = .unavailable(reason: "файл окон записан более новой версией программы")
        } else if let last = lastReal {
            let placed = last.moved + last.clamped
            let total = placed + last.refused + last.unresponsive + last.pending
            shown = .restored(placed: placed, total: total, reasons: reasons(of: last), at: last.at)
        } else {
            shown = .idle
        }
        return WindowLayerState(
            status: shown,
            counts: WindowCounts(seen: 0, known: 0, saved: status.profileRecords),
            hasProfile: status.profileRecords > 0,
            canUndo: canUndo)
    }

    /// Причины по числам итога: подробнее слой окон пока не сообщает (в самом отчёте о проходе причины есть — см. `reasons(plan:...)`).
    static func reasons(of summary: RestoreSummary) -> [PartialReason] {
        var result: [PartialReason] = []
        if summary.refused > 0 { result.append(PartialReason(.couldNotMove, summary.refused)) }
        if summary.unresponsive > 0 { result.append(PartialReason(.appNotResponding, summary.unresponsive)) }
        if summary.pending > 0 { result.append(PartialReason(.windowNotFound, summary.pending)) }
        return result
    }

    // MARK: Профили окон

    /// Что записано для каждого набора экранов: сколько окон закреплено и в «последнем удачном» снимке и когда. Ключ — отпечаток набора
    /// (тот же, что у раскладки), поэтому окно склеивает раскладку и окна одного набора в одну строку.
    static func profileInfos(_ document: WindowsDocument) -> [WindowProfileInfo] {
        document.profiles.values.map { profile in
            WindowProfileInfo(
                setID: profile.fingerprint,
                pinnedCount: profile.pinned.map(\.count),
                pinnedAt: profile.pinned == nil ? nil : profile.pinnedAt,
                lastGoodCount: profile.lastGood.isEmpty ? nil : profile.lastGood.count,
                lastGoodAt: profile.lastGood.isEmpty ? nil : profile.lastGoodAt)
        }.sorted { $0.setID < $1.setID }
    }

    // MARK: Отчёты

    /// Итог «Применить окна» (в том числе сухой прогон) по отчёту слоя.
    static func restoreReport(_ report: RestoreReport, dryRun: Bool) -> WindowRestoreReport {
        let refusal: String?
        switch report.outcome {
        case .applied, .dryRun: refusal = nil
        case .noProfile: refusal = "окна для этого набора экранов ещё не записаны"
        case .noPermission: refusal = "нужен «Универсальный доступ» — откройте «Права»"
        case .displaysNotVerified: refusal = "экраны ещё не подтверждены — подождите несколько секунд"
        case .aborted: refusal = "экраны изменились во время возврата окон — повторите"
        case .busy: refusal = "возврат окон уже идёт — подождите"
        }
        if let refusal { return WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, refusal: refusal) }
        return WindowRestoreReport(
            dryRun: dryRun,
            planned: report.wouldMove,
            moved: report.moved + report.clamped,
            reasons: reasons(plan: report.plan, refused: report.refused, unresponsive: report.unresponsive))
    }

    /// Причины по плану и итогу перемещений: что не вернулось и почему.
    static func reasons(plan: RestorePlan?, refused: Int, unresponsive: Int) -> [PartialReason] {
        var counts: [PartialReason.Kind: Int] = [:]
        for pending in plan?.pending ?? [] {
            counts[kind(of: pending.reason), default: 0] += 1
        }
        for skip in plan?.skipped ?? [] {
            switch skip.reason {
            case .minimized, .fullScreen: counts[.minimizedOrFullscreen, default: 0] += 1
            case .attemptLimit: counts[.couldNotMove, default: 0] += 1
            case .alreadyInPlace, .ownerOverridden: break  // не «не вернулось»: окно стоит на месте или владелец поставил его сам
            }
        }
        if refused > 0 { counts[.couldNotMove, default: 0] += refused }
        if unresponsive > 0 { counts[.appNotResponding, default: 0] += unresponsive }
        let order = PartialReason.Kind.allCases
        return order.compactMap { kind in counts[kind].map { PartialReason(kind, $0) } }
    }

    static func kind(of reason: PendingReason) -> PartialReason.Kind {
        switch reason {
        case .appNotRunning: .appNotRunning
        case .windowNotVisible: .otherSpace
        case .noMatch: .windowNotFound
        case .appUnresponsive: .appNotResponding
        case .displayMissing: .displayMissing
        }
    }

    /// Итог «Сохранить окна для этого набора».
    static func saveResult(_ report: SaveReport) -> ActionResult {
        switch report.outcome {
        case .saved: .done(count: report.records)
        case .nothingToSave: .refused("нет окон, которые можно записать: откройте нужные программы и расставьте их")
        case .noPermission: .refused("нужен «Универсальный доступ» — откройте «Права»")
        case .displaysNotVerified: .refused("экраны ещё не подтверждены — подождите несколько секунд")
        case .captureClosed: .refused("сейчас запись окон закрыта: экраны или окна ещё приходят в порядок")
        case .readOnlyStore: .failed("файл окон записан более новой версией программы")
        case .aborted: .failed("экраны изменились во время записи — повторите")
        }
    }

    /// Итог «Отменить».
    static func undoResult(_ report: UndoReport) -> ActionResult {
        switch report.outcome {
        case .undone:
            return .done(count: report.restored, message: undoText(report))
        case .nothingToUndo: return .nothingToDo
        case .noPermission: return .refused("нужен «Универсальный доступ» — откройте «Права»")
        case .busy: return .refused("возврат окон ещё идёт — подождите")
        case .displaysNotVerified: return .refused("экраны ещё не подтверждены — подождите несколько секунд")
        case .aborted: return .failed("экраны изменились во время отмены — повторите")
        }
    }

    private static func undoText(_ report: UndoReport) -> String? {
        let left = report.skipped + report.failed
        guard left > 0 else { return nil }
        return "Отменено \(report.restored); \(left) не тронуто: окно с тех пор двигали или его уже нет"
    }
}
