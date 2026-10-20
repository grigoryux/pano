import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Планировщик восстановления")
struct RestorePlannerTests {
    private let app = "com.example.app"
    private let areas = Fixture.areas()

    private func scan(
        _ windows: [LiveWindow],
        running: Set<String> = ["com.example.app"],
        cgOnly: [CGOnlyWindow] = [],
        unresponsive: Set<String> = []
    ) -> WindowScan {
        WindowScan(windows: windows, cgOnly: cgOnly, runningBundleIDs: running, unresponsiveBundleIDs: unresponsive, appsScanned: running.count)
    }

    /// Запись на средней панели и то же окно, сгребённое на ноутбук (заголовок совпадает → однозначная пара).
    private func collapsedPair(
        rel: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        title: String = "Док"
    ) -> (record: WindowRecord, live: LiveWindow) {
        let frame = CGRect(x: Fixture.bounds[Fixture.middle]!.minX + rel.minX, y: Fixture.bounds[Fixture.middle]!.minY + rel.minY, width: rel.width, height: rel.height)
        let record = Fixture.record(app, title: title, slot: Fixture.middle, frame: frame)
        let live = Fixture.live(1, app, title: title, frame: CGRect(x: 50, y: 50, width: rel.width, height: rel.height))
        return (record, live)
    }

