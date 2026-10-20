import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

/// Окна и записи для решений по столам: приложение чата с одинаковыми окнами 1280×785 (как два окна Telegram у владельца).
private enum Desk {
    typealias D = DesksFixture
    static let chat = "com.example.chat"
    /// Место окна на правой панели.
    static let rightFrame = Fixture.frame(on: Fixture.right, x: 0, y: 0, width: 1280, height: 785)

    static func record(desktop: String?, frame: CGRect = rightFrame, slot: SlotID = Fixture.right, docURL: String? = nil) -> WindowRecord {
        var record = Fixture.record(chat, title: "Чат", volatile: true, docURL: docURL, slot: slot, frame: frame)
        record.desktopID = desktop
        return record
    }

    static func live(_ token: UInt64, frame: CGRect, desktop: WindowDesktop, docURL: String? = nil, minimized: Bool = false, fullScreen: Bool = false) -> LiveWindow {
        var window = Fixture.live(token, chat, title: "Чат", frame: frame, pid: 300, docURL: docURL, minimized: minimized, fullScreen: fullScreen)
        window.windowNumber = Int(token)
        window.desktop = desktop
        return window
    }

    /// Раскладка по `Fixture.epoch()`: на правой открыт стол 1, стол 2 скрыт.
    static let layout = D.layout()
    static let rules = DesktopRules(layout: layout)
}

@Suite("Рабочие столы: столы окон опроса")
struct DesktopScanTests {
    private typealias D = DesksFixture
    private let slotBounds = Fixture.slotBounds()

    private func scan(_ windows: [LiveWindow], cgOnly: [CGOnlyWindow] = [], onScreen: Set<Int>) -> WindowScan {
        WindowScan(windows: windows, cgOnly: cgOnly, onScreenNumbers: onScreen)
    }

    @Test("Видимое окно, о котором система говорит «неоткрытый стол» (переход или запаздывание), — на открытом столе своего экрана; «на всех столах» — по ответу")
    func visibleWindowIsOnTheOpenDesktop() {
        let visible = Desk.live(1, frame: Desk.rightFrame, desktop: .unknown)
        let sticky = Desk.live(2, frame: Desk.rightFrame, desktop: .unknown)
        let marked = DesktopScan.annotate(
            scan([visible, sticky], onScreen: [1, 2]), before: D.layout(), after: D.layout(),
            answers: [1: [D.right2], 2: [D.right1, D.right2]], slotBounds: slotBounds)
        #expect(marked.desktopsReliable && !marked.desktopsChangedDuringScan)
        #expect(marked.windows[0].desktop == .on(D.right1), "видно на экране — значит, на открытом столе, а не на неоткрытом из ответа")
        #expect(marked.windows[1].desktop == .all)
    }

    @Test("Видимое окно на стыке панелей: ответ системы — ровно один открытый стол — берётся он, а не открытый стол экрана под центром; смена стола панели под центром стол окна не меняет")
    func straddlingWindowFollowsTheSystemAnswer() {
        // Центр — на средней панели (ширина 2048), правый край заходит на правую; система относит окно к столу правой.
        let straddling = Desk.live(1, frame: Fixture.frame(on: Fixture.middle, x: 1400, y: 200, width: 1100, height: 700), desktop: .unknown)
        for middleOpen in [D.middle1, D.middle2] {
            let layout = D.layout(currents: [Fixture.middle: middleOpen])
            let marked = DesktopScan.annotate(
                scan([straddling], onScreen: [1]), before: layout, after: layout, answers: [1: [D.right1]], slotBounds: slotBounds)
            #expect(marked.windows[0].desktop == .on(D.right1), "на средней открыт \(middleOpen)")
        }
    }

