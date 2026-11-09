import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Профили прежних мониторов: чьи предложить новым мониторам")
struct CarryOverTests {
    private typealias F = MonitorFixtures

    private func info(_ setID: String, slots: [SlotID], names: [String] = ["Первая"], savedAt: Date? = F.ago(60)) -> WindowProfileInfo {
        WindowProfileInfo(
            setID: setID,
            arrangements: names.enumerated().map { index, name in
                ArrangementInfo(
                    id: "\(setID)-\(index)", name: name, windows: F.sampleWindows(3, prefix: "\(setID)-\(index)"), savedAt: savedAt,
                    isActive: index == 0)
            },
            slots: slots)
    }

    @Test("Новый тройной вместо прежнего: предложены «Первая» и «Вторая» прежнего набора, общих мест — три панели (ноутбук не считается)")
    func offersTheOldTriple() throws {
        let source = try #require(CarryOver.source(
            connected: F.replacedSet.monitors, candidates: F.replacedSetWindowProfiles(), excluding: nil))
        #expect(source.setID == F.oldSetID)
        #expect(source.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(source.sharedScreens == 3)
    }

    @Test("Меньше двух общих внешних мест — не предлагаем: общий ноутбук и одна панель — ещё не «те же мониторы»")
    func needsTwoSharedExternalPlaces() {
        let monitors = F.replacedSet.monitors
        #expect(CarryOver.source(connected: monitors, candidates: [info("a", slots: [F.laptop, F.left])], excluding: nil) == nil)
        #expect(CarryOver.source(connected: monitors, candidates: [info("a", slots: [F.laptop])], excluding: nil) == nil)
        #expect(CarryOver.source(connected: monitors, candidates: [info("a", slots: [F.left, F.right])], excluding: nil)?.setID == "a")
    }

    @Test("Текущий набор и набор без расстановок не предлагаются")
    func ignoresTheCurrentSetAndEmptySets() {
        let monitors = F.replacedSet.monitors
        let full = info("cur", slots: [F.left, F.middle, F.right])
        #expect(CarryOver.source(connected: monitors, candidates: [full], excluding: "cur") == nil)
        let empty = WindowProfileInfo(setID: "lg", lastGoodCount: 4, lastGoodAt: F.ago(60), slots: [F.left, F.middle])
        #expect(CarryOver.source(connected: monitors, candidates: [empty], excluding: nil) == nil)
    }

    @Test("Второй вход, безымянный монитор, отсутствующие и выключенные места не дают: считаются только подключённые узнанные внешние")
    func onlyRecognizedConnectedExternalsCount() {
        let candidate = info("a", slots: [F.middleDuplicate, F.left, SlotID("монитор"), F.right])
        // Второй вход средней (ещё не решено) — та же панель.
        let duplicate = F.duplicateSet.monitors.filter { $0.slot != F.right }
        #expect(CarryOver.source(connected: duplicate, candidates: [candidate], excluding: nil) == nil, "общее — только левая")
        // Безымянный «Монитор» — место не настоящее.
        let nameless = F.middleNotRecognized().monitors.filter { $0.slot != F.right }
        #expect(CarryOver.source(connected: nameless, candidates: [candidate], excluding: nil) == nil)
        // Отсутствующие (пунктиром) и выключенные не подключены.
        var away = F.replacedSet.monitors
        away[0].presence = .ghost(waitingSince: nil)
        away[3].presence = .inactive
        #expect(CarryOver.source(connected: away, candidates: [info("b", slots: [F.left, F.right])], excluding: nil) == nil)
    }

    @Test("Решённое не предлагается: взяли, отказались или завели свой профиль — набор-источник пропускается, следующий по рангу — можно")
    func skipsHandledSources() {
        let monitors = F.replacedSet.monitors
        let candidates = [info("three", slots: [F.left, F.middle, F.right]), info("two", slots: [F.left, F.middle])]
        #expect(CarryOver.source(connected: monitors, candidates: candidates, excluding: nil)?.setID == "three")
        #expect(CarryOver.source(connected: monitors, candidates: candidates, excluding: nil, handled: ["three"])?.setID == "two",
                "решено про «three» — не про «two»")
        #expect(CarryOver.source(connected: monitors, candidates: candidates, excluding: nil, handled: ["three", "two"]) == nil)
        #expect(CarryOver.source(connected: F.replacedSet.monitors, candidates: F.replacedSetWindowProfiles(), excluding: nil, handled: [F.oldSetID]) == nil,
                "новый тройной: прежний решён — предлагать нечего")
    }

    @Test("Выбор лучшего: больше общих мест → меньше мест, которых сейчас нет → свежее → по номеру набора")
    func ranking() {
        let monitors = F.replacedSet.monitors
        func best(_ candidates: [WindowProfileInfo]) -> String? {
            CarryOver.source(connected: monitors, candidates: candidates, excluding: nil)?.setID
        }
        #expect(best([info("two", slots: [F.left, F.middle]), info("three", slots: [F.left, F.middle, F.right])]) == "three")
        #expect(best([info("extra", slots: [F.left, F.middle, SlotID("левая 2")]), info("exact", slots: [F.left, F.middle])]) == "exact")
        #expect(best([info("old", slots: [F.left, F.middle], savedAt: F.ago(90_000)), info("new", slots: [F.left, F.middle], savedAt: F.ago(60))]) == "new")
        #expect(best([info("b", slots: [F.left, F.middle]), info("a", slots: [F.left, F.middle])]) == "a")
    }
}