    @Test("Тот же размер экрана — цель в точках от его начала")
    func usesPointsOnSameDisplaySize() {
        let pair = collapsedPair()
        let plan = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas)
        #expect(plan.moves.count == 1)
        let move = plan.moves[0]
        #expect(near(move.to, CGRect(x: 100, y: -1180, width: 800, height: 600)))
        #expect(move.basis == .points && !move.wasClamped)
        #expect(move.handle == pair.live.handle && near(move.from, pair.live.frame))
        #expect(plan.wouldMove == 1 && plan.pending.isEmpty && plan.skipped.isEmpty)
    }

    @Test("Размер экрана изменился — цель считается по долям")
    func usesFractionsWhenDisplaySizeChanged() {
        let pair = collapsedPair()
        var narrowed = areas
        let halfWidth = CGRect(x: 0, y: -1280, width: 1024, height: 1280)
        narrowed[Fixture.middle] = DisplayArea(bounds: halfWidth, visibleFrame: CGRect(x: 0, y: -1280 + Fixture.menuBar, width: 1024, height: 1280 - Fixture.menuBar))
        let plan = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: narrowed)
        #expect(plan.moves.count == 1)
        // Окно 800×600 на экране 2048×1280 в (100, 100) → на экране 1024×1280 доли дают (50, 100, 400, 600).
        #expect(near(plan.moves[0].to, CGRect(x: 50, y: -1180, width: 400, height: 600), 1e-6))
        #expect(plan.moves[0].basis == .fractions)
    }

    @Test("Цель прижимается к видимой области: под строку меню, за правый край, больше экрана")
    func clampsToVisibleFrame() {
        let visible = Fixture.areas()[Fixture.middle]!.visibleFrame  // x 0…2048, y −1242…0
        let min = CGSize(width: 120, height: 80)
        // Под строкой меню: сдвиг вниз до видимой области.
        let underMenu = RestorePlanner.clamp(CGRect(x: 100, y: -1275, width: 800, height: 600), to: visible, minimumSize: min)
        #expect(near(underMenu, CGRect(x: 100, y: -1242, width: 800, height: 600)))
        // За правым краем: сдвиг влево.
        let overRight = RestorePlanner.clamp(CGRect(x: 1800, y: -900, width: 600, height: 400), to: visible, minimumSize: min)
        #expect(near(overRight, CGRect(x: 1448, y: -900, width: 600, height: 400)))
        // Больше видимой области: уменьшение до неё и прижим к левому верхнему углу.
        let oversized = RestorePlanner.clamp(CGRect(x: -500, y: -2000, width: 3000, height: 2000), to: visible, minimumSize: min)
        #expect(near(oversized, CGRect(x: 0, y: -1242, width: 2048, height: 1242)))
        // Внутри — без изменений.
        let inside = CGRect(x: 10, y: -1000, width: 500, height: 300)
        #expect(near(RestorePlanner.clamp(inside, to: visible, minimumSize: min), inside))
    }

    @Test("Прижим попадает в план и помечает перемещение подрезанным")
    func clampedMoveIsFlagged() {
        let pair = collapsedPair(rel: CGRect(x: 100, y: 5, width: 800, height: 600))  // верх в зоне строки меню
        let plan = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas)
        #expect(plan.moves.count == 1)
        #expect(near(plan.moves[0].to, CGRect(x: 100, y: -1242, width: 800, height: 600)))
        #expect(plan.moves[0].wasClamped)
    }

    @Test("Размер не уменьшается ниже выученного минимума приложения")
    func clampsToLearnedMinimumSize() {
        let pair = collapsedPair(rel: CGRect(x: 100, y: 100, width: 400, height: 300))
        let options = PlanOptions(minimumSizes: [app: CGSize(width: 600, height: 500)])
        let plan = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas, options: options)
        #expect(plan.moves.count == 1)
        #expect(near(plan.moves[0].to, CGRect(x: 100, y: -1180, width: 600, height: 500)))
        #expect(plan.moves[0].wasClamped)
        // Минимум других приложений не влияет.
        let other = PlanOptions(minimumSizes: ["com.example.other": CGSize(width: 900, height: 900)])
        let untouched = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas, options: other)
        #expect(near(untouched.moves[0].to, CGRect(x: 100, y: -1180, width: 400, height: 300)))
    }

    @Test("Уже на месте в пределах допуска — окно не трогаем; чуть дальше допуска — двигаем")
    func skipsWhenAlreadyWithinTolerance() {
        let pair = collapsedPair()
        let target = CGRect(x: 100, y: -1180, width: 800, height: 600)
        var close = pair.live
        close.frame = CGRect(x: target.minX + 2, y: target.minY - 2, width: target.width + 3, height: target.height - 3)
        let skipped = RestorePlanner.plan(records: [pair.record], scan: scan([close]), areas: areas)
        #expect(skipped.moves.isEmpty)
        #expect(skipped.skipped(.alreadyInPlace) == 1)

        var far = pair.live
        far.frame = CGRect(x: target.minX + 3, y: target.minY, width: target.width, height: target.height)
        let moved = RestorePlanner.plan(records: [pair.record], scan: scan([far]), areas: areas)
        #expect(moved.moves.count == 1 && moved.skipped.isEmpty)
    }

    @Test("Свёрнутые и полноэкранные окна не двигаем и не переключаем, а сообщаем")
    func minimizedAndFullScreenAreReportedNeverMoved() {
        let pair = collapsedPair()
        var minimized = pair.live
        minimized.isMinimized = true
        var fullScreen = pair.live
        fullScreen.isFullScreen = true

        let first = RestorePlanner.plan(records: [pair.record], scan: scan([minimized]), areas: areas)
        #expect(first.moves.isEmpty && first.skipped(.minimized) == 1)
        let second = RestorePlanner.plan(records: [pair.record], scan: scan([fullScreen]), areas: areas)
        #expect(second.moves.isEmpty && second.skipped(.fullScreen) == 1)

        // Запись была свёрнута/полноэкранной, а окно сейчас обычное: состояние тоже не навязываем.
        var minimizedRecord = pair.record
        minimizedRecord.isMinimized = true
        let third = RestorePlanner.plan(records: [minimizedRecord], scan: scan([pair.live]), areas: areas)
        #expect(third.moves.isEmpty && third.skipped(.minimized) == 1)
        var fullScreenRecord = pair.record
        fullScreenRecord.isFullScreen = true
        let fourth = RestorePlanner.plan(records: [fullScreenRecord], scan: scan([pair.live]), areas: areas)
        #expect(fourth.moves.isEmpty && fourth.skipped(.fullScreen) == 1)
    }

    @Test("Окно приложения без записи (чужое, незнакомое) никогда не попадает в план")
    func windowWithoutRecordIsNeverTouched() {
        let pair = collapsedPair()
        let stranger = Fixture.live(7, "com.example.stranger", title: "Чужое", frame: CGRect(x: 300, y: 300, width: 700, height: 500))
        let extraOfKnownApp = Fixture.live(8, app, title: "Совсем другое окно", frame: CGRect(x: 400, y: 400, width: 300, height: 200), ordinal: 9)
        let plan = RestorePlanner.plan(
            records: [pair.record], scan: scan([pair.live, stranger, extraOfKnownApp], running: [app, "com.example.stranger"]), areas: areas
        )
        #expect(plan.moves.map(\.handle) == [pair.live.handle])
        #expect(plan.untouchedWindows == 2)
    }

    @Test("Приложение не запущено — запись отложена с причиной, ничего не запускается и не двигается")
    func notRunningAppIsReported() {
        let record = Fixture.record("com.example.closed", title: "Закрытое", slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 800, height: 600))
        let plan = RestorePlanner.plan(records: [record], scan: scan([], running: [app]), areas: areas)
        #expect(plan.moves.isEmpty)
        #expect(plan.pending == [PendingRecord(recordID: record.id, bundleID: "com.example.closed", reason: .appNotRunning)])
    }

    @Test("Причины отложенных записей различаются: нет совпадения, окно не видно Accessibility, приложение не отвечает, нет экрана")
    func pendingReasons() {
        func record(_ bundle: String, slot: SlotID = Fixture.left) -> WindowRecord {
            Fixture.record(bundle, title: "Окно", slot: slot, frame: Fixture.frame(on: slot, x: 0, y: 0, width: 800, height: 600))
        }
        let noMatch = record("com.example.running")
        let otherSpace = record("com.example.space")
        let frozen = record("com.example.frozen")
        let nowhere = record("com.example.nowhere", slot: Fixture.right)
        let cgOnly = [CGOnlyWindow(number: 5, pid: 5, bundleID: "com.example.space", bounds: CGRect(x: 0, y: 0, width: 800, height: 600), classification: .otherSpace)]
        var withoutRight = areas
        withoutRight[Fixture.right] = nil
        let plan = RestorePlanner.plan(
            records: [noMatch, otherSpace, frozen, nowhere],
            scan: scan([], running: ["com.example.running", "com.example.space", "com.example.frozen", "com.example.nowhere"], cgOnly: cgOnly, unresponsive: ["com.example.frozen"]),
            areas: withoutRight
        )
        let reasons = Dictionary(uniqueKeysWithValues: plan.pending.map { ($0.bundleID, $0.reason) })
        #expect(reasons["com.example.running"] == .noMatch)
        #expect(reasons["com.example.space"] == .windowNotVisible)
        #expect(reasons["com.example.frozen"] == .appUnresponsive)
        #expect(reasons["com.example.nowhere"] == .displayMissing)
    }

    @Test("Совпавшая запись, чьего экрана сейчас нет, откладывается, а окно остаётся на месте")
    func matchedRecordOnMissingDisplayIsPending() {
        let record = Fixture.record(app, title: "Док", slot: Fixture.right, frame: Fixture.frame(on: Fixture.right, x: 0, y: 0, width: 800, height: 600))
        let live = Fixture.live(1, app, title: "Док", frame: CGRect(x: 50, y: 50, width: 800, height: 600))
        var withoutRight = areas
        withoutRight[Fixture.right] = nil
        let plan = RestorePlanner.plan(records: [record], scan: scan([live]), areas: withoutRight)
        #expect(plan.moves.isEmpty)
        #expect(plan.pending.map(\.reason) == [.displayMissing])
    }

    @Test("Запись, которую владелец сдвинул после нашего применения, не трогаем; три применения — предел")
    func ownerOverrideAndAttemptLimit() {
        let pair = collapsedPair()
        let overridden = PlanOptions(overridden: [pair.record.id])
        let first = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas, options: overridden)
        #expect(first.moves.isEmpty && first.skipped(.ownerOverridden) == 1)

        let two = PlanOptions(attempts: [pair.record.id: 2])
        #expect(RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas, options: two).moves.count == 1)
        let three = PlanOptions(attempts: [pair.record.id: 3])
        let limited = RestorePlanner.plan(records: [pair.record], scan: scan([pair.live]), areas: areas, options: three)
        #expect(limited.moves.isEmpty && limited.skipped(.attemptLimit) == 1)
    }

    @Test("Повтор отложенных: в план входят только указанные записи")
    func onlySelectedRecords() {
        let one = collapsedPair(title: "Раз")
        var two = collapsedPair(rel: CGRect(x: 900, y: 100, width: 700, height: 500), title: "Два")
        two.live.handle = Fixture.handle(2)
        let options = PlanOptions(onlyRecords: [two.record.id])
        let plan = RestorePlanner.plan(records: [one.record, two.record], scan: scan([one.live, two.live]), areas: areas, options: options)
        #expect(plan.moves.map(\.recordID) == [two.record.id])
    }

    @Test("План детерминирован: тот же вход — тот же результат")
    func planIsDeterministic() {
        let pairs = (0..<5).map { index -> (WindowRecord, LiveWindow) in
            let record = Fixture.record(app, title: "Окно \(index)", ordinal: index, slot: Fixture.middle,
                                        frame: Fixture.frame(on: Fixture.middle, x: CGFloat(index) * 100, y: 100, width: 500, height: 400))
            let live = Fixture.live(UInt64(index + 1), app, title: "Окно \(index)", frame: CGRect(x: 20 + CGFloat(index) * 15, y: 40, width: 500, height: 400), ordinal: index)
            return (record, live)
        }
        let records = pairs.map(\.0)
        let windows = pairs.map(\.1)
        let first = RestorePlanner.plan(records: records, scan: scan(windows), areas: areas)
        for _ in 0..<5 {
            #expect(RestorePlanner.plan(records: records, scan: scan(windows.reversed()), areas: areas).moves.sorted { $0.recordID.uuidString < $1.recordID.uuidString }
                == first.moves.sorted { $0.recordID.uuidString < $1.recordID.uuidString })
        }
        #expect(first.moves.count == 5)
    }
}