    @Test("Невидимые окна — по ответу системы: свёрнутое, окна только сервера; окно без пары с окном сервера — неизвестно")
    func hiddenWindowsFollowTheAnswer() {
        let minimized = Desk.live(1, frame: Desk.rightFrame, desktop: .unknown, minimized: true)
        var unpaired = Desk.live(2, frame: Desk.rightFrame, desktop: .on("было"))
        unpaired.windowNumber = nil
        let serverOnly = CGOnlyWindow(number: 3, pid: 300, bundleID: Desk.chat, bounds: Desk.rightFrame, classification: .otherSpace)
        let closedAlive = CGOnlyWindow(number: 4, pid: 300, bundleID: Desk.chat, bounds: Desk.rightFrame, classification: .otherSpace)
        let marked = DesktopScan.annotate(
            scan([minimized, unpaired], cgOnly: [serverOnly, closedAlive], onScreen: []), before: D.layout(), after: D.layout(),
            answers: [1: [D.right2], 3: [D.right2], 4: []], slotBounds: slotBounds)
        #expect(marked.windows[0].desktop == .on(D.right2))
        #expect(marked.windows[1].desktop == .unknown, "без номера окна стол не узнать — и прежний не тянется")
        #expect(marked.cgOnly.map(\.desktop) == [.on(D.right2), WindowDesktop.none])
    }

    @Test("Файл настроек — не для решений: столы опроса неизвестны, хотя раскладка есть")
    func fileSourceIsNotReliable() {
        let marked = DesktopScan.annotate(
            scan([Desk.live(1, frame: Desk.rightFrame, desktop: .on("x"))], onScreen: [1]), before: D.layout(source: .file),
            after: D.layout(source: .file), answers: [1: [D.right1]], slotBounds: slotBounds)
        #expect(!marked.desktopsReliable && !marked.desktopsChangedDuringScan)
        #expect(marked.reliableLayout == nil && marked.desktopLayout?.source == .file)
        #expect(marked.windows[0].desktop == .unknown)
    }

    @Test("Открытый стол сменился за время опроса: столы опроса неизвестны и отмечено, что сменились")
    func desktopSwitchDuringTheScan() {
        let marked = DesktopScan.annotate(
            scan([Desk.live(1, frame: Desk.rightFrame, desktop: .unknown)], onScreen: [1]),
            before: D.layout(), after: D.layout(currents: [Fixture.right: D.right2]), answers: [1: [D.right1]], slotBounds: slotBounds)
        #expect(!marked.desktopsReliable && marked.desktopsChangedDuringScan)
        #expect(marked.windows[0].desktop == .unknown)
    }

    @Test("Опрос со столами по порядку: раскладка до, опрос, ответы по окнам опроса, раскладка после")
    func scanReadsTheLayoutAroundTheScan() async {
        let desktops = FakeDesktops()
        desktops.setAnswers([1: [D.left1], 900: [D.middle2]])
        let desktop = FakeDesktop(windows: [Scenario.arranged()[0]])
        desktop.setCGOnly([CGOnlyWindow(number: 900, pid: 600, bundleID: "com.example.mail", bounds: Desk.rightFrame, classification: .otherSpace)])
        let marked = await DesktopScan.scan(source: NumberedSource(desktop), desktops: desktops, slots: Fixture.epoch().slots)
        #expect(desktops.readingCount == 2, "до и после опроса")
        #expect(Set(desktops.askedNumbers) == [1, 900])
        #expect(marked.desktopsReliable)
        #expect(marked.windows.first?.desktop == .on(D.left1))
        #expect(marked.cgOnly.first?.desktop == .on(D.middle2))
    }
}

/// Источник окон, у которого окна Accessibility уже связаны с окнами сервера (номер = номер окна стенда) и видны.
private struct NumberedSource: WindowSource {
    let desktop: FakeDesktop
    init(_ desktop: FakeDesktop) { self.desktop = desktop }
    func cgSnapshot() async -> CGWindowSnapshot { await desktop.cgSnapshot() }
    func scan() async -> WindowScan {
        var scan = await desktop.scan()
        for index in scan.windows.indices { scan.windows[index].windowNumber = Int(scan.windows[index].handle.token) }
        scan.onScreenNumbers = Set(scan.windows.filter { !$0.isMinimized }.compactMap(\.windowNumber))
        return scan
    }
}

@Suite("Рабочие столы: запрет пары запись ↔ окно другого стола")
struct DesktopPairingTests {
    private typealias D = DesksFixture
    private let areas = Fixture.areas()

    private func paired(_ record: WindowRecord, _ live: LiveWindow, rules: DesktopRules? = Desk.rules) -> Bool {
        !WindowMatcher(areas: areas, desktops: rules).match(records: [record], live: [live]).pairs.isEmpty
    }

