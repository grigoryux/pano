import Foundation
import MonitorFeatures
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Перевод значений слоя окон в значения для окна программы. Чистые функции.
//
// Имя `WindowStatus` есть и у слоя окон, и у окна программы, поэтому тут оно всегда с именем модуля:
// `MonitorWindows.WindowStatus` — что говорит слой, `MonitorFeatures.WindowStatus` — что видит владелец.
// ⛔ Ни в одном значении нет имён приложений и заголовков окон: только числа и причины словами. Единственное исключение —
// идентификатор пакета приложения у призрака окна (и у «приложений по экранам»): он нужен окну, чтобы взять у системы значок,
// и живёт в памяти. В журнал, в файлы раскладок и в тексты он не попадает (проверяет PrivacyPipelineTests); файл окон `windows.json`
// хранит его в записях окон с самого начала — это файл самого слоя.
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
            shown = .unavailable(reason: "файл окон записан более новой версией программы")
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
            canUndo: status.canUndo)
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
            id: record.id, slot: record.slot, fraction: record.frac, state: state, isPinned: record.isPinned, bundleID: record.bundleID)
    }

    // MARK: Рабочие столы

    /// Рабочие столы экранов для окна по сводкам слоя окон. ПОКА слой окон не знает столов (номера появятся вместе с источником
    /// столов), отдаётся честное «столы неизвестны»: открытый стол без номера — то, что сейчас на экране, остальное — «стол
    /// неизвестен». Пустые экраны не отдаются; экраны идут по месту (`SlotID`), а не по порядку слоя. Порядок приложений внутри
    /// экрана (по убыванию числа окон) слой уже задал — переводчик его не меняет. Идентификатор пакета идёт только в значок.
    static func desks(_ summaries: [ScreenAppsSummary]) -> DesksSnapshot {
        let screens = summaries
            .filter { !$0.isEmpty }
            .sorted { $0.slot < $1.slot }
            .map { summary in
                ScreenDesktops(
                    slot: summary.slot,
                    desktops: [DesktopOnScreen(
                        id: "now.\(summary.slot.rawValue)", kind: .regular(number: nil), isCurrent: true,
                        apps: summary.here.map(appOnScreen)
                    )],
                    unknown: summary.otherDesktops.map(appOnScreen)
                )
            }
        return DesksSnapshot(source: .none, screens: screens)
    }

    private static func appOnScreen(_ count: AppCount) -> AppOnScreen {
        AppOnScreen(bundleID: count.bundleID, windows: count.windows)
    }

    /// Причины, по которым окна итога не вернулись, по числам слоя окон.
    static func reasons(of summary: RestoreSummary) -> [PartialReason] {
        reasons(pending: summary.pendingReasons, skipped: summary.skippedReasons, refused: summary.refused, unresponsive: summary.unresponsive)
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
        var pending: [PendingReason: Int] = [:]
        for record in plan?.pending ?? [] { pending[record.reason, default: 0] += 1 }
        var skipped: [PlanSkipReason: Int] = [:]
        for skip in plan?.skipped ?? [] { skipped[skip.reason, default: 0] += 1 }
        return reasons(pending: pending, skipped: skipped, refused: refused, unresponsive: unresponsive)
    }

    static func reasons(pending: [PendingReason: Int], skipped: [PlanSkipReason: Int], refused: Int, unresponsive: Int) -> [PartialReason] {
        var counts: [PartialReason.Kind: Int] = [:]
        for (reason, count) in pending { counts[kind(of: reason), default: 0] += count }
        for (reason, count) in skipped {
            switch reason {
            case .minimized, .fullScreen: counts[.minimizedOrFullscreen, default: 0] += count
            case .attemptLimit: counts[.couldNotMove, default: 0] += count
            case .alreadyInPlace, .ownerOverridden: break  // не «не вернулось»: окно стоит на месте или владелец поставил его сам
            }
        }
        if refused > 0 { counts[.couldNotMove, default: 0] += refused }
        if unresponsive > 0 { counts[.appNotResponding, default: 0] += unresponsive }
        return PartialReason.Kind.allCases.compactMap { kind in counts[kind].map { PartialReason(kind, $0) } }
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
