import CoreGraphics
import Foundation
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

@Suite("Перевод значений слоя окон для окна программы")
struct WindowMappingTests {
    private let at = Date(timeIntervalSince1970: 1_760_000_000)

    private func summary(
        dryRun: Bool = false, moved: Int = 0, clamped: Int = 0, refused: Int = 0, unresponsive: Int = 0, pending: Int = 0,
        aborted: Bool = false, at: Date? = nil
    ) -> RestoreSummary {
        RestoreSummary(
            at: at ?? self.at, origin: "manual", dryRun: dryRun, moved: moved, clamped: clamped, refused: refused,
            unresponsive: unresponsive, pending: pending, aborted: aborted)
    }

    private func pending(_ reason: PendingReason) -> PendingRecord {
        PendingRecord(recordID: UUID(), bundleID: "app.test", reason: reason)
    }

    private func skip(_ reason: PlanSkipReason) -> PlanSkip {
        PlanSkip(recordID: UUID(), bundleID: "app.test", reason: reason)
    }

    // MARK: Состояние

    @Test("Проход, где что-то произошло, запоминается; сухой, прерванный и «всё уже на месте» — нет")
    func eventfulSummaries() {
        #expect(WindowMapping.isEventful(summary(moved: 3)))
        #expect(WindowMapping.isEventful(summary(clamped: 1)))
        #expect(WindowMapping.isEventful(summary(refused: 1)))
        #expect(WindowMapping.isEventful(summary(unresponsive: 2)))
        #expect(!WindowMapping.isEventful(summary()), "проход-проверка нашёл всё на месте")
        #expect(!WindowMapping.isEventful(summary(dryRun: true, moved: 3)), "сухой прогон ничего не вернул")
        #expect(!WindowMapping.isEventful(summary(moved: 3, aborted: true)))
    }

    @Test("Состояние для окна: записей нет — «покой» без профиля; есть — с профилем и числом записей")
    func layerStateBasics() {
        let empty = WindowMapping.layerState(MonitorWindows.WindowStatus(), lastReal: nil)
        #expect(empty.status == .idle && !empty.hasProfile && empty.counts == WindowCounts(seen: 0, known: 0, saved: 0) && !empty.canUndo)
        let withProfile = WindowMapping.layerState(MonitorWindows.WindowStatus(profileRecords: 9), lastReal: nil)
        #expect(withProfile.hasProfile && withProfile.counts.saved == 9)
    }

    @Test("Счётчики «видно из» и «есть что отменять» берутся у слоя окон как есть")
    func countsAndUndoFromLayer() {
        let status = MonitorWindows.WindowStatus(profileRecords: 7, seenWindows: 9, knownWindows: 43, canUndo: true)
        let state = WindowMapping.layerState(status, lastReal: nil)
        #expect(state.counts == WindowCounts(seen: 9, known: 43, saved: 7))
        #expect(state.canUndo)
    }

