import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

@Suite("Рабочие столы: раскладка по местам экранов и номера столов")
struct DesktopLayoutTests {
    private let slots = Fixture.epoch().slots  // ноутбук 1, левая 2, средняя 3, правая 4

    private func reading(_ monitors: [MonitorDesktops], shared: Bool = false) -> DesktopReading {
        DesktopReading(source: .exact, monitors: monitors, sharedAcrossScreens: shared)
    }

    private func monitor(_ display: DisplayRef, _ ids: [String], current: String? = nil, fullScreen: Set<String> = []) -> MonitorDesktops {
        MonitorDesktops(display: display, spaces: ids.map { SpaceEntry(uuid: $0, isFullScreen: fullScreen.contains($0)) }, current: current ?? ids.first)
    }

    @Test("Экран ответа ложится на место по номеру CoreGraphics; все места набора перечислены по порядку, в том числе без столов")
    func slotByRuntimeID() {
        let layout = DesktopLayout.make(reading([
            monitor(DisplayRef(runtimeID: 3), ["m1", "m2"]),
            monitor(DisplayRef(runtimeID: 2), ["l1"]),
        ]), slots: slots)
        #expect(layout.screens.map(\.slot) == [Fixture.laptop, Fixture.left, Fixture.middle, Fixture.right].sorted())
        #expect(layout.screen(Fixture.middle)?.desktops.map(\.id) == ["m1", "m2"])
        #expect(layout.screen(Fixture.left)?.desktops.map(\.id) == ["l1"])
        #expect(layout.screen(Fixture.right)?.desktops.isEmpty == true, "столов правой источник не назвал — пусто, а не чужие")
    }

    @Test("Номер экрана не сошёлся (панель DisplayLink переподключилась с новым номером) — место по рамке")
    func slotByBoundsWhenTheNumberChanged() {
        let layout = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 22, bounds: Fixture.bounds[Fixture.right]), ["r1", "r2"])]), slots: slots)
        #expect(layout.screen(Fixture.right)?.desktops.map(\.id) == ["r1", "r2"])
    }

    @Test("Экран назван «Main», а номер не сошёлся или его нет — место с началом в (0, 0); не «Main» и не нашлось — столы не берутся")
    func mainWithoutNumberIsTheOriginSlot() {
        let unnumbered = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: nil, isMain: true), ["b1"])]), slots: slots)
        #expect(unnumbered.screen(Fixture.laptop)?.desktops.map(\.id) == ["b1"])
        let stale = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 77, isMain: true), ["b1"])]), slots: slots)
        #expect(stale.screen(Fixture.laptop)?.desktops.map(\.id) == ["b1"])
        let stranger = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 77), ["x1"])]), slots: slots)
        #expect(stranger.screens.allSatisfy { $0.desktops.isEmpty })
    }

    @Test("Номера обычных столов — по порядку на экране, стол во весь экран без номера; переставили столы — номера считаются заново")
    func numbersAreRecountedEveryTime() {
        let before = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 3), ["m1", "fs", "m2"], fullScreen: ["fs"])]), slots: slots)
        let middle = before.screen(Fixture.middle)!.desktops
        #expect(middle.map(\.number) == [1, nil, 2])
        #expect(middle.map(\.isFullScreen) == [false, true, false])
        // Владелец переставил столы в Mission Control: тот же стол m2 теперь первый.
        let after = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 3), ["m2", "m1", "fs"], current: "m1", fullScreen: ["fs"])]), slots: slots)
        #expect(after.screen(Fixture.middle)!.desktops.map(\.number) == [1, 2, nil])
        #expect(after.screen(Fixture.middle)!.desktops.first { $0.id == "m2" }?.number == 1, "номер нигде не хранится — он у стола по порядку")
    }

    @Test("Открытый стол — тот, что назвал источник; назван стол, которого нет в списке, — открытого нет")
    func currentDesktop() {
        let layout = DesktopLayout.make(reading([
            monitor(DisplayRef(runtimeID: 2), ["l1", "l2"], current: "l2"),
            monitor(DisplayRef(runtimeID: 3), ["m1"], current: "gone"),
        ]), slots: slots)
        #expect(layout.screen(Fixture.left)?.current?.id == "l2")
        #expect(layout.screen(Fixture.middle)?.current == nil)
        #expect(layout.isOpen("l2") && !layout.isOpen("l1"))
        #expect(layout.owner(of: "l1") == Fixture.left && layout.owner(of: "nope") == nil)
    }

    @Test("Одни столы на все экраны: у каждого места тот же набор столов, у стола нет «своего» экрана")
    func sharedDesktops() {
        let layout = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 1), ["d1", "d2"], current: "d2")], shared: true), slots: slots)
        #expect(layout.sharedAcrossScreens)
        #expect(layout.screens.allSatisfy { $0.desktops.map(\.id) == ["d1", "d2"] && $0.current?.id == "d2" })
        #expect(layout.owner(of: "d1") == nil)
    }

    @Test("Без источника столов у каждого места один стол без номера — «то, что сейчас на экране»")
    func noSourceGivesOneUnnumberedDesktopPerScreen() {
        let layout = DesktopLayout.make(.none, slots: slots)
        #expect(layout.source == .none)
        #expect(layout.screens.count == 4)
        for screen in layout.screens {
            #expect(screen.desktops == [DesktopLayout.Desktop(id: DesktopLayout.nowID(screen.slot), number: nil, isCurrent: true)])
        }
    }

    @Test("Пустой ключ стола — законный ключ: стол есть, у него номер, хозяин и он может быть открыт")
    func emptyKeyIsAKey() {
        let layout = DesktopLayout.make(reading([monitor(DisplayRef(runtimeID: 1), ["", "b2"], current: "")]), slots: slots)
        #expect(layout.screen(Fixture.laptop)?.desktops.map(\.number) == [1, 2])
        #expect(layout.owner(of: "") == Fixture.laptop && layout.isOpen(""))
    }

    @Test("Строение раскладки: смена открытого стола его не меняет; новый стол, перестановка, смена источника — меняют")
    func structureIgnoresTheCurrentDesktop() {
        func make(_ ids: [String], current: String, source: DesktopSourceKind = .exact) -> DesktopLayout.Structure {
            var value = reading([monitor(DisplayRef(runtimeID: 2), ids, current: current)])
            value.source = source
            return DesktopLayout.make(value, slots: slots).structure
        }
        #expect(make(["l1", "l2"], current: "l1") == make(["l1", "l2"], current: "l2"))
        #expect(make(["l1", "l2"], current: "l1") != make(["l1", "l2", "l3"], current: "l1"))
        #expect(make(["l1", "l2"], current: "l1") != make(["l2", "l1"], current: "l1"))
        #expect(make(["l1", "l2"], current: "l1") != make(["l1", "l2"], current: "l1", source: .file))
    }
}
