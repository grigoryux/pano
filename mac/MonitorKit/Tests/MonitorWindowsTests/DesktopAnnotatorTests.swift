import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Рабочие столы: разметка окон по столам")
struct DesktopAnnotatorTests {
    private let slotBounds = Fixture.slotBounds()
    private typealias D = DesksFixture

    @Test("Ответ источника → стол окна: нет ответа — неизвестно; [] — ни на одном (закрыто, но живо); один стол — он; два и больше — на всех столах")
    func answerToDesktop() {
        #expect(DesktopAnnotator.desktop(answer: nil) == .unknown)
        #expect(DesktopAnnotator.desktop(answer: []) == .none)
        #expect(DesktopAnnotator.desktop(answer: [D.left2]) == .on(D.left2))
        #expect(DesktopAnnotator.desktop(answer: [D.left2, D.left2]) == .on(D.left2), "повтор одного стола — всё ещё один стол")
        #expect(DesktopAnnotator.desktop(answer: [D.left1, D.left2]) == .all)
    }

    @Test("Кого спросить: пустой кэш — всех; запомненное, согласное с видимостью, — никого")
    func askOnlyWhatIsNotKnown() {
        let layout = D.layout()
        let windows = [
            D.entry(1, on: Fixture.left), D.entry(2, on: Fixture.left, onScreen: false), D.entry(3, on: Fixture.middle, onScreen: false),
            D.entry(4, on: Fixture.right),
        ]
        #expect(DesktopAnnotator.numbersToAsk(windows, layout: layout, cache: [:]) == [1, 2, 3, 4])
        let cache: [Int: WindowDesktop] = [1: .on(D.left1), 2: .on(D.left2), 3: .none, 4: .all]
        #expect(DesktopAnnotator.numbersToAsk(windows, layout: layout, cache: cache).isEmpty)
    }

    @Test("Кого спросить снова: «неизвестные»; запомненный открытый стол, а окна на экране нет; запомненный закрытый, а окно на экране; закрытое живое окно снова видно; стола больше нет")
    func askAgainWhenVisibilityContradicts() {
        let layout = D.layout()
        let windows = [
            D.entry(1, on: Fixture.left, onScreen: false),  // запомнено на открытом L1, а не видно: ушло на другой стол или свёрнуто
            D.entry(2, on: Fixture.left),                    // запомнено на закрытом L2, а видно: перенесли сюда
            D.entry(3, on: Fixture.middle),                  // было «ни на одном», а теперь на экране
            D.entry(4, on: Fixture.middle, onScreen: false), // неизвестное спрашивается всегда
            D.entry(5, on: Fixture.right, onScreen: false),  // стол удалили
        ]
        let cache: [Int: WindowDesktop] = [1: .on(D.left1), 2: .on(D.left2), 3: .none, 4: .unknown, 5: .on("удалённый")]
        #expect(DesktopAnnotator.numbersToAsk(windows, layout: layout, cache: cache) == [1, 2, 3, 4, 5])
    }

    @Test("Без источника столов спрашивать некого")
    func noSourceAsksNobody() {
        let layout = DesktopLayout.make(.none, slots: Fixture.epoch().slots)
        #expect(DesktopAnnotator.numbersToAsk([D.entry(1, on: Fixture.left)], layout: layout, cache: [:]).isEmpty)
    }

    @Test("Разметка: спрошенным — ответ, остальным — запомненное; кэш только из живых окон и хранит ответы, а не выводы")
    func annotateUsesAnswersThenCache() {
        let layout = D.layout()
        let windows = [D.entry(1, on: Fixture.left, onScreen: false), D.entry(2, on: Fixture.middle, onScreen: false), D.entry(3, on: Fixture.right)]
        let marked = DesktopAnnotator.annotate(
            windows, layout: layout, slotBounds: slotBounds, cache: [2: .on(D.middle2), 99: .on(D.left1)], asked: [1, 3], answers: [1: [D.left2]])
        #expect(marked.desktops[1] == .on(D.left2))
        #expect(marked.desktops[2] == .on(D.middle2), "не спрашивали — из кэша")
        #expect(marked.desktops[3] == .on(D.right1), "спросили, ответа нет, но окно видно — на открытом столе своего экрана")
        #expect(marked.cache == [1: .on(D.left2), 2: .on(D.middle2), 3: .unknown], "окна 99 больше нет; в кэше ответ «не знаю», а не вывод")
    }

