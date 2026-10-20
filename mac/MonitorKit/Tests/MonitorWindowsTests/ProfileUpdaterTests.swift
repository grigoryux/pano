import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Профиль: обновление дельтами")
struct ProfileUpdaterTests {
    private let areas = Fixture.areas()
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let app = "com.example.app"

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    /// Три окна на трёх экранах.
    private func threeWindows(offset: CGFloat = 0) -> [LiveWindow] {
        [
            Fixture.live(1, app, title: "Один", frame: Fixture.frame(on: Fixture.left, x: 100 + offset, y: 100, width: 800, height: 600), ordinal: 0),
            Fixture.live(2, app, title: "Два", frame: Fixture.frame(on: Fixture.middle, x: 200, y: 150, width: 900, height: 700), ordinal: 1),
            Fixture.live(3, app, title: "Три", frame: Fixture.frame(on: Fixture.right, x: 300, y: 200, width: 1000, height: 800), ordinal: 2),
        ]
    }

    @Test("Первый доверенный снимок записывает все обычные окна и только их")
    func firstSnapshotRecordsEveryTrackedWindow() {
        var updater = ProfileUpdater()
        let scan = threeWindows() + [
            Fixture.live(4, app, frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 100, height: 60)),  // слишком мелкое
            Fixture.live(5, app, frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 500, height: 400), subrole: "AXDialog"),
            Fixture.live(6, app, frame: CGRect(x: 9000, y: 9000, width: 500, height: 400)),  // вне всех экранов
        ]
        let result = updater.update(records: [], scan: scan, areas: areas, at: at(0))
        #expect(result.records.count == 3)
        // Обычных окон не меньше 120×80 четыре (одно из них вне всех экранов), записано три.
        #expect(result.summary.added == 3 && result.summary.windowsSeen == 4)
        #expect(Set(result.records.map(\.placement.slot)) == [Fixture.left, Fixture.middle, Fixture.right])
        #expect(updater.hasBaseline)
    }

    @Test("Запись меняется только у окна, которое мы видели сдвинувшимся; стоящие на месте не трогаются")
    func onlyMovedWindowsChange() {
        var updater = ProfileUpdater()
        var records = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0)).records
        let initial = records

        // Тот же опрос: ничего не изменилось.
        let same = updater.update(records: records, scan: threeWindows(), areas: areas, at: at(10))
        #expect(same.records.map(\.placement) == initial.map(\.placement))
        #expect(same.summary.moved == 0)
        records = same.records

        // Первое окно сдвинули на 300 пт.
        let moved = updater.update(records: records, scan: threeWindows(offset: 300), areas: areas, at: at(20))
        #expect(moved.summary.moved == 1)
        let first = moved.records.first { $0.title == "Один" }!
        #expect(near(first.placement.rel, CGRect(x: 400, y: 100, width: 800, height: 600)))
        // Остальные записи не изменились.
        for title in ["Два", "Три"] {
            let before = initial.first { $0.title == title }!
            let after = moved.records.first { $0.title == title }!
            #expect(before.placement == after.placement)
        }
    }

    @Test("Пропавшее из опроса окно из профиля не удаляется")
    func missingWindowIsNotDeleted() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0))
        // Второе окно ушло на другой стол: в опросе его нет.
        let scan = threeWindows().filter { $0.handle.token != 2 }
        let second = updater.update(records: first.records, scan: scan, areas: areas, at: at(10))
        #expect(second.records.count == 3)
        #expect(second.records.contains { $0.title == "Два" })
        // Опрос совсем без окон тоже ничего не стирает.
        let empty = updater.update(records: second.records, scan: [], areas: areas, at: at(20))
        #expect(empty.records.count == 3)
    }

    @Test("Окно, сгребённое системой при закрытых условиях, запись не портит: память о местах сброшена")
    func windowDumpedWhileGateWasClosedDoesNotPoisonTheRecord() {
        var updater = ProfileUpdater()
        let good = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0)).records

        // Экраны отключились, условия закрылись; все окна свалены на ноутбук.
        updater.invalidateBaseline()
        let dumped = [
            Fixture.live(1, app, title: "Один", frame: Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 800, height: 600), ordinal: 0),
            Fixture.live(2, app, title: "Два", frame: Fixture.frame(on: Fixture.laptop, x: 60, y: 80, width: 900, height: 700), ordinal: 1),
            Fixture.live(3, app, title: "Три", frame: Fixture.frame(on: Fixture.laptop, x: 80, y: 100, width: 1000, height: 800), ordinal: 2),
        ]
        let first = updater.update(records: good, scan: dumped, areas: areas, at: at(100))
        #expect(first.records.map(\.placement) == good.map(\.placement), "первый опрос после сброса только запоминает места")
        #expect(first.summary.moved == 0 && first.summary.added == 0)
        // Следующий опрос: окна стоят там же, где стояли в прошлый раз, — «двигались» они не на наших глазах.
        let second = updater.update(records: first.records, scan: dumped, areas: areas, at: at(110))
        #expect(second.records.map(\.placement) == good.map(\.placement))
        #expect(second.summary.moved == 0)
        // А вот владелец сдвинул одно окно уже при открытых условиях — только оно и обновляется.
        var moved = dumped
        moved[0].frame = Fixture.frame(on: Fixture.laptop, x: 400, y: 300, width: 800, height: 600)
        let third = updater.update(records: second.records, scan: moved, areas: areas, at: at(120))
        #expect(third.summary.moved == 1)
        #expect(third.records.first { $0.title == "Один" }!.placement.slot == Fixture.laptop)
        #expect(third.records.first { $0.title == "Два" }!.placement.slot == Fixture.middle)
        #expect(third.records.first { $0.title == "Три" }!.placement.slot == Fixture.right)
    }

    @Test("Новое окно, появившееся между опросами, записывается там, где появилось")
    func newWindowIsAdded() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0))
        let appeared = Fixture.live(9, "com.example.new", title: "Новое", frame: Fixture.frame(on: Fixture.middle, x: 50, y: 50, width: 700, height: 500))
        let second = updater.update(records: first.records, scan: threeWindows() + [appeared], areas: areas, at: at(10))
        #expect(second.summary.added == 1)
        let record = second.records.first { $0.bundleID == "com.example.new" }
        #expect(record?.placement.slot == Fixture.middle)
        // Окно, уже записанное, при следующем опросе не дублируется.
        let third = updater.update(records: second.records, scan: threeWindows() + [appeared], areas: areas, at: at(20))
        #expect(third.records.count == 4 && third.summary.added == 0)
    }

    @Test("Незнакомое окно, найденное при первом опросе после сброса, не записывается, пока не сдвинется")
    func unknownWindowAfterResetIsNotRecordedUntilItMoves() {
        var updater = ProfileUpdater()
        let known = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0)).records
        updater.invalidateBaseline()
        let stranger = Fixture.live(9, "com.example.stranger", title: "Чужое", frame: Fixture.frame(on: Fixture.laptop, x: 50, y: 50, width: 700, height: 500))
        let first = updater.update(records: known, scan: threeWindows() + [stranger], areas: areas, at: at(100))
        #expect(first.records.count == 3, "могло быть сгребено системой")
        let second = updater.update(records: first.records, scan: threeWindows() + [stranger], areas: areas, at: at(110))
        #expect(second.records.count == 3, "стоит на месте — не записываем")
        var moved = stranger
        moved.frame.origin.x += 200
        let third = updater.update(records: second.records, scan: threeWindows() + [moved], areas: areas, at: at(120))
        #expect(third.records.count == 4, "сдвинули на наших глазах — записываем")
    }

    @Test("Окно, пропавшее из опроса (другой стол) и вернувшееся на другом месте, не получает второй записи и не портит прежнюю")
    func windowReturningFromAnotherSpaceKeepsItsRecord() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0))
        let original = first.records.first { $0.title == "Один" }!
        // Первое окно ушло на другой стол: в опросе его нет, остальные стоят.
        let without = threeWindows().filter { $0.handle.token != 1 }
        let second = updater.update(records: first.records, scan: without, areas: areas, at: at(10))
        #expect(second.records.count == 3)
        // Оно вернулось сгребённым на ноутбук: другой размер, другой экран, другой заголовок и порядок — сопоставление
        // с записью не прошло бы. Но окно уже знакомо и привязано: новой записи нет, прежняя не тронута.
        var back = threeWindows()[0]
        back.title = "Совсем другой заголовок"
        back.ordinal = 5
        back.frame = Fixture.frame(on: Fixture.laptop, x: 50, y: 50, width: 400, height: 300)
        let third = updater.update(records: second.records, scan: without + [back], areas: areas, at: at(20))
        #expect(third.records.count == 3, "дубликата с местом на ноутбуке нет")
        #expect(third.records.first { $0.id == original.id }?.placement == original.placement)
        #expect(third.summary.added == 0 && third.summary.moved == 0)
        // Дальше оно стоит на том же месте — запись по-прежнему не трогается.
        let fourth = updater.update(records: third.records, scan: without + [back], areas: areas, at: at(30))
        #expect(fourth.records.first { $0.id == original.id }?.placement == original.placement)
    }

    @Test("Окна завершившегося процесса забываются: запись освобождается и новое окно перезапущенного приложения её занимает")
    func deadProcessReleasesItsRecords() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: threeWindows(), areas: areas, alivePIDs: [100], at: at(0))
        // Приложение перезапущено: другой процесс, другое окно того же вида.
        let reborn = Fixture.live(50, app, title: "Один", frame: Fixture.frame(on: Fixture.laptop, x: 40, y: 40, width: 800, height: 600), pid: 200, ordinal: 0)
        let second = updater.update(records: first.records, scan: [reborn], areas: areas, alivePIDs: [200], at: at(10))
        #expect(second.records.count == 3, "новой записи нет")
        #expect(second.summary.bound == 1 && second.summary.added == 0)

        // Если бы про завершение процесса не знали, запись числилась бы занятой пропавшим окном и новое окно стало бы дубликатом.
        var forgetful = ProfileUpdater()
        let base = forgetful.update(records: [], scan: threeWindows(), areas: areas, at: at(0))
        let duplicate = forgetful.update(records: base.records, scan: [reborn], areas: areas, at: at(10))
        #expect(duplicate.records.count == 4, "без знания о процессах привязка держится сутки, и новое окно стало бы четвёртой записью")
    }

    @Test("Заголовок, сменившийся дважды у одного окна, становится летучим; одна смена — нет")
    func titleBecomesVolatile() {
        var updater = ProfileUpdater()
        var scan = threeWindows()
        var records = updater.update(records: [], scan: scan, areas: areas, at: at(0)).records
        scan[0].title = "Один (1)"
        records = updater.update(records: records, scan: scan, areas: areas, at: at(10)).records
        #expect(records.first { $0.placement.slot == Fixture.left }!.titleVolatile == false)
        #expect(records.first { $0.placement.slot == Fixture.left }!.title == "Один (1)")
        scan[0].title = "Один (2)"
        records = updater.update(records: records, scan: scan, areas: areas, at: at(20)).records
        #expect(records.first { $0.placement.slot == Fixture.left }!.titleVolatile)
        #expect(records.filter(\.titleVolatile).count == 1)
    }

    @Test("Записи без окна вытесняются по сроку, а привязанные к живому окну и свежие остаются")
    func staleUnboundRecordsArePruned() {
        var updater = ProfileUpdater()
        let live = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0)).records
        let old = Fixture.record("com.example.gone", title: "Давнее", slot: Fixture.left,
                                 frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 500, height: 400), lastSeen: t0.addingTimeInterval(-61 * 86_400))
        let recent = Fixture.record("com.example.recent", title: "Недавнее", slot: Fixture.left,
                                    frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 500, height: 400), lastSeen: t0.addingTimeInterval(-10 * 86_400))
        let result = updater.update(records: live + [old, recent], scan: threeWindows(), areas: areas, at: at(10))
        #expect(result.summary.pruned == 1)
        #expect(!result.records.contains { $0.bundleID == "com.example.gone" })
        #expect(result.records.contains { $0.bundleID == "com.example.recent" })
        #expect(result.records.count == 4)
    }

    @Test("Окно в полноэкранном режиме или свёрнутое место записи не меняет, только отметки")
    func fullScreenKeepsPlacement() {
        var updater = ProfileUpdater()
        var scan = threeWindows()
        let first = updater.update(records: [], scan: scan, areas: areas, at: at(0))
        let before = first.records.first { $0.title == "Два" }!.placement
        scan[1].isFullScreen = true
        scan[1].frame = Fixture.bounds[Fixture.middle]!
        let second = updater.update(records: first.records, scan: scan, areas: areas, at: at(10))
        let after = second.records.first { $0.title == "Два" }!
        #expect(after.isFullScreen)
        #expect(after.placement == before)
        #expect(second.summary.moved == 0)
    }

    @Test("Два одинаковых окна, поменявшихся порядком из-за смены фокуса, остаются при своих записях (привязка по окну)")
    func bindingSurvivesOrdinalSwap() {
        var updater = ProfileUpdater()
        let telegram = "ru.keepcoder.Telegram"
        let a = Fixture.live(1, telegram, title: "Чат А", frame: Fixture.frame(on: Fixture.right, x: 0, y: 0, width: 1280, height: 785), ordinal: 0)
        let b = Fixture.live(2, telegram, title: "Чат Б", frame: Fixture.frame(on: Fixture.right, x: 1280, y: 0, width: 1280, height: 785), ordinal: 1)
        let first = updater.update(records: [], scan: [a, b], areas: areas, at: at(0))
        // Владелец кликнул по Б (порядок поменялся) и сдвинул А вниз.
        var movedA = a
        movedA.ordinal = 1
        movedA.frame = Fixture.frame(on: Fixture.right, x: 0, y: 785, width: 1280, height: 785)
        var focusedB = b
        focusedB.ordinal = 0
        let second = updater.update(records: first.records, scan: [movedA, focusedB], areas: areas, at: at(10))
        let recordA = second.records.first { $0.title == "Чат А" }!
        let recordB = second.records.first { $0.title == "Чат Б" }!
        #expect(near(recordA.placement.rel, CGRect(x: 0, y: 785, width: 1280, height: 785)))
        #expect(near(recordB.placement.rel, CGRect(x: 1280, y: 0, width: 1280, height: 785)))
        #expect(recordA.ordinal == 1 && recordB.ordinal == 0, "порядок для следующего сопоставления обновляется")
    }

    @Test("Закрепление: полный снимок видимых окон, летучесть заголовка берётся у привязанных записей")
    func snapshotForPinning() {
        var updater = ProfileUpdater()
        var scan = threeWindows()
        var records = updater.update(records: [], scan: scan, areas: areas, at: at(0)).records
        scan[2].title = "Три (1)"
        records = updater.update(records: records, scan: scan, areas: areas, at: at(10)).records
        scan[2].title = "Три (2)"
        records = updater.update(records: records, scan: scan, areas: areas, at: at(20)).records
        let pinned = updater.snapshot(scan: scan + [Fixture.live(8, app, frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 50, height: 50))], areas: areas, knownRecords: records, at: at(30))
        #expect(pinned.count == 3)
        #expect(pinned.first { $0.placement.slot == Fixture.right }!.titleVolatile)
        #expect(!pinned.first { $0.placement.slot == Fixture.left }!.titleVolatile)
        // Идентификаторы новые: закреплённое не делит записи с «последним хорошим».
        #expect(Set(pinned.map(\.id)).isDisjoint(with: Set(records.map(\.id))))
    }

    @Test("Больше предельного числа записей вытесняются самые давние без окна")
    func recordCap() {
        var updater = ProfileUpdater(policy: ProfileUpdater.Policy(maximumRecords: 5))
        let live = updater.update(records: [], scan: threeWindows(), areas: areas, at: at(0)).records
        var extras: [WindowRecord] = []
        for index in 0..<6 {
            extras.append(Fixture.record("com.example.old\(index)", title: "О\(index)", slot: Fixture.left,
                                         frame: Fixture.frame(on: Fixture.left, x: 0, y: 0, width: 500, height: 400),
                                         lastSeen: t0.addingTimeInterval(-Double(index + 1) * 86_400)))
        }
        let result = updater.update(records: live + extras, scan: threeWindows(), areas: areas, at: at(10))
        #expect(result.records.count == 5)
        #expect(result.records.filter { $0.bundleID == app }.count == 3, "привязанные остаются")
        #expect(result.records.contains { $0.bundleID == "com.example.old0" } && result.records.contains { $0.bundleID == "com.example.old1" })
    }
}
