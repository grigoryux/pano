import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Рабочие столы: стол записи в профиле")
struct DesktopProfileUpdaterTests {
    private typealias D = DesksFixture
    private let areas = Fixture.areas()
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private let chat = "com.example.chat"
    private let rules = DesktopRules(layout: DesksFixture.layout())

    private func live(_ token: UInt64, on slot: SlotID, desktop: WindowDesktop, x: CGFloat = 0) -> LiveWindow {
        var window = Fixture.live(token, chat, title: "Чат", frame: Fixture.frame(on: slot, x: x, y: 0, width: 1280, height: 785), pid: 300)
        window.windowNumber = Int(token)
        window.desktop = desktop
        return window
    }

    private func record(desktop: String?, on slot: SlotID = Fixture.right) -> WindowRecord {
        var record = Fixture.record(chat, title: "Чат", volatile: true, slot: slot, frame: Fixture.frame(on: slot, x: 0, y: 0, width: 1280, height: 785))
        record.desktopID = desktop
        return record
    }

    @Test("Перепривязка записей не уводит запись на другой стол: свободная запись второго стола не берёт двойника с открытого первого")
    func rebindingDoesNotStealAcrossDesktops() {
        var updater = ProfileUpdater()
        let onSecond = record(desktop: D.right2)
        let twin = live(1, on: Fixture.right, desktop: .on(D.right1))
        let result = updater.update(records: [onSecond], scan: [twin], areas: areas, at: t0, desktops: rules)
        #expect(result.summary.bound == 0, "двойник с первого стола к записи второго не привязан")
        #expect(result.records == [onSecond], "запись не тронута: стол и место прежние")

        var withoutDesktops = ProfileUpdater()
        let old = withoutDesktops.update(records: [onSecond], scan: [twin], areas: areas, at: t0)
        #expect(old.summary.bound == 1, "без надёжных столов — как раньше: двойник занял бы запись")
    }

    @Test("Стол записи следует за своим окном: окно открыли на другом столе — у записи новый стол; новые записи получают стол окна")
    func recordDesktopFollowsTheWindow() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: [live(1, on: Fixture.left, desktop: .on(D.left1))], areas: areas, at: t0, desktops: rules)
        #expect(first.records.map(\.desktopID) == [D.left1], "первый снимок: стол окна")
        // Владелец перетащил окно на второй стол левой и открыл его: то же окно видно на открытом теперь втором столе.
        let rules2 = DesktopRules(layout: D.layout(currents: [Fixture.left: D.left2]))
        let second = updater.update(
            records: first.records, scan: [live(1, on: Fixture.left, desktop: .on(D.left2))], areas: areas, at: t0.addingTimeInterval(10),
            desktops: rules2)
        #expect(second.records.map(\.desktopID) == [D.left2])
        #expect(second.records.first?.placement == first.records.first?.placement, "место прежнее — сменился только стол")
    }

    @Test("Опрос, где стол окна неизвестен или «ни на одном», стол записи не стирает; окно «на всех столах» — у записи стола нет")
    func unknownScanKeepsTheDesktop() {
        var updater = ProfileUpdater()
        let first = updater.update(records: [], scan: [live(1, on: Fixture.left, desktop: .on(D.left1))], areas: areas, at: t0, desktops: rules)
        let unknown = updater.update(records: first.records, scan: [live(1, on: Fixture.left, desktop: .unknown)], areas: areas, at: t0.addingTimeInterval(10))
        #expect(unknown.records.map(\.desktopID) == [D.left1])
        let closed = updater.update(records: unknown.records, scan: [live(1, on: Fixture.left, desktop: WindowDesktop.none)], areas: areas, at: t0.addingTimeInterval(20))
        #expect(closed.records.map(\.desktopID) == [D.left1])
        let sticky = updater.update(records: closed.records, scan: [live(1, on: Fixture.left, desktop: .all)], areas: areas, at: t0.addingTimeInterval(30))
        #expect(sticky.records.map(\.desktopID) == [nil])
    }

    @Test("Закрепление: записи снимка получают стол своего окна (свёрнутое — свой, по ответу системы)")
    func snapshotRecordsCarryDesktops() {
        let updater = ProfileUpdater()
        var minimized = live(2, on: Fixture.right, desktop: .on(D.right2), x: 400)
        minimized.isMinimized = true
        let records = updater.snapshot(
            scan: [live(1, on: Fixture.right, desktop: .on(D.right1)), minimized, live(3, on: Fixture.left, desktop: .unknown)],
            areas: areas, knownRecords: [], at: t0)
        #expect(records.map(\.desktopID) == [D.right1, D.right2, nil])
    }
}

@Suite("Рабочие столы: «Запомнить» помнит все столы")
struct DesktopPinningTests {
    private typealias D = DesksFixture
    private let chat = "com.example.chat"
    private let mail = "com.example.mail"
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private func record(_ bundleID: String, desktop: String?, on slot: SlotID = Fixture.right, seen: Double = 0, title: String = "") -> WindowRecord {
        var record = Fixture.record(bundleID, title: title, slot: slot, frame: Fixture.frame(on: slot, x: 10, y: 10, width: 900, height: 700),
                                    lastSeen: t0.addingTimeInterval(seen))
        record.desktopID = desktop
        return record
    }

    private func serverWindow(_ number: Int, _ bundleID: String, desktop: String) -> CGOnlyWindow {
        CGOnlyWindow(number: number, pid: 300, bundleID: bundleID, bounds: CGRect(x: 2100, y: -1400, width: 900, height: 700),
                     classification: .otherSpace, desktop: .on(desktop))
    }