    @Test("Видимое окно у точного источника: ответу «на столе N» верим, промолчал или сказал «ни на одном» — открытый стол экрана; «на всех» — на всех")
    func exactSourceAndVisibleWindows() {
        let layout = D.layout(currents: [Fixture.left: D.left1])
        let windows = [D.entry(1, on: Fixture.left), D.entry(2, on: Fixture.left), D.entry(3, on: Fixture.left), D.entry(4, on: Fixture.left)]
        let marked = DesktopAnnotator.annotate(
            windows, layout: layout, slotBounds: slotBounds, cache: [:], asked: [1, 2, 3, 4],
            answers: [1: [D.left2], 2: [], 4: [D.left1, D.left2]])
        #expect(marked.desktops[1] == .on(D.left2), "система отвечает сразу — ей верим и для видимых окон")
        #expect(marked.desktops[2] == .on(D.left1))
        #expect(marked.desktops[3] == .on(D.left1))
        #expect(marked.desktops[4] == .all)
    }

    @Test("Видимое окно у файла настроек — всегда на открытом столе своего экрана: файл отстаёт и помнит окно на прежнем столе")
    func fileSourceTrustsVisibility() {
        let layout = D.layout(source: .file)
        let marked = DesktopAnnotator.annotate(
            [D.entry(1, on: Fixture.middle), D.entry(2, on: Fixture.middle, onScreen: false)], layout: layout, slotBounds: slotBounds,
            cache: [:], asked: [1, 2], answers: [1: [D.middle2], 2: [D.middle2]])
        #expect(marked.desktops[1] == .on(D.middle1))
        #expect(marked.desktops[2] == .on(D.middle2), "невидимое — по файлу")
    }

    @Test("Без источника: видимое окно — на «том, что сейчас на экране», невидимое — неизвестно")
    func noSourceVisibility() {
        let layout = DesktopLayout.make(.none, slots: Fixture.epoch().slots)
        let marked = DesktopAnnotator.annotate(
            [D.entry(1, on: Fixture.left), D.entry(2, on: Fixture.left, onScreen: false)], layout: layout, slotBounds: slotBounds,
            cache: [:], asked: [], answers: [:])
        #expect(marked.desktops[1] == .on(DesktopLayout.nowID(Fixture.left)))
        #expect(marked.desktops[2] == .unknown)
        #expect(marked.cache.isEmpty, "без источника помнить нечего")
    }

    @Test("Промахи для самопроверки: видимое окно, отнесённое не к открытому столу своего экрана (или ни к какому), — промах; «на всех» — не промах")
    func visibilityMisses() {
        let layout = D.layout()
        let windows = [
            D.entry(1, on: Fixture.left), D.entry(2, on: Fixture.left), D.entry(3, on: Fixture.left), D.entry(4, on: Fixture.left),
            D.entry(5, on: Fixture.left, onScreen: false),
        ]
        let answers: [Int: [String]] = [1: [D.left1], 2: [D.left1, D.left2], 3: [D.left2], 5: [D.left2]]
        #expect(DesktopAnnotator.visibilityMisses(windows, layout: layout, slotBounds: slotBounds, answers: answers) == 2, "окно 3 не на открытом, у окна 4 ответа нет")
    }

    @Test("Видимые окна по виду ответа системы: свой экран, открытый стол соседнего (окно на стыке панелей), неоткрытый стол, «на всех», без ответа")
    func visibleAnswersBreakdown() {
        let layout = D.layout()
        let windows = [
            D.entry(1, on: Fixture.left), D.entry(2, on: Fixture.left), D.entry(3, on: Fixture.left), D.entry(4, on: Fixture.left),
            D.entry(5, on: Fixture.left), D.entry(6, on: Fixture.left, onScreen: false),
        ]
        let answers: [Int: [String]] = [1: [D.left1], 2: [D.middle1], 3: [D.left2], 4: [D.left1, D.left2], 6: [D.left2]]
        var expected = DesktopAnnotator.VisibleAnswers()
        expected.ownScreenOpen = 1
        expected.otherScreenOpen = 1
        expected.closed = 1
        expected.all = 1
        expected.missing = 1
        #expect(DesktopAnnotator.visibleAnswers(windows, layout: layout, slotBounds: slotBounds, answers: answers) == expected)
    }
}

