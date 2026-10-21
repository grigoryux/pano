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
