import CoreGraphics
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

@Suite("Перевод решений по рабочим столам для окна программы")
struct DesktopDecisionsMappingTests {
    private let at = Date(timeIntervalSince1970: 1_760_000_000)
    private let rightSecond = PendingDesktop(slot: "правая", number: 2, id: "desk-R2")
    private let leftThird = PendingDesktop(slot: "левая", number: 3, id: "desk-L3")

    @Test("«На столе N»: по одной причине на стол — номер стола и место экрана; в общий «другой стол» они не попадают (без двойной причины)")
    func reasonsPerDesktop() {
        let summary = RestoreSummary(
            at: at, origin: "manual", dryRun: false, moved: 1, pending: 4,
            pendingReasons: [.otherDesktop: 3, .windowNotVisible: 1], pendingDesktops: [rightSecond: 2, leftThird: 1])
        let reasons = WindowMapping.reasons(of: summary)
        #expect(reasons == [
            PartialReason(.otherSpace, 1),
            PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 3, slot: "левая")),
            PartialReason(.otherSpace, 2, desktop: DesktopRef(number: 2, slot: "правая")),
        ], "\(reasons)")
        #expect(reasons.reduce(0) { $0 + $1.count } == 4, "окно не посчитано дважды")
    }

    @Test("Отложенные «на столе» без названного стола — прежний «другой стол»; «окно не найдено» остаётся своей причиной")
    func orphanedAndNotFound() {
        let reasons = WindowMapping.reasons(pending: [.otherDesktop: 2, .noMatch: 1], skipped: [:], refused: 0, unresponsive: 0, desktops: [rightSecond: 1])
        #expect(reasons == [
            PartialReason(.otherSpace, 1),
            PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 2, slot: "правая")),
            PartialReason(.windowNotFound, 1),
        ], "\(reasons)")
        #expect(WindowMapping.kind(of: .otherDesktop) == .otherSpace)
    }

    @Test("Итог «Применить окна» по плану: запись ждёт стол 2 на правой — так и сказано")
    func restoreReportNamesTheDesktop() {
        let plan = RestorePlan(pending: [PendingRecord(recordID: UUID(), bundleID: "app.test", reason: .otherDesktop, desktop: rightSecond)])
        let report = WindowMapping.restoreReport(RestoreReport(outcome: .dryRun, plan: plan), dryRun: true)
        #expect(report.reasons == [PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 2, slot: "правая"))])
        #expect(report.reasons.first?.isWaitingForDesktop == true)
    }

    @Test("Призрак несёт стол записи (для показа призраков только открытого стола)")
    func ghostCarriesTheDesktop() {
        let ghost = WindowMapping.ghost(GhostRecord(
            id: "a", slot: "правая", frac: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), isPinned: true, state: .waiting, bundleID: "app.test",
            desktopID: "desk-R2"))
        #expect(ghost.desktopID == "desk-R2")
    }

    @Test("Сколько столов у закреплённых окон: разные столы записей; ни у одной записи стола нет — неизвестно")
    func pinnedDesktopsCount() {
        func record(_ desktop: String?) -> WindowRecord {
            WindowRecord(
                bundleID: "app.test", title: "", ordinal: 0,
                placement: Placement(frame: CGRect(x: 0, y: 0, width: 800, height: 600), slot: "правая", displayBounds: CGRect(x: 0, y: 0, width: 2560, height: 1600)),
                desktopID: desktop)
        }
        var document = WindowsDocument()
        document.withProfile(for: "набор-А") { $0.pin([record("d1"), record("d1"), record("d2"), record(nil)], at: at) }
        document.withProfile(for: "набор-Б") { $0.pin([record(nil)], at: at) }
        let infos = WindowMapping.profileInfos(document)
        #expect(infos.first { $0.setID == "набор-А" }?.pinnedDesktops == 2)
        #expect(infos.first { $0.setID == "набор-Б" }?.pinnedDesktops == nil)
    }

    @Test("«Запомнить» отказало: стол сменился во время записи — так и сказано; экраны изменились — прежний текст")
    func saveAbortReasons() {
        let desktop = WindowMapping.saveResult(SaveReport(outcome: .aborted, desktopChanged: true))
        #expect(desktop.kind == .failed && desktop.message?.contains("рабочий стол сменился") == true, "\(desktop)")
        let displays = WindowMapping.saveResult(SaveReport(outcome: .aborted))
        #expect(displays.message == "экраны изменились во время записи — повторите")
    }

    @Test("«Вернуть» отказало: рабочий стол сменился, пока программа искала окна, — так и сказано, ничего не сдвинуто; экраны изменились — прежний текст")
    func restoreAbortReasons() {
        let desktop = WindowMapping.restoreReport(RestoreReport(outcome: .aborted, desktopChanged: true), dryRun: false)
        #expect(desktop.refusal == "рабочий стол сменился, пока программа искала окна, — ничего не сдвинуто, нажмите «Вернуть» ещё раз")
        #expect(desktop.planned == 0 && desktop.moved == 0)
        let displays = WindowMapping.restoreReport(RestoreReport(outcome: .aborted), dryRun: false)
        #expect(displays.refusal == "экраны изменились во время возврата окон — повторите")
    }

    @Test("Оранжевая рамка окна холста доходит до окна программы как есть")
    func misplacedReachesTheWindow() {
        let frame = CGRect(x: 2100, y: -1400, width: 900, height: 700)
        let report = DesksReport(source: .exact, windows: [
            DeskWindowEntry(number: 7, slot: "правая", frame: frame, desktopID: "desk-R1", bundleID: "app.test", order: 0, misplacedGhostID: "запись-1"),
        ])
        let window = WindowMapping.desks(report).windows.first
        #expect(window?.misplacedGhostID == "запись-1" && window?.isMisplaced == true)
    }
}
