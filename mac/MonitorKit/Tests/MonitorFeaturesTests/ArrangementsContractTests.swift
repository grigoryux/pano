import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Договор окна со слоями о расстановках и разрешении экрана: что обещают подставные службы (так же обязаны вести себя
// настоящие слои — их тесты проверяют то же самое на своём уровне).
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Договор: несколько расстановок на набор экранов")
struct ArrangementsContractTests {
    @Test("Заготовка: у полного набора две расстановки, выбрана «Работа»")
    func fixture() {
        let info = MonitorFixtures.windowProfiles()[0]
        #expect(info.arrangements.map(\.name) == ["Работа", "Монтаж"])
        #expect(info.activeArrangement?.name == "Работа")
        #expect(info.arrangements.filter(\.isActive).count == 1, "выбрана ровно одна")
    }

    @Test("«Запомнить как новую» добавляет расстановку и делает её выбранной; выбор, переименование, удаление — как обещано")
    func fakeFollowsContract() async {
        let windows = FakeWindowControl()
        #expect(await windows.saveNewArrangement(named: String(repeating: "а", count: 41)) == .refused("имя длиннее 40 знаков"))
        #expect(await windows.saveNewArrangement(named: "Вечер").isSuccess)
        var info = await windows.profileInfo()[0]
        #expect(info.arrangements.map(\.name) == ["Работа", "Монтаж", "Вечер"])
        #expect(info.activeArrangement?.name == "Вечер")

        #expect(await windows.selectArrangement("arr-edit").isSuccess)
        info = await windows.profileInfo()[0]
        #expect(info.activeArrangement?.id == "arr-edit" && info.arrangements.filter(\.isActive).count == 1)

        #expect(await windows.renameArrangement("arr-edit", to: "Видео").isSuccess)
        #expect(await windows.profileInfo()[0].activeArrangement?.name == "Видео")

        #expect(await windows.selectArrangement("arr-edit") == .nothingToDo, "уже выбрана — менять нечего")
        #expect(await windows.renameArrangement("arr-edit", to: "   ") == .refused("имя пустое"))

        #expect(await windows.deleteArrangement("arr-edit").isSuccess)
        info = await windows.profileInfo()[0]
        #expect(!info.arrangements.contains { $0.id == "arr-edit" })
        #expect(info.activeArrangement?.name == "Работа", "удалили выбранную — выбрана предыдущая")
        #expect(await windows.deleteArrangement("arr-work").isSuccess)
        #expect(await windows.profileInfo()[0].activeArrangement?.name == "Вечер", "у первой предыдущей нет — выбрана следующая")
        #expect(windows.calls.contains(.saveNewArrangement("Вечер")) && windows.calls.contains(.renameArrangement("arr-edit", "Видео")))
    }
}

@Suite("Договор: перенос расстановок с прежних мониторов")
struct AdoptionContractTests {
    private typealias F = MonitorFixtures

    @Test("Подделка переносит как слой окон: в подтверждённый набор без своих, копии под новыми номерами, выбрана просимая (без неё — выбранная у прежних), места те же; текущим становится новый; повтор и чужие — отказ теми же словами")
    func fakeAdoptsLikeTheLayer() async throws {
        let unconfirmed = FakeWindowControl(state: F.replacedSetWindowState, info: F.replacedSetWindowProfiles())
        #expect(await unconfirmed.adoptArrangements(from: F.oldSetID, selecting: nil) == .refused("мониторы ещё меняются — повторите через несколько секунд"))

        var state = F.replacedSetWindowState
        state.confirmedSetID = F.newSetID
        let windows = FakeWindowControl(state: state, info: F.replacedSetWindowProfiles())
        #expect(await windows.adoptArrangements(from: F.newSetID, selecting: nil) == .nothingToDo, "тот же набор — переносить нечего")
        #expect(await windows.adoptArrangements(from: "нет-такого", selecting: nil) == .failed("расстановки прежних мониторов не найдены"))
        #expect(await windows.adoptArrangements(from: F.oldSetID, selecting: "нет-такой") == .failed("расстановки прежних мониторов не найдены"))
        #expect(await windows.adoptArrangements(from: F.oldSetID, selecting: "arr-second") == .done(count: 2))
        let infos = await windows.profileInfo()
        let adopted = try #require(infos.first { $0.setID == F.newSetID })
        #expect(adopted.isCurrent && infos.filter(\.isCurrent).count == 1, "текущим стал новый набор")
        #expect(adopted.arrangements.map(\.name) == ["Первая", "Вторая"] && adopted.arrangements.map(\.id) == ["adopted-1", "adopted-2"])
        #expect(adopted.activeArrangement?.name == "Вторая" && adopted.slots == F.replacedSetWindowProfiles()[0].slots)
        #expect(infos.first { $0.setID == F.oldSetID }?.activeArrangement?.name == "Первая", "у прежнего ничего не меняется")
        #expect(windows.state.hasProfile, "у слоя окон появились окна набора")
        #expect(await windows.adoptArrangements(from: F.oldSetID, selecting: nil) == .refused("у этих мониторов уже есть свои расстановки"))
        #expect(windows.calls.last == .adoptArrangements(F.oldSetID, nil))

        let plain = FakeWindowControl(state: state, info: F.replacedSetWindowProfiles())
        #expect(await plain.adoptArrangements(from: F.oldSetID, selecting: nil) == .done(count: 2))
        #expect(await plain.profileInfo().first { $0.setID == F.newSetID }?.activeArrangement?.name == "Первая", "без просьбы — как у прежних")

        #expect(await NotConnectedWindows().adoptArrangements(from: F.oldSetID, selecting: nil) == .failed(NotConnected.windowsReason))
    }
}

@Suite("Договор: разрешение экрана")
struct DisplayModeContractTests {
    @Test("Варианты без повторов, у каждого экрана ровно одно «сейчас» и одно родное; встроенный — чёткий")
    func fixture() {
        for (slot, options) in MonitorFixtures.modeOptions() {
            #expect(options.filter(\.isCurrent).count == 1, "\(slot)")
            #expect(options.filter(\.isDefault).count == 1, "\(slot)")
            #expect(Set(options.map { "\($0.width)x\($0.height)" }).count == options.count, "\(slot): один размер — один вариант")
            #expect(options.map(\.width) == options.map(\.width).sorted(by: >), "\(slot): от большего к меньшему")
        }
        #expect(MonitorFixtures.modeOptions()[MonitorFixtures.laptop]?.first(where: \.isCurrent)?.isHiDPI == true)
    }

    @Test("«Поставить разрешение»: выбранное становится нынешним, размер экрана на холсте — его размером")
    func fakeFollowsContract() async {
        let displays = FakeDisplayControl()
        #expect(await displays.setMode("L-2560", for: MonitorFixtures.left).isSuccess)
        let options = await displays.modeOptions(for: MonitorFixtures.left)
        #expect(options.first(where: \.isCurrent)?.id == "L-2560")
        let left = await displays.currentMonitors().monitors.first { $0.slot == MonitorFixtures.left }
        #expect(left?.bounds.size == CGSize(width: 2560, height: 1600))
        #expect(displays.calls.last == .setMode("L-2560", MonitorFixtures.left))
    }
}

@Suite("Договор: второй вход монитора")
struct DuplicateContractTests {
    @Test("Заготовка владельца: второй вход средней помечен местом средней, решения нет; не второй вход — отказ, «Спрятать» убирает его с холста, «Показать» возвращает")
    func fakeHidesLikeTheLayer() async {
        let displays = FakeDisplayControl(monitors: MonitorFixtures.duplicateSet)
        let duplicate = await displays.currentMonitors().monitors.first { $0.duplicateOf != nil }
        #expect(duplicate?.slot == MonitorFixtures.middleDuplicate && duplicate?.duplicateOf == MonitorFixtures.middle)
        #expect(duplicate?.isUndecidedDuplicate == true && duplicate?.link == .displayLink)
        #expect(await displays.hideDuplicate(MonitorFixtures.left).kind == .refused, "левая — не второй вход")
        #expect(await displays.hideDuplicate(MonitorFixtures.middleDuplicate) == .done(count: 1))
        let hidden = await displays.currentMonitors().monitors
        #expect(!hidden.contains { $0.slot == MonitorFixtures.middleDuplicate }, "спрятанный на холсте не рисуется")
        #expect(hidden.first { $0.slot == MonitorFixtures.middle }?.hiddenDuplicate == true)
        #expect(await displays.showDuplicate(MonitorFixtures.middle) == .done(count: 1))
        let shown = await displays.currentMonitors().monitors
        #expect(shown.contains { $0.slot == MonitorFixtures.middleDuplicate && $0.duplicateOf == nil }, "показан — обычный монитор")
        #expect(!shown.contains { $0.hiddenDuplicate })
        #expect(displays.calls == [.hideDuplicate(MonitorFixtures.left), .hideDuplicate(MonitorFixtures.middleDuplicate), .showDuplicate(MonitorFixtures.middle)])
    }

    @Test("«Это другой монитор» снимает пометку и ничего не прячет; ворота держат «Спрятать», пока их не откроют; без слоя — честный отказ")
    func fakeNotDuplicateAndGate() async {
        let displays = FakeDisplayControl(monitors: MonitorFixtures.duplicateSet)
        #expect(await displays.notDuplicate(MonitorFixtures.middleDuplicate) == .done())
        let monitors = await displays.currentMonitors().monitors
        #expect(monitors.contains { $0.slot == MonitorFixtures.middleDuplicate && $0.duplicateOf == nil } && monitors.count == 5)

        let gated = FakeDisplayControl(monitors: MonitorFixtures.duplicateSet)
        let gate = Gate()
        gated.duplicateGate = gate
        let task = Task { await gated.hideDuplicate(MonitorFixtures.middleDuplicate) }
        for _ in 0..<50 where !gated.calls.contains(.hideDuplicate(MonitorFixtures.middleDuplicate)) { await Task.yield() }
        #expect(await gated.currentMonitors().monitors.contains { $0.slot == MonitorFixtures.middleDuplicate }, "пока ворота закрыты — ещё не спрятан")
        await gate.open()
        #expect(await task.value == .done(count: 1))

        let none = NotConnectedDisplays()
        #expect(await none.hideDuplicate(MonitorFixtures.middleDuplicate) == .failed(NotConnected.displaysReason))
        #expect(await none.notDuplicate(MonitorFixtures.middleDuplicate) == .failed(NotConnected.displaysReason))
        #expect(await none.showDuplicate(MonitorFixtures.middle) == .failed(NotConnected.displaysReason))
    }
}