    @Test("Вернули 7 из 10: «вернула», причины — по тому, почему не вернулись остальные; всё вернули — без причин")
    func layerStateRestored() {
        var partial = summary(moved: 5, clamped: 2, refused: 1)
        partial.pendingReasons = [.appNotRunning: 1, .windowNotVisible: 1]
        partial.skippedReasons = [.minimized: 1, .alreadyInPlace: 4, .ownerOverridden: 1]
        let state = WindowMapping.layerState(MonitorWindows.WindowStatus(profileRecords: 12), lastReal: partial)
        #expect(state.status == .restored(
            placed: 7, total: 11,
            reasons: [
                PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 1), PartialReason(.minimizedOrFullscreen, 1),
                PartialReason(.couldNotMove, 1),
            ], at: at), "«уже на месте» и «владелец сдвинул сам» — не «не вернулось»: \(state.status)")
        let all = WindowMapping.layerState(MonitorWindows.WindowStatus(), lastReal: summary(moved: 4))
        #expect(all.status == .restored(placed: 4, total: 4, reasons: [], at: at))
    }

    @Test("Файл окон от более новой версии: слой окон «не работает» с понятной причиной")
    func layerStateReadOnly() {
        let state = WindowMapping.layerState(MonitorWindows.WindowStatus(storeReadOnly: true), lastReal: summary(moved: 2))
        #expect(state.status == .unavailable(reason: "файл окон записан более новой версией PANO"))
    }

    // MARK: Призраки

    @Test("Призрак окна несёт всё, что записал слой, и идентификатор пакета приложения (для значка); три состояния переводятся один в один")
    func ghostCarriesTheBundleID() {
        let frac = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let cases: [(layer: GhostState, shown: WindowGhost.State)] = [(.inPlace, .inPlace), (.willMove, .willMove), (.waiting, .waiting)]
        for (index, item) in cases.enumerated() {
            let bundleID = "com.example.app\(index)"
            let record = GhostRecord(id: "запись-\(index)", slot: "правая", frac: frac, isPinned: index.isMultiple(of: 2), state: item.layer, bundleID: bundleID)
            let ghost = WindowMapping.ghost(record)
            #expect(ghost == WindowGhost(
                id: "запись-\(index)", slot: "правая", fraction: frac, state: item.shown, isPinned: index.isMultiple(of: 2), bundleID: bundleID), "\(ghost)")
            #expect(ghost.bundleID == bundleID)
        }
    }

    // MARK: Рабочие столы

    @Test("Столы для окна: источник (точно → «точно», файл → «приблизительно», нет → «нет»); экраны по месту; номера обычных столов, стол во весь экран, открытый; приложения, «на всех», «неизвестно», общие столы — один в один")
    func desksTranslation() {
        let mail = AppCount(bundleID: "com.example.mail", windows: 2)
        let chat = AppCount(bundleID: "com.example.chat", windows: 1)
        let report = DesksReport(source: .exact, screens: [
            ScreenDesks(slot: "средняя", desktops: [
                DeskEntry(id: "m1", number: 1, isCurrent: true, apps: [mail]),
                DeskEntry(id: "fs", number: nil, isFullScreen: true, apps: [chat]),
                DeskEntry(id: "m2", number: 2),
            ], everywhere: [chat], unknown: [mail]),
            ScreenDesks(slot: "левая", desktops: [DeskEntry(id: "l1", number: 1, isCurrent: true)], sharedAcrossScreens: true),
        ])
        let desks = WindowMapping.desks(report)
        #expect(desks.source == .exact)
        #expect(desks.screens.map(\.slot) == ["левая", "средняя"], "экраны по месту, а не по порядку слоя")
        #expect(desks.screens[1] == ScreenDesktops(
            slot: "средняя",
            desktops: [
                DesktopOnScreen(id: "m1", kind: .regular(number: 1), isCurrent: true, apps: [AppOnScreen(bundleID: "com.example.mail", windows: 2)]),
                DesktopOnScreen(id: "fs", kind: .fullScreen, isCurrent: false, apps: [AppOnScreen(bundleID: "com.example.chat", windows: 1)]),
                DesktopOnScreen(id: "m2", kind: .regular(number: 2), isCurrent: false),
            ],
            everywhere: [AppOnScreen(bundleID: "com.example.chat", windows: 1)],
            unknown: [AppOnScreen(bundleID: "com.example.mail", windows: 2)]))
        #expect(desks.screens[0].sharedAcrossScreens)
        #expect(WindowMapping.desks(DesksReport(source: .file)).source == .approximate)
        #expect(WindowMapping.desks(DesksReport(source: .none)).source == .none)
        #expect(WindowMapping.desks(.empty) == .empty)
        let closed = WindowMapping.desks(DesksReport(source: .exact, unseenMisplaced: 3))
        #expect(closed.unseenMisplaced == 3 && closed.misplacedOnOpenDesktops == 3, "окно закрыто: окон нет, а сколько не на месте — известно")
    }

    @Test("Окна для холста: номер окна — непрозрачной строкой; экран, рамка, стол («на всех» — без стола), приложение и порядок — как у слоя; «не на месте» мост пока не ставит")
    func deskWindowsTranslation() {
        let frame = CGRect(x: -2000, y: -1200, width: 800, height: 600)
        let report = DesksReport(source: .exact, screens: [], windows: [
            DeskWindowEntry(number: 9007, slot: "левая", frame: frame, desktopID: "l1", bundleID: "com.example.mail", order: 0),
            DeskWindowEntry(number: 9008, slot: "левая", frame: frame, desktopID: nil, bundleID: nil, order: 1),
        ])
        #expect(WindowMapping.desks(report).windows == [
            DeskWindow(id: "9007", slot: "левая", frame: frame, desktopID: "l1", bundleID: "com.example.mail", order: 0),
            DeskWindow(id: "9008", slot: "левая", frame: frame, desktopID: nil, bundleID: nil, order: 1),
        ])
    }

    @Test("Подтверждённый набор в состоянии для окна — отпечаток набора слоя окон; пока набор не подтверждён — нет")
    func layerStateNamesTheConfirmedSet() {
        #expect(WindowMapping.layerState(MonitorWindows.WindowStatus(epoch: 3, fingerprint: "набор-A"), lastReal: nil).confirmedSetID == "набор-A")
        #expect(WindowMapping.layerState(MonitorWindows.WindowStatus(), lastReal: nil).confirmedSetID == nil)
    }

    @Test("Ревизия столов в состоянии для окна — как у слоя: по ней окно перечитывает столы")
    func desksRevisionReachesTheWindow() {
        #expect(WindowMapping.layerState(MonitorWindows.WindowStatus(desksRevision: 7), lastReal: nil).desksRevision == 7)
        #expect(WindowMapping.layerState(MonitorWindows.WindowStatus(), lastReal: nil).desksRevision == 0)
    }

    // MARK: Профили окон

    @Test("Профили окон по наборам: закреплённое и «последнее удачное» — числа и время; пустое не считается записанным")
    func profileInfos() {
        var pinned = WindowProfile(fingerprint: "bbb")
        let record = WindowRecord(
            bundleID: "app.test", title: "t", ordinal: 0,
            placement: Placement(frame: CGRect(x: 0, y: 0, width: 500, height: 400), slot: "левая", displayBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000)))
        pinned.pin([record, record], at: at)
        pinned.updateLastGood([record], at: at.addingTimeInterval(-60))
        var onlyLast = WindowProfile(fingerprint: "aaa")
        onlyLast.updateLastGood([record, record, record], at: at)
        let empty = WindowProfile(fingerprint: "ccc")
        let infos = WindowMapping.profileInfos(WindowsDocument(profiles: ["bbb": pinned, "aaa": onlyLast, "ccc": empty]))
        #expect(infos.map(\.setID) == ["aaa", "bbb", "ccc"], "по отпечатку, чтобы порядок был устойчивым")
        #expect(infos[0].pinnedCount == nil && infos[0].lastGoodCount == 3 && infos[0].lastGoodAt == at)
        #expect(infos[1].pinnedCount == 2 && infos[1].pinnedAt == at && infos[1].lastGoodCount == 1)
        #expect(infos[2].pinnedCount == nil && infos[2].lastGoodCount == nil && infos[2].lastGoodAt == nil)
    }

    // MARK: Отчёты

    @Test("Сухой прогон: «сдвинула бы N» и причины по плану — приложение не запущено, другой стол, свёрнуто, на весь экран")
    func dryRunReport() {
        var plan = RestorePlan()
        plan.moves = (0..<3).map { _ in
            WindowMove(
                recordID: UUID(), bundleID: "app.test", handle: WindowHandle(pid: 1, token: 1), from: .zero,
                to: CGRect(x: 1, y: 1, width: 500, height: 400), basis: .points, wasClamped: false)
        }
        plan.pending = [pending(.appNotRunning), pending(.windowNotVisible), pending(.windowNotVisible), pending(.noMatch)]
        plan.skipped = [skip(.minimized), skip(.fullScreen), skip(.alreadyInPlace), skip(.ownerOverridden)]
        let report = WindowMapping.restoreReport(RestoreReport(outcome: .dryRun, plan: plan), dryRun: true)
        #expect(report.dryRun && report.planned == 3 && report.moved == 0 && report.refusal == nil)
        #expect(report.reasons == [
            PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 2), PartialReason(.minimizedOrFullscreen, 2),
            PartialReason(.windowNotFound, 1),
        ], "«уже на месте» и «владелец сдвинул сам» — не «не вернулось»: \(report.reasons)")
    }

    @Test("Настоящий возврат: сдвинутые и прижатые — «вернула»; отказы и молчащие приложения — в причинах")
    func appliedReport() {
        var raw = RestoreReport(outcome: .applied, plan: RestorePlan())
        raw.moved = 4
        raw.clamped = 1
        raw.refused = 2
        raw.unresponsive = 1
        let report = WindowMapping.restoreReport(raw, dryRun: false)
        #expect(!report.dryRun && report.moved == 5)
        #expect(report.reasons == [PartialReason(.couldNotMove, 2), PartialReason(.appNotResponding, 1)])
    }

    @Test("Невернувшиеся окна для окна программы: по одному, причина — как у чисел, стол — номер неоткрытого стола; порядок — по причине, затем по столу")
    func missingWindows() {
        let ids = (0..<6).map { _ in UUID() }
        var plan = RestorePlan()
        plan.pending = [
            PendingRecord(recordID: ids[0], bundleID: "ru.keepcoder.Telegram", reason: .appNotRunning),
            PendingRecord(recordID: ids[1], bundleID: "com.apple.Safari", reason: .otherDesktop, desktop: PendingDesktop(slot: "средняя", number: 3, id: "d3")),
            PendingRecord(recordID: ids[2], bundleID: "com.figma.Desktop", reason: .otherDesktop, desktop: PendingDesktop(slot: "левая", number: 2, id: "d2")),
            PendingRecord(recordID: ids[3], bundleID: "com.apple.mail", reason: .noMatch),
        ]
        plan.skipped = [
            PlanSkip(recordID: ids[4], bundleID: "net.whatsapp.WhatsApp", reason: .fullScreen),
            PlanSkip(recordID: UUID(), bundleID: "com.apple.finder", reason: .alreadyInPlace),
            PlanSkip(recordID: UUID(), bundleID: "com.apple.finder", reason: .ownerOverridden),
        ]
        var raw = RestoreReport(outcome: .applied, plan: plan)
        raw.unresponsive = 1
        raw.failedMoves = [FailedMove(recordID: ids[5], bundleID: "com.vng.zalo", outcome: .appUnresponsive)]
        let report = WindowMapping.restoreReport(raw, dryRun: false)
        #expect(report.missing == [
            MissingWindow(id: ids[0].uuidString, bundleID: "ru.keepcoder.Telegram", kind: .appNotRunning),
            MissingWindow(id: ids[2].uuidString, bundleID: "com.figma.Desktop", kind: .otherSpace, desktop: 2),
            MissingWindow(id: ids[1].uuidString, bundleID: "com.apple.Safari", kind: .otherSpace, desktop: 3),
            MissingWindow(id: ids[4].uuidString, bundleID: "net.whatsapp.WhatsApp", kind: .minimizedOrFullscreen),
            MissingWindow(id: ids[3].uuidString, bundleID: "com.apple.mail", kind: .windowNotFound),
            MissingWindow(id: ids[5].uuidString, bundleID: "com.vng.zalo", kind: .appNotResponding),
        ], "\(report.missing)")
        #expect(report.missing.count == report.reasons.reduce(0) { $0 + $1.count }, "числа и окна по одному говорят одно и то же")
        #expect(WindowMapping.restoreReport(RestoreReport(outcome: .noPermission), dryRun: false).missing.isEmpty, "прогон не состоялся — списка нет")
    }

    @Test("Причина невернувшегося окна — как у чисел: не сдвинулось и исчерпаны попытки — «не сдвинулось», окно не видно — «другой стол» без номера, монитора нет — «нет монитора»")
    func missingWindowKinds() {
        let id = UUID()
        func kind(_ reason: MissedRecord.Reason, desktop: PendingDesktop? = nil) -> MissingWindow {
            WindowMapping.missingWindow(MissedRecord(recordID: id, bundleID: "app.test", reason: reason, desktop: desktop))
        }
        #expect(kind(.move(.refused)).kind == .couldNotMove)
        #expect(kind(.move(.appUnresponsive)).kind == .appNotResponding)
        #expect(kind(.skipped(.attemptLimit)).kind == .couldNotMove)
        #expect(kind(.skipped(.minimized)).kind == .minimizedOrFullscreen)
        #expect(kind(.pending(.windowNotVisible)) == MissingWindow(id: id.uuidString, bundleID: "app.test", kind: .otherSpace, desktop: nil))
        #expect(kind(.pending(.displayMissing)).kind == .displayMissing)
        #expect(kind(.pending(.appUnresponsive)).kind == .appNotResponding)
        let desk = PendingDesktop(slot: "правая", number: 4, id: "d4")
        #expect(kind(.pending(.otherDesktop), desktop: desk).desktop == 4)
        #expect(kind(.pending(.appNotRunning), desktop: desk).desktop == nil, "номер стола — только у окна неоткрытого стола")
    }

    @Test("Прогон не состоялся: каждая причина — словами, а не «окна уже на местах»")
    func refusedReports() {
        func refusal(_ outcome: RestoreReport.Outcome) -> String? {
            WindowMapping.restoreReport(RestoreReport(outcome: outcome), dryRun: false).refusal
        }
        #expect(refusal(.noProfile) == "окна для этих мониторов ещё не запомнены")
        #expect(refusal(.noPermission) == "нужен доступ к окнам", "что нажать, говорит полоса «Нужен доступ к окнам» — панели «Права» больше нет")
        #expect(refusal(.displaysNotVerified) == "мониторы ещё меняются — повторите через несколько секунд", "без «экраны не подтверждены»")
        #expect(refusal(.aborted) != nil && refusal(.busy) != nil)
        #expect(refusal(.applied) == nil && refusal(.dryRun) == nil)
        let report = WindowMapping.restoreReport(RestoreReport(outcome: .noPermission), dryRun: true)
        #expect(report.dryRun && report.planned == 0 && report.moved == 0)
    }

    @Test("Сохранить окна: записано — число окон; остальные исходы — отказ или ошибка с причиной")
    func saveResults() {
        #expect(WindowMapping.saveResult(SaveReport(outcome: .saved, records: 7)) == .done(count: 7))
        #expect(WindowMapping.saveResult(SaveReport(outcome: .nothingToSave)).kind == .refused)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .noPermission)).kind == .refused)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .displaysNotVerified)).kind == .refused)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .captureClosed([.displaysUnknown]))).kind == .refused)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .readOnlyStore)).kind == .failed)
        #expect(WindowMapping.saveResult(SaveReport(outcome: .aborted)).kind == .failed)
    }

    @Test("Отменить: вернули — число окон; часть не тронута — с пояснением; журнала нет — «отменять нечего»")
    func undoResults() {
        var undone = UndoReport(outcome: .undone)
        undone.restored = 3
        #expect(WindowMapping.undoResult(undone) == .done(count: 3, message: nil))
        undone.skipped = 1
        undone.failed = 1
        #expect(WindowMapping.undoResult(undone).message?.contains("2 не тронуто") == true)
        #expect(WindowMapping.undoResult(UndoReport(outcome: .nothingToUndo)) == .nothingToDo)
        #expect(WindowMapping.undoResult(UndoReport(outcome: .noPermission)).kind == .refused)
        #expect(WindowMapping.undoResult(UndoReport(outcome: .busy)).kind == .refused)
        #expect(WindowMapping.undoResult(UndoReport(outcome: .aborted)).kind == .failed)
    }

    @Test("Причины записей слоя окон переводятся в причины окна")
    func pendingReasonKinds() {
        #expect(WindowMapping.kind(of: .appNotRunning) == .appNotRunning)
        #expect(WindowMapping.kind(of: .windowNotVisible) == .otherSpace)
        #expect(WindowMapping.kind(of: .noMatch) == .windowNotFound)
        #expect(WindowMapping.kind(of: .appUnresponsive) == .appNotResponding)
        #expect(WindowMapping.kind(of: .displayMissing) == .displayMissing)
        for reason in PendingReason.allCases { #expect(!WindowMapping.kind(of: reason).phrase.isEmpty) }
    }
}
