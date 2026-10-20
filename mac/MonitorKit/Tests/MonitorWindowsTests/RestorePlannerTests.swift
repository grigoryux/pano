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

    @Test("Окно, уже стоящее там, где записано, остаётся, даже если запись частично за краем экрана")
    func windowAtItsRecordedPlaceIsLeftEvenIfPartlyOffScreen() {
        // Владелец сдвинул окно так, что нижняя часть ушла за край экрана (так бывает, macOS это позволяет).
        let recorded = Fixture.frame(on: Fixture.middle, x: 200, y: 1000, width: 800, height: 500)  // низ на 220 пт ниже экрана
        let record = Fixture.record(app, title: "Док", slot: Fixture.middle, frame: recorded)
        let live = Fixture.live(1, app, title: "Док", frame: recorded)
        let plan = RestorePlanner.plan(records: [record], scan: scan([live]), areas: areas)
        #expect(plan.moves.isEmpty && plan.skipped(.alreadyInPlace) == 1)
        // А сгребённое на ноутбук окно возвращается на место с прижимом к видимой области.
        var collapsed = live
        collapsed.frame = CGRect(x: 50, y: 50, width: 800, height: 500)
        let restore = RestorePlanner.plan(records: [record], scan: scan([collapsed]), areas: areas)
        #expect(restore.moves.count == 1 && restore.moves[0].wasClamped)
        #expect(restore.moves[0].to.maxY <= 0 + 0.001, "прижато к видимой области")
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

    @Test("Пропуск по «владелец сдвинул» или «предел попыток» помнит, стоит ли окно у цели; свёрнутое и полноэкранное — нет")
    func skipsRememberWhetherTheWindowStandsAtTarget() {
        let pair = collapsedPair()
        let target = pair.record.placement.target(onDisplay: Fixture.bounds[Fixture.middle]!)
        var atTarget = pair.live
        atTarget.frame = target
        let away = pair.live  // сгребено на ноутбук

        func skip(_ window: LiveWindow, _ options: PlanOptions) -> PlanSkip? {
            RestorePlanner.plan(records: [pair.record], scan: scan([window]), areas: areas, options: options).skipped.first
        }
        let overridden = PlanOptions(overridden: [pair.record.id])
        let limited = PlanOptions(attempts: [pair.record.id: 3])
        #expect(skip(away, overridden)?.reason == .ownerOverridden && skip(away, overridden)?.windowAtTarget == false)
        #expect(skip(atTarget, overridden)?.reason == .ownerOverridden && skip(atTarget, overridden)?.windowAtTarget == true, "владелец вернул окно на запись")
        #expect(skip(away, limited)?.reason == .attemptLimit && skip(away, limited)?.windowAtTarget == false)
        #expect(skip(atTarget, limited)?.reason == .attemptLimit && skip(atTarget, limited)?.windowAtTarget == true, "после третьей попытки окно встало")
        var minimized = atTarget
        minimized.isMinimized = true
        #expect(skip(minimized, overridden)?.windowAtTarget == false, "свёрнутое окно у цели не считается")
        // Окно у цели без особых причин — обычный «уже на месте».
        let plain = skip(atTarget, PlanOptions())
        #expect(plain?.reason == .alreadyInPlace && plain?.windowAtTarget == true)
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

    @Test("Сетка 2×2 на правой панели: два окна Telegram, WhatsApp и Zalo после схлопывания возвращаются каждое в свою ячейку")
    func rightPanelGridIsRestoredCellByCell() {
        let telegram = "ru.keepcoder.Telegram"
        // Окна ставятся под строкой меню (38 пт сверху): выше видимой области macOS их не пускает.
        func cell(_ column: CGFloat, _ row: CGFloat) -> CGRect {
            Fixture.frame(on: Fixture.right, x: column * 1280, y: 40 + row * 760, width: 1280, height: 760)
        }
        let records = [
            Fixture.record(telegram, title: "Чат А", volatile: true, ordinal: 0, slot: Fixture.right, frame: cell(0, 0)),
            Fixture.record(telegram, title: "Чат Б", volatile: true, ordinal: 1, slot: Fixture.right, frame: cell(1, 0)),
            Fixture.record("net.whatsapp.WhatsApp", title: "WhatsApp", ordinal: 0, slot: Fixture.right, frame: cell(0, 1)),
            Fixture.record("com.vng.zalo", title: "Zalo", ordinal: 0, slot: Fixture.right, frame: cell(1, 1)),
        ]
        // Все четыре окна свалены на ноутбук друг на друга, один размер; заголовки Telegram уже другие.
        let collapsed = [
            Fixture.live(1, telegram, title: "Новое сообщение", frame: CGRect(x: 80, y: 80, width: 1280, height: 760), pid: 11, ordinal: 0),
            Fixture.live(2, telegram, title: "Другой чат", frame: CGRect(x: 100, y: 100, width: 1280, height: 760), pid: 11, ordinal: 1),
            Fixture.live(3, "net.whatsapp.WhatsApp", title: "WhatsApp", frame: CGRect(x: 120, y: 120, width: 1280, height: 760), pid: 12),
            Fixture.live(4, "com.vng.zalo", title: "Zalo", frame: CGRect(x: 140, y: 140, width: 1280, height: 760), pid: 13),
        ]
        let running: Set<String> = [telegram, "net.whatsapp.WhatsApp", "com.vng.zalo"]
        for windows in [collapsed, collapsed.reversed()] {
            let plan = RestorePlanner.plan(records: records, scan: scan(Array(windows), running: running), areas: areas)
            #expect(plan.moves.count == 4)
            let target = Dictionary(uniqueKeysWithValues: plan.moves.map { ($0.handle.token, $0.to) })
            #expect(near(try! #require(target[1]), cell(0, 0)), "первое окно Telegram — в левую верхнюю ячейку")
            #expect(near(try! #require(target[2]), cell(1, 0)), "второе окно Telegram — в правую верхнюю ячейку")
            #expect(near(try! #require(target[3]), cell(0, 1)))
            #expect(near(try! #require(target[4]), cell(1, 1)))
        }
    }

    @Test("Повтор отложенных: живое окно уже возвращённой записи не уходит к отложенной записи того же приложения")
    func pendingRetryDoesNotStealTheWindowOfAnotherRecord() {
        // Два окна одного приложения и одного размера на средней панели. Первая запись стоит на месте, вторая отложена
        // (её окно на другом столе). Окно первой записи похоже на вторую по размеру, порядку и экрану.
        let finder = "com.apple.finder"
        let frameOne = Fixture.frame(on: Fixture.middle, x: 100, y: 100, width: 800, height: 600)
        let frameTwo = Fixture.frame(on: Fixture.middle, x: 1000, y: 100, width: 800, height: 600)
        let first = Fixture.record(finder, title: "Один", ordinal: 0, slot: Fixture.middle, frame: frameOne)
        let second = Fixture.record(finder, title: "Два", ordinal: 1, slot: Fixture.middle, frame: frameTwo)
        let window = Fixture.live(1, finder, title: "Один", frame: frameOne, ordinal: 0)
        let plan = RestorePlanner.plan(
            records: [first, second], scan: scan([window], running: [finder]), areas: areas, options: PlanOptions(onlyRecords: [second.id])
        )
        #expect(plan.moves.isEmpty, "окно первой записи второй не отдаётся")
        #expect(plan.pending.map(\.recordID) == [second.id])
        #expect(plan.skipped.isEmpty, "первая запись не входила в этот план")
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
