import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Строка «Скорость курсора» в «Настройках» — в настоящем окне программы, поднятом в невидимом окне за экраном, как у остальных строк
// настроек (см. `MainWindowTests`): системные переключатель и ползунок — средствами самих элементов (`nativeControl`: нажатие мышью
// по ним вешает процесс тестов), обычные кнопки — настоящим нажатием. Слой скорости подставной: в системе ничего не меняется.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Скорость курсора в окне: строка в «Настройках»", .serialized, .timeLimit(.minutes(1)))
struct PointerSpeedWindowTests {
    private func openSettings(_ rig: ModelRig, size: NSSize = NSSize(width: 1320, height: 1300)) async -> HiddenWindow {
        let window = stage(rig, size: size)
        await window.settle()
        await window.click("toolbar.pane.settings")
        await window.settle(300)
        return window
    }

    @Test("Выключено: есть переключатель, ползунка и кнопки «Повторить» нет; переключатель достижим и включает — слой получает выбор")
    func toggleTurnsOn() async throws {
        let layer = FakePointerSpeed()
        let rig = ModelRig(pointerSpeed: layer)
        await rig.start()
        let window = await openSettings(rig)
        defer { window.close(); rig.model.stop() }

        #expect(window.frames.frame("settings.pointerSpeed.percent") == nil, "пока выключено — ползунка нет")
        #expect(window.frames.frame("settings.pointerSpeed.retry") == nil)
        let toggle = try #require(await window.nativeControl(NSControl.self, in: "settings.pointerSpeed.enabled"), "системный переключатель")
        #expect(window.isReachable(toggle), "нажатие владельца попадает в переключатель, а не в обводку поверх")
        toggle.performClick(nil)
        #expect(await eventually { rig.model.settings.pointerSpeed.enabled })
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(await layer.configurations.last == PointerSpeedSetting(enabled: true, percent: 45))
        #expect(rig.store.load().pointerSpeed.enabled, "и записан в файл настроек")
    }

    @Test("Включено: появляется системный ползунок, он достижим, меняет прибавку и слой получает новое значение")
    func sliderChangesPercent() async throws {
        let layer = FakePointerSpeed()
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 45)), pointerSpeed: layer)
        await rig.start()
        let window = await openSettings(rig)
        defer { window.close(); rig.model.stop() }

        let slider = try #require(await window.nativeControl(NSSlider.self, in: "settings.pointerSpeed.percent"), "системный ползунок")
        #expect(window.isReachable(slider))
        slider.doubleValue = slider.minValue + (slider.maxValue - slider.minValue) * 0.5
        slider.sendAction(slider.action, to: slider.target)
        // Середина 5…100 — 52,5: приводится к шагу 5.
        #expect(await eventually { rig.model.settings.pointerSpeed.percent == 50 || rig.model.settings.pointerSpeed.percent == 55 }, "\(rig.model.settings.pointerSpeed.percent)")
        let chosen = rig.model.settings.pointerSpeed.percent
        #expect(await eventuallyAsync { await layer.configurations.last?.percent == chosen }, "слой получил то же значение")
        #expect(await eventually { rig.store.load().pointerSpeed.percent == chosen }, "и оно записано, когда ползунок отпустили")
    }

    @Test("Отказ слоя: строка с причиной и кнопка «Повторить»; настоящее нажатие доходит до слоя один раз, отказ уходит вместе с кнопкой")
    func retryButton() async throws {
        let message = "Скоростью курсора уже управляет другая программа. Выключите в ней ускорение и повторите."
        let layer = FakePointerSpeed()
        await layer.script([.failed(message)])
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 45)), pointerSpeed: layer)
        await rig.start()
        let window = await openSettings(rig)
        defer { window.close(); rig.model.stop() }
        #expect(await eventually { rig.model.pointerSpeedState == .failed(message) })
        await window.settle(300)

        #expect(await window.click("settings.pointerSpeed.retry"), "кнопка «Повторить» на месте")
        #expect(await eventuallyAsync { await layer.configurations.count == 2 })
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        await window.settle(400)
        #expect(await layer.configurations.count == 2, "нажатие дошло до слоя ровно один раз")
        #expect(window.frames.frame("settings.pointerSpeed.retry") == nil, "отказа нет — кнопки больше нет")
    }

    @Test("Строка в узкой правой панели (430 pt): переключатель, ползунок, подпись и «Повторить» внутри панели, ничего не вылезает за край")
    func fitsNarrowInspector() async {
        let layer = FakePointerSpeed()
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 100)), pointerSpeed: layer)
        await rig.start()
        let width = InspectorPanel.minWidth
        rig.model.togglePane(.settings)
        let window = HiddenWindow(InspectorPanel(model: rig.model), size: NSSize(width: width, height: 1300))
        defer { window.close(); rig.model.stop() }
        // Самые длинные тексты строки: прибавка 100 %, ступень стоит, а запуск при входе выключен (подставной вход выключен); затем отказ с кнопкой.
        for state in [PointerSpeedState.active, .failed("Скоростью курсора уже управляет другая программа. Выключите в ней ускорение и повторите.")] {
            rig.model.pointerSpeedState = state
            await window.settle(500)
            for id in ["settings.pointerSpeed.enabled", "settings.pointerSpeed.percent"] {
                let frame = await window.frame(id)
                #expect(frame != nil, "\(id) на месте при \(state)")
                if let frame { #expect(frame.minX >= 0 && frame.maxX <= width, "\(id) внутри панели \(width) pt: \(frame)") }
            }
            if case .failed = state {
                let retry = await window.frame("settings.pointerSpeed.retry")
                #expect(retry != nil)
                if let retry { #expect(retry.minX >= 0 && retry.maxX <= width, "«Повторить» внутри панели: \(retry)") }
            }
        }
    }
}