    @Test("Один экран, разные столы: запись второго стола не берёт двойника с открытого первого — пары нет; без столов опроса пара была бы")
    func sameScreenDifferentDesktopsNoPair() {
        let record = Desk.record(desktop: D.right2)
        let twin = Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))
        #expect(!paired(record, twin))
        #expect(paired(record, twin, rules: nil), "без надёжных столов — как раньше")
    }

    @Test("Возврат с переподключения: окно на другом экране (macOS сгребла его на ноутбук) остаётся в паре со своей записью")
    func otherScreenStaysPaired() {
        let dumped = Desk.live(1, frame: Fixture.frame(on: Fixture.laptop, x: 40, y: 60, width: 1280, height: 785), desktop: .on(D.laptop1))
        #expect(paired(Desk.record(desktop: D.right2), dumped))
    }

    @Test("Не запрещают: стол окна неизвестен, «на всех столах», «ни на одном»; у записи нет стола; стол записи удалён")
    func weakFactsDoNotForbid() {
        let record = Desk.record(desktop: D.right2)
        #expect(paired(record, Desk.live(1, frame: Desk.rightFrame, desktop: .unknown)))
        #expect(paired(record, Desk.live(1, frame: Desk.rightFrame, desktop: .all)))
        #expect(paired(record, Desk.live(1, frame: Desk.rightFrame, desktop: WindowDesktop.none)))
        #expect(paired(Desk.record(desktop: nil), Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))))
        #expect(paired(Desk.record(desktop: "удалённый-стол"), Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))))
    }

    @Test("Не запрещают: свёрнутое окно или запись, во весь экран, тот же документ")
    func stateAndDocumentDoNotForbid() {
        var minimizedRecord = Desk.record(desktop: D.right2)
        minimizedRecord.isMinimized = true
        var fullScreenRecord = Desk.record(desktop: D.right2)
        fullScreenRecord.isFullScreen = true
        let onFirst = Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))
        #expect(paired(minimizedRecord, onFirst))
        #expect(paired(fullScreenRecord, onFirst))
        #expect(paired(Desk.record(desktop: D.right2), Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1), minimized: true)))
        #expect(paired(Desk.record(desktop: D.right2), Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1), fullScreen: true)))
        #expect(paired(Desk.record(desktop: D.right2, docURL: "file:///отчёт.pages"), Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1), docURL: "file:///отчёт.pages")))
    }

    @Test("Окно, которое мы сами поставили для этой записи в этом запуске, остаётся в паре, хотя встало на другой стол экрана")
    func windowPlacedByUsStaysPaired() {
        let record = Desk.record(desktop: D.right2)
        let placed = Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))
        #expect(paired(record, placed, rules: DesktopRules(layout: Desk.layout, placed: [record.id: placed.handle])))
        let stranger = Desk.live(2, frame: Desk.rightFrame, desktop: .on(D.right1))
        #expect(!paired(record, stranger, rules: DesktopRules(layout: Desk.layout, placed: [record.id: placed.handle])), "чужое окно — нет")
    }

    @Test("То же окно (номер окна оконного сервера, с которым запись была в паре на своём столе) остаётся в паре и на другом столе экрана; окно с другим номером — нет")
    func theSameWindowStaysPaired() {
        let record = Desk.record(desktop: D.right1)
        let moved = Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right2))
        let rules = DesktopRules(layout: D.layout(currents: [Fixture.right: D.right2]), paired: [record.id: 1])
        #expect(paired(record, moved, rules: rules), "владелец перенёс окно через Mission Control — это то же окно")
        #expect(!paired(record, Desk.live(2, frame: Desk.rightFrame, desktop: .on(D.right2)), rules: rules), "двойник с другим номером — нет")
        var unnumbered = moved
        unnumbered.windowNumber = nil
        #expect(!paired(record, unnumbered, rules: rules), "у окна нет номера — не узнать, то ли это окно")
    }

    @Test("Окна, которых запрет не касается вовсе (поставлены нами по записям другого слоя), — в паре с любой записью; остальные — нет")
    func exemptWindowsArePairedWithAnyRecord() {
        let record = Desk.record(desktop: D.right2)
        let placed = Desk.live(1, frame: Desk.rightFrame, desktop: .on(D.right1))
        let rules = DesktopRules(layout: Desk.layout, exempt: [placed.handle])
        #expect(paired(record, placed, rules: rules))
        #expect(!paired(record, Desk.live(2, frame: Desk.rightFrame, desktop: .on(D.right1)), rules: rules))
    }
}

