import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню «как человек»: настоящая `MenuPopover` в невидимом окне, нажатия настоящими событиями мыши (системные
// переключатель и ползунок — средствами самих элементов, см. `HiddenWindow.nativeControl`). Нажатие доходит до службы — один раз.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Панель из строки меню: нажатия доходят до служб", .serialized, .timeLimit(.minutes(1)))
struct PopoverTests {
    func popover(_ rig: ModelRig) -> HiddenWindow {
        HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 760)
        )
    }

    @Test("Значки в углу: «Открыть окно» открывает окно, «Настройки» — окно с настройками справа, «Выйти» выходит")
    func cornerIcons() async {
        final class Counter: @unchecked Sendable { var value = 0 }
        let rig = ModelRig()
        let opened = Counter()
        let quits = Counter()
        rig.model.windowOpenerOverride = { opened.value += 1 }
        rig.model.quitHandler = { quits.value += 1 }
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()

        #expect(await window.click("popover.open"))
        #expect(await eventually { opened.value == 1 })
        #expect(rig.model.selectedPane == .now, "окно открылось на той же странице")

        #expect(await window.click("popover.settings"))
        #expect(await eventually { opened.value == 2 })
        #expect(rig.model.selectedPane == .settings, "окно с настройками справа")

        #expect(await window.click("popover.quit"))
        #expect(await eventually { quits.value == 1 })
    }

    @Test("Капсулы расстановок в панели: другая включается одним нажатием, «Новая» запоминает новую расстановку")
    func arrangementChips() async {
        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("arrangement.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(await window.click("arrangement.new"))
        #expect(await eventually { rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } } })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
    }

    @Test("«Запомнить» и «Вернуть» в панели доходят до служб; «Отменить последний возврат» — тихой строкой, пока есть что отменять")
    func mainButtons() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()

        #expect(await window.click("action.remember"))
        #expect(await eventually { rig.windows.calls.contains(.saveWindows(pinned: true)) })
        await rig.model.waitForActions()
        #expect(await window.click("action.restore"))
        #expect(await eventually { rig.windows.calls.contains(.restoreNow(dryRun: false)) })
        await rig.model.waitForActions()
        #expect(await window.click("popover.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1)
    }

    @Test("«Возвращать само»: системный переключатель достижим и включает автовосстановление")
    func autoRestoreSwitch() async throws {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false))
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        let toggle = try #require(await window.nativeControl(NSControl.self, in: "action.autoRestore.switch"))
        #expect(window.isReachable(toggle))
        toggle.performClick(nil)
        #expect(await eventually { rig.model.settings.autoRestore })
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) })
    }

    @Test("Яркость прямо в панели: строка на каждый подключённый экран, ползунок затемняет именно его")
    func brightnessRows() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        for slot in [MonitorFixtures.left, .init("средняя"), MonitorFixtures.right, MonitorFixtures.laptop] {
            #expect(await window.frame("popover.brightness.\(slot.rawValue)") != nil, "строка яркости экрана «\(slot.rawValue)»")
        }
        let slider = try #require(await window.nativeControl(NSSlider.self, in: "popover.brightness.правая"))
        #expect(window.isReachable(slider))
        slider.doubleValue = slider.minValue + (slider.maxValue - slider.minValue) * 0.5
        slider.sendAction(slider.action, to: slider.target)
        #expect(await eventually { rig.model.brightness(for: MonitorFixtures.right) == 65 }, "середина 30…100 % — 65 %")
        #expect(rig.model.brightness(for: MonitorFixtures.left) == 100, "соседний экран не тронут")
    }

    @Test("Последнее действие видно в панели строкой, даже когда окна нет")
    func lastActionLine() async {
        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(window.frames.frame("popover.lastAction") == nil)
        rig.model.show(("Мониторы запомнены · 4 монитора", .good))
        await window.settle(300)
        #expect(await window.frame("popover.lastAction") != nil)
    }
}