@Suite("Рабочие столы: столы и окна для окна программы")
struct DesksComposerTests {
    private let slotBounds = Fixture.slotBounds()
    private typealias D = DesksFixture
    private let mail = "com.example.mail"
    private let chat = "com.example.chat"
    private let notes = "com.example.notes"

    private func compose(_ windows: [CGWindowEntry], _ desktops: [Int: WindowDesktop], layout: DesktopLayout = D.layout()) -> DesksReport {
        DesksComposer.compose(layout: layout, windows: windows, desktops: desktops, slotBounds: slotBounds)
    }

    @Test("Только раскладка (окно закрыто): столы каждого экрана с номерами и открытым, без приложений и окон")
    func layoutOnly() {
        let report = DesksComposer.layoutOnly(D.layout())
        #expect(report.source == .exact && report.windows.isEmpty)
        let middle = report.screens.first { $0.slot == Fixture.middle }
        #expect(middle?.desktops == [
            DeskEntry(id: D.middle1, number: 1, isCurrent: true), DeskEntry(id: D.middle2, number: 2), DeskEntry(id: D.middleFull, number: nil, isFullScreen: true),
        ])
        #expect(report.screens.allSatisfy { $0.everywhere.isEmpty && $0.unknown.isEmpty && $0.desktops.allSatisfy { $0.apps.isEmpty } })
        #expect(report.unseenMisplaced == 0 && DesksComposer.layoutOnly(D.layout(), misplaced: 2).unseenMisplaced == 2)
        #expect(compose([], [:]).unseenMisplaced == nil, "окна перечислены — рамки на них самих")
    }

    @Test("Приложения по столам: окна своего стола, по убыванию числа окон и по идентификатору; окна чужих столов — на своих столах")
    func appsPerDesktop() {
        let windows = [
            D.entry(1, mail, on: Fixture.middle), D.entry(2, chat, on: Fixture.middle), D.entry(3, chat, on: Fixture.middle),
            D.entry(4, notes, on: Fixture.middle, onScreen: false), D.entry(5, mail, on: Fixture.middle, onScreen: false),
        ]
        let report = compose(windows, [1: .on(D.middle1), 2: .on(D.middle1), 3: .on(D.middle1), 4: .on(D.middle2), 5: .on(D.middle2)])
        let middle = report.screens.first { $0.slot == Fixture.middle }!
        #expect(middle.desktops[0].apps == [AppCount(bundleID: chat, windows: 2), AppCount(bundleID: mail, windows: 1)])
        #expect(middle.desktops[1].apps == [AppCount(bundleID: mail, windows: 1), AppCount(bundleID: notes, windows: 1)])
        #expect(middle.desktops[2].apps.isEmpty)
    }

    @Test("«Ни на одном столе» — нигде; «на всех столах» — в своей строке и на холсте каждого стола; стол неизвестен — в строке «неизвестно», но не на холсте")
    func noneAllAndUnknown() {
        let windows = [
            D.entry(1, mail, on: Fixture.left, onScreen: false), D.entry(2, chat, on: Fixture.left), D.entry(3, notes, on: Fixture.left, onScreen: false),
        ]
        let report = compose(windows, [1: .none, 2: .all, 3: .unknown])
        let left = report.screens.first { $0.slot == Fixture.left }!
        #expect(left.desktops.allSatisfy { $0.apps.isEmpty }, "закрытое живое окно не считается нигде")
        #expect(left.everywhere == [AppCount(bundleID: chat, windows: 1)])
        #expect(left.unknown == [AppCount(bundleID: notes, windows: 1)])
        #expect(report.windows.map(\.number) == [2], "на холсте — только окно «на всех столах»")
        #expect(report.windows.first?.desktopID == nil)
    }

    @Test("Окно переставили: на том же экране меняется только место; на другом — его экран, открытый там стол и порядок среди его окон; «на всех столах» остаётся на всех")
    func movedWindow() {
        let windows = [
            D.entry(1, mail, on: Fixture.left), D.entry(2, chat, on: Fixture.middle), D.entry(3, notes, on: Fixture.left), D.entry(4, mail, on: Fixture.middle),
        ]
        let report = compose(windows, [1: .on(D.left1), 2: .on(D.middle1), 3: .on(D.left1), 4: .all])
        func moved(_ number: Int, to frame: CGRect) -> DesksReport {
            DesksComposer.moved(report, number: number, to: frame, layout: D.layout(currents: [Fixture.right: D.right2]), slotBounds: slotBounds)
        }
        func window(_ number: Int, in report: DesksReport) -> DeskWindowEntry? { report.windows.first { $0.number == number } }

        let near = Fixture.frame(on: Fixture.left, x: 300, y: 200, width: 700, height: 500)
        var expected = report
        expected.windows[expected.windows.firstIndex { $0.number == 3 }!].frame = near
        #expect(moved(3, to: near) == expected, "тот же экран — меняется только рамка")

        let onMiddle = Fixture.frame(on: Fixture.middle, x: 60, y: 60, width: 700, height: 500)
        let across = moved(1, to: onMiddle)
        #expect(window(1, in: across) == DeskWindowEntry(number: 1, slot: Fixture.middle, frame: onMiddle, desktopID: D.middle1, bundleID: mail, order: 0),
                "было впереди всех — впереди и на новом экране")
        #expect(window(2, in: across)?.order == 1 && window(4, in: across)?.order == 2, "остальные подвинулись")
        #expect(window(3, in: across)?.order == 0, "на прежнем экране оставшееся — впереди")

        let onRight = Fixture.frame(on: Fixture.right, x: 60, y: 60, width: 700, height: 500)
        #expect(window(1, in: moved(1, to: onRight))?.desktopID == D.right2, "стол — открытый на новом экране")
        #expect(window(4, in: moved(4, to: onRight))?.slot == Fixture.right)
        #expect(window(4, in: moved(4, to: onRight))?.desktopID == nil, "окно «на всех столах» остаётся на всех")
        #expect(moved(99, to: onRight) == report, "окна с таким номером на холсте нет — ничего не меняется")
    }

    @Test("Окно не на экране, хотя его стол открыт, — свёрнуто или приложение скрыто: на столе его не видно, не считается; «на всех» не на экране — тоже")
    func minimizedOnTheOpenDesktopIsSkipped() {
        let windows = [D.entry(1, mail, on: Fixture.left, onScreen: false), D.entry(2, chat, on: Fixture.left, onScreen: false)]
        let report = compose(windows, [1: .on(D.left1), 2: .all])
        let left = report.screens.first { $0.slot == Fixture.left }!
        #expect(left.desktops.allSatisfy { $0.apps.isEmpty } && left.everywhere.isEmpty)
        #expect(report.windows.isEmpty)
    }

    @Test("Экран окна — экран его стола (даже если рамка задела соседний); окна «на всех» и при общих столах — по центру рамки; вне экранов — не считаются")
    func windowSlot() {
        // Окно стола правой панели, чья рамка сползла на среднюю (центр на средней).
        let straddling = CGWindowEntry(
            number: 1, pid: 1, bounds: CGRect(x: 1600, y: -1200, width: 800, height: 600), bundleID: mail, isOnScreen: false)
        let outside = CGWindowEntry(number: 2, pid: 1, bounds: CGRect(x: 9000, y: 9000, width: 800, height: 600), bundleID: chat, isOnScreen: false)
        let report = compose([straddling, outside], [1: .on(D.right2), 2: .unknown])
        #expect(report.screens.first { $0.slot == Fixture.right }?.desktops[1].apps == [AppCount(bundleID: mail, windows: 1)])
        #expect(report.windows.map(\.slot) == [Fixture.right])
        #expect(report.screens.allSatisfy { $0.unknown.isEmpty }, "окно вне всех экранов набора не считается")
    }

    @Test("Окна для холста: номер, экран, рамка, стол, приложение; порядок наложения на экране — по описи спереди назад, у каждого экрана с нуля")
    func canvasWindows() {
        let windows = [
            D.entry(10, mail, on: Fixture.left), D.entry(11, chat, on: Fixture.middle), D.entry(12, notes, on: Fixture.left, onScreen: false),
            D.entry(13, chat, on: Fixture.left),
        ]
        let report = compose(windows, [10: .on(D.left1), 11: .on(D.middle1), 12: .on(D.left2), 13: .on(D.left1)])
        #expect(report.windows == [
            DeskWindowEntry(number: 10, slot: Fixture.left, frame: windows[0].bounds, desktopID: D.left1, bundleID: mail, order: 0),
            DeskWindowEntry(number: 11, slot: Fixture.middle, frame: windows[1].bounds, desktopID: D.middle1, bundleID: chat, order: 0),
            DeskWindowEntry(number: 12, slot: Fixture.left, frame: windows[2].bounds, desktopID: D.left2, bundleID: notes, order: 1),
            DeskWindowEntry(number: 13, slot: Fixture.left, frame: windows[3].bounds, desktopID: D.left1, bundleID: chat, order: 2),
        ])
    }

    @Test("Одни столы на все экраны: стол есть у каждого экрана, окно считается на экране, где стоит")
    func sharedDesktopsCountWhereTheWindowIs() {
        let shared = DesktopLayout.make(
            DesktopReading(source: .exact, monitors: [MonitorDesktops(display: DisplayRef(runtimeID: 1), spaces: [SpaceEntry(uuid: "d1"), SpaceEntry(uuid: "d2")], current: "d1")],
                           sharedAcrossScreens: true),
            slots: Fixture.epoch().slots)
        let report = compose([D.entry(1, mail, on: Fixture.left), D.entry(2, chat, on: Fixture.right, onScreen: false)], [1: .on("d1"), 2: .on("d2")], layout: shared)
        #expect(report.screens.first { $0.slot == Fixture.left }?.desktops[0].apps == [AppCount(bundleID: mail, windows: 1)])
        #expect(report.screens.first { $0.slot == Fixture.right }?.desktops[1].apps == [AppCount(bundleID: chat, windows: 1)])
        #expect(report.screens.allSatisfy { $0.sharedAcrossScreens })
    }

    @Test("Без источника: «то, что сейчас на экране» — видимые окна; невидимые — «где-то ещё», не на холсте")
    func noSourceKeepsTheOldTwoLists() {
        let layout = DesktopLayout.make(.none, slots: Fixture.epoch().slots)
        let windows = [D.entry(1, mail, on: Fixture.left), D.entry(2, chat, on: Fixture.left, onScreen: false)]
        let marked = DesktopAnnotator.annotate(windows, layout: layout, slotBounds: slotBounds, cache: [:], asked: [], answers: [:])
        let report = compose(windows, marked.desktops, layout: layout)
        let left = report.screens.first { $0.slot == Fixture.left }!
        #expect(report.source == .none)
        #expect(left.desktops == [DeskEntry(id: DesktopLayout.nowID(Fixture.left), number: nil, isCurrent: true, apps: [AppCount(bundleID: mail, windows: 1)])])
        #expect(left.unknown == [AppCount(bundleID: chat, windows: 1)])
        #expect(report.windows.map(\.number) == [1])
    }
}