    private func scan(_ cgOnly: [CGOnlyWindow]) -> WindowScan {
        WindowScan(cgOnly: cgOnly, desktopLayout: D.layout(), desktopsReliable: true)
    }

    private var sequentialIDs: () -> UUID {
        var counter = 0
        return {
            counter += 1
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", counter))!
        }
    }

    @Test("«Запомнить» на столе 1 сохраняет стол 2: закреплённая запись неоткрытого стола переносится, открытый стол заменён снимком")
    func pinningOnTheFirstDesktopKeepsTheSecond() {
        let snapshot = [record(chat, desktop: D.right1, title: "снимок")]
        let openOld = record(chat, desktop: D.right1, title: "прежняя открытого")
        let second = record(chat, desktop: D.right2, title: "второй стол")
        // На открытом столе тоже бывает окно, которое знает только оконный сервер (свёрнутое без пары с Accessibility): его запись
        // всё равно не переносится — открытый стол целиком по снимку, иначе запись задвоилась бы.
        let result = DesktopPinning.merge(
            snapshot: snapshot, pinned: [openOld, second], lastGood: [],
            scan: scan([serverWindow(1, chat, desktop: D.right2), serverWindow(2, chat, desktop: D.right1)]), layout: D.layout())
        #expect(result.records.map(\.title) == ["снимок", "второй стол"], "\(result.records.map(\.title))")
        #expect(result.carried == 1 && result.filled == 0)
        #expect(result.records.last?.id == second.id, "перенесённая запись — та же, с тем же номером")
    }

    @Test("Не переносятся: записи удалённого стола, стола во весь экран и записи без стола")
    func deletedFullScreenAndUnknownAreDropped() {
        let pinned = [
            record(chat, desktop: "удалённый-стол"), record(chat, desktop: D.middleFull, on: Fixture.middle), record(chat, desktop: nil),
        ]
        let result = DesktopPinning.merge(
            snapshot: [], pinned: pinned, lastGood: [],
            scan: scan([serverWindow(1, chat, desktop: "удалённый-стол"), serverWindow(2, chat, desktop: D.middleFull)]), layout: D.layout())
        #expect(result.records.isEmpty && result.carried == 0)
    }

    @Test("Предел против дублей: со стола переносится не больше записей, чем окон приложения сейчас на нём, свежие первыми; окон нет — запись выпадает")
    func carriedRecordsAreLimitedByWindows() {
        let older = record(chat, desktop: D.right2, seen: 0, title: "старая")
        let fresher = record(chat, desktop: D.right2, seen: 100, title: "свежая")
        let gone = record(mail, desktop: D.right2, title: "окно перетащили на другой стол")
        let result = DesktopPinning.merge(
            snapshot: [], pinned: [older, fresher, gone], lastGood: [], scan: scan([serverWindow(1, chat, desktop: D.right2)]), layout: D.layout())
        #expect(result.records.map(\.title) == ["свежая"])
        #expect(result.carried == 1)
    }

    @Test("Неоткрытый стол без закреплённых записей заполняется копиями записей «последнего хорошего» этого стола: новые номера, тот же предел")
    func emptyDesktopsAreFilledFromLastGood() {
        let fromLastGood = record(mail, desktop: D.left2, on: Fixture.left, title: "из последнего удачного")
        let result = DesktopPinning.merge(
            snapshot: [], pinned: [], lastGood: [fromLastGood, record(mail, desktop: D.left2, on: Fixture.left, seen: -10)],
            scan: scan([serverWindow(1, mail, desktop: D.left2)]), layout: D.layout(), makeID: sequentialIDs)
        #expect(result.records.map(\.title) == ["из последнего удачного"])
        #expect(result.filled == 1 && result.carried == 0)
        #expect(result.records.first?.id != fromLastGood.id, "копия под новым номером: «последнее хорошее» не делит записи с закреплённым")
        #expect(result.records.first?.desktopID == D.left2)
    }

    @Test("Открыт стол программы во весь экран — обычные столы этого экрана скрыты: их записи переносятся")
    func fullScreenOpenHidesTheRegularDesktops() {
        let layout = D.layout(currents: [Fixture.middle: D.middleFull])
        let first = record(chat, desktop: D.middle1, on: Fixture.middle, title: "первый стол средней")
        let result = DesktopPinning.merge(
            snapshot: [], pinned: [first], lastGood: [],
            scan: WindowScan(cgOnly: [serverWindow(1, chat, desktop: D.middle1)], desktopLayout: layout, desktopsReliable: true), layout: layout)
        #expect(result.records.map(\.title) == ["первый стол средней"])
    }
}

@Suite("Рабочие столы: стол записи в файле окон")
struct RecordDesktopFileTests {
    private let placement = Placement(frame: CGRect(x: 2100, y: -1400, width: 900, height: 700), slot: Fixture.right, displayBounds: Fixture.bounds[Fixture.right]!)

    @Test("Стол записи пишется в файл и читается обратно; файл прежней сборки без стола читается — стол неизвестен")
    func desktopRoundTripsAndOldFilesRead() throws {
        let record = WindowRecord(bundleID: "com.example.chat", title: "Чат", ordinal: 0, placement: placement, desktopID: "R2-0000")
        let data = try JSONEncoder().encode(record)
        #expect(try JSONDecoder().decode(WindowRecord.self, from: data) == record)
        #expect(String(decoding: data, as: UTF8.self).contains("\"desktopID\""))

        let withoutDesktop = WindowRecord(bundleID: "com.example.chat", title: "Чат", ordinal: 0, placement: placement)
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(withoutDesktop)) as? [String: Any])
        object["desktopID"] = nil  // как писала прежняя сборка
        let old = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(WindowRecord.self, from: old).desktopID == nil)
    }
}