@Suite("Рабочие столы: план не уводит окно с чужого стола; запись ждёт «на столе N»")
struct DesktopPlanTests {
    private typealias D = DesksFixture
    private let areas = Fixture.areas()

    /// Двойник с открытого первого стола правой стоит не на месте; окно записи — на втором столе правой (его знает только сервер).
    private func scan(reliable: Bool = true, windowOnSecondDesktop: Bool = true) -> WindowScan {
        let twin = Desk.live(1, frame: Fixture.frame(on: Fixture.right, x: 900, y: 500, width: 1280, height: 785), desktop: .on(D.right1))
        var cgOnly: [CGOnlyWindow] = []
        if windowOnSecondDesktop {
            cgOnly.append(CGOnlyWindow(
                number: 2, pid: 300, bundleID: Desk.chat, bounds: Desk.rightFrame, classification: .otherSpace, desktop: .on(D.right2)))
        }
        return WindowScan(
            windows: [twin], cgOnly: cgOnly, runningBundleIDs: [Desk.chat], runningPIDs: [300], appsScanned: 1, windowServerCount: 2,
            onScreenNumbers: [1], desktopLayout: D.layout(), desktopsReliable: reliable)
    }

    @Test("План не двигает двойника с открытого стола; запись ждёт стол 2 на правой")
    func planLeavesTheTwinAndWaitsForTheDesktop() {
        let record = Desk.record(desktop: D.right2)
        let plan = RestorePlanner.plan(records: [record], scan: scan(), areas: areas)
        #expect(plan.moves.isEmpty, "двойник с первого стола не едет на место окна второго")
        #expect(plan.pending == [PendingRecord(
            recordID: record.id, bundleID: Desk.chat, reason: .otherDesktop, desktop: PendingDesktop(slot: Fixture.right, number: 2, id: D.right2))])
        #expect(plan.untouchedWindows == 1)
    }

    @Test("Окно записи закрыто (на её столе окон приложения нет): «окно не найдено», и ничего не двигается")
    func closedWindowIsNotFound() {
        let plan = RestorePlanner.plan(records: [Desk.record(desktop: D.right2)], scan: scan(windowOnSecondDesktop: false), areas: areas)
        #expect(plan.moves.isEmpty)
        #expect(plan.pending.map(\.reason) == [.noMatch])
        #expect(plan.pending.first?.desktop == nil)
    }

    @Test("Стол записи открыт, а окна нет — «окно не найдено»; стол записи удалён — тоже «окно не найдено», а не «другой стол», хотя окна приложения на других столах есть")
    func openOrDeletedDesktopIsNotFound() {
        var openDesktop = scan()
        openDesktop.windows = []
        openDesktop.desktopLayout = D.layout(currents: [Fixture.right: D.right2])
        let open = RestorePlanner.plan(records: [Desk.record(desktop: D.right2)], scan: openDesktop, areas: areas)
        #expect(open.pending.map(\.reason) == [.noMatch])

        var noVisible = scan()
        noVisible.windows = []
        let deleted = RestorePlanner.plan(records: [Desk.record(desktop: "удалённый-стол")], scan: noVisible, areas: areas)
        #expect(deleted.pending.map(\.reason) == [.noMatch])
        var withoutDesktops = noVisible
        withoutDesktops.desktopsReliable = false
        #expect(RestorePlanner.plan(records: [Desk.record(desktop: "удалённый-стол")], scan: withoutDesktops, areas: areas).pending.map(\.reason)
                == [.windowNotVisible], "без надёжных столов — прежний «другой стол»")
    }

    @Test("Удалённый стол пару не запрещает: запись берёт видимое окно и план его двигает")
    func deletedDesktopDoesNotForbidThePair() {
        let plan = RestorePlanner.plan(records: [Desk.record(desktop: "удалённый-стол")], scan: scan(), areas: areas)
        #expect(plan.moves.count == 1 && plan.pending.isEmpty)
    }

    @Test("Без надёжных столов опроса — как раньше: двойник становится парой, план его двигает")
    func withoutReliableDesktopsTheOldPlanStands() {
        let plan = RestorePlanner.plan(records: [Desk.record(desktop: D.right2)], scan: scan(reliable: false), areas: areas)
        #expect(plan.moves.count == 1)
    }
}