@Suite("Рабочие столы: точный источник, а если он молчит — запасной")
struct FallbackDesktopsTests {
    @Test("Точный ответил — раскладка его, столы окон спрашиваются у него; замолчал — запасной и у запасного; оба молчат — столов нет")
    func fallsBackAndRoutesWindowQueries() async {
        let exact = FakeDesktops(DesksFixture.reading(source: .exact))
        let file = FakeDesktops(DesksFixture.reading(source: .file))
        exact.setAnswers([1: ["exact"]])
        file.setAnswers([1: ["file"]])
        let source = FallbackDesktops(primary: exact, fallback: file)

        #expect(await source.reading().source == .exact)
        #expect(await source.desktops(of: [1]) == [1: ["exact"]])
        #expect(file.readingCount == 0, "точный ответил — файл не читается")

        exact.set(.none)
        #expect(await source.reading().source == .file)
        #expect(await source.desktops(of: [1]) == [1: ["file"]], "ключи столов разных источников не смешиваются")

        file.set(.none)
        #expect(await source.reading() == .none)
        #expect(await source.desktops(of: [1]).isEmpty)

        exact.set(DesksFixture.reading(source: .exact))
        #expect(await source.reading().source == .exact, "точный снова отвечает — снова он")
        #expect(await source.desktops(of: [1]) == [1: ["exact"]])
    }
}
