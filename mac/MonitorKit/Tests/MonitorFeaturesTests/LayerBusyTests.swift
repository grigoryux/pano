import Foundation
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Занятость слоёв по отдельности. Общее состояние ставит отказы выше работы (`RestoreStatus.derive`), поэтому отказ одного слоя
// прячет в нём работу другого. Кнопки экранов гасит занятость слоя экранов, кнопки окон — слоя окон; обе берутся из состояний
// самих слоёв (`ActionContext.displayBusy`, `windowsBusy`), а не из свёрнутого состояния.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Занятость слоёв по отдельности: отказ одного слоя не прячет работу другого")
struct LayerBusyTests {
    let now = MonitorFixtures.referenceNow

    /// Свёрнутое состояние, контекст и доступность для пары состояний слоёв (как их собирает модель).
    func combine(
        display: DisplayStatus, windows: WindowStatus, permission: PermissionState = .granted, setIsComplete: Bool = true
    ) -> (status: RestoreStatus, availability: ActionAvailability) {
        let status = RestoreStatus.derive(RestoreInputs(permission: permission, display: display, windows: windows, autoRestore: true))
        let context = ActionContext(
            permission: permission, autoRestore: true, canUndo: true, setIsComplete: setIsComplete,
            displayBusy: display.isBusy, windowsBusy: windows.isBusy
        )
        return (status, ActionAvailability.make(status: status, context: context))
    }

    @Test("Окна отказали, а экраны собирают набор: в общем состоянии отказ и «занято» не видно, но кнопки экранов выключены")
    func windowsRefusedWhileDisplaysAssemble() {
        let result = combine(display: .assembling(have: 3, want: 4, since: now), windows: .axUnresponsive, setIsComplete: false)
        #expect(result.status == .failed(.axUnresponsive), "отказы стоят выше работы")
        #expect(!result.status.isBusy, "поэтому «занято» из общего состояния не выведешь")
        let a = result.availability
        #expect(!a.saveLayout && !a.previewChanges && !a.applyLayout && !a.writeCheck && !a.deleteProfile, "слой экранов в движении")
        #expect(!a.saveWindows && !a.applyWindows && !a.undo, "окна привязаны к экранам, а слой окон молчит")
    }

    @Test("Слой окон не работает, экраны настраиваются: «Сохранить» и «Применить сейчас» гаснут — слой экранов собирает набор")
    func windowLayerDownWhileDisplaysSettle() {
        let result = combine(display: .settling(since: now), windows: .unavailable(reason: "файл окон записан более новой версией"))
        #expect(result.status == .failed(.windowLayer(reason: "файл окон записан более новой версией")))
        #expect(!result.availability.saveLayout && !result.availability.applyLayout)
    }

    @Test("Экраны отказали, а окна возвращаются: кнопки окон и «Отменить» выключены — слой окон занят")
    func displaysRefusedWhileWindowsRestore() {
        let result = combine(display: .degraded(reason: "macOS вернула своё положение мониторов"), windows: .restoring(done: 2, total: 9))
        #expect(result.status == .failed(.displayApplyFailed(reason: "macOS вернула своё положение мониторов")))
        #expect(!result.status.isBusy, "отказ экранов спрятал, что окна возвращаются")
        let a = result.availability
        #expect(!a.saveWindows && !a.applyWindows && !a.undo)
        #expect(a.saveLayout && a.previewChanges && a.applyLayout, "экраны не заняты: сохранить и применить снова можно (это и есть выход)")
    }

    @Test("Окна возвращаются, экраны спокойны: кнопки экранов работают, кнопки окон и «Отменить» выключены")
    func windowsBusyAloneKeepsDisplayButtons() {
        let result = combine(display: .idle, windows: .restoring(done: 2, total: 9))
        #expect(result.status == .restoring(done: 2, total: 9) && result.status.isBusy)
        let a = result.availability
        #expect(a.saveLayout && a.previewChanges && a.applyLayout && a.writeCheck && a.deleteProfile, "их гасит только занятость слоя экранов")
        #expect(!a.saveWindows && !a.applyWindows && !a.undo)
    }

    @Test("Экраны в движении: выключены кнопки экранов и окна (окна привязаны к экранам), переключатель автовосстановления работает")
    func displayBusyDisablesEverythingButTheSwitch() {
        for display in [DisplayStatus.settling(since: now), .assembling(have: 3, want: 4, since: now), .applying(done: 0, total: 2)] {
            let result = combine(display: display, windows: .idle, setIsComplete: false)
            let a = result.availability
            #expect(!a.saveLayout && !a.previewChanges && !a.applyLayout && !a.writeCheck && !a.deleteProfile, "\(display)")
            #expect(!a.saveWindows && !a.applyWindows && !a.undo, "\(display)")
            #expect(a.autoRestore, "\(display): переключать можно")
        }
    }

    // MARK: Модель берёт занятость у слоёв

    @Test("Для любой пары состояний слоёв модель берёт занятость у слоёв; свёрнутое «занято» от неё не расходится, пока его не прячет отказ")
    func modelTakesBusyFromLayers() {
        let displays: [DisplayStatus] = [
            .idle, .settling(since: now), .assembling(have: 3, want: 4, since: now), .applying(done: 0, total: 2), .applied(at: now),
            .differs(changes: 2), .incomplete(have: 3, want: 4), .noProfile, .degraded(reason: "x"), .storeCorrupt, .unavailable(reason: "x"),
        ]
        let windows: [WindowStatus] = [
            .idle, .restoring(done: 0, total: 9), .restored(placed: 9, total: 9, reasons: [], at: now),
            .restored(placed: 7, total: 9, reasons: [PartialReason(.otherSpace, 2)], at: now), .axUnresponsive, .unavailable(reason: "x"),
        ]
        for display in displays {
            for window in windows {
                let model = AppModel.showcase {
                    $0.display = DisplayLayerState(status: display, hasProfile: true, setIsComplete: !display.isBusy)
                    $0.windows = WindowLayerState(status: window, counts: WindowCounts(seen: 9, known: 9, saved: 9), hasProfile: true, canUndo: true)
                }
                let label = "\(display) · \(window)"
                let context = model.actionContext
                #expect(context.displayBusy == display.isBusy && context.windowsBusy == window.isBusy, "\(label): занятость — из слоёв")
                if case .failed = model.status {
                    // отказ выше работы: свёрнутое состояние занятости не показывает, а кнопки всё равно знают
                } else {
                    #expect(model.status.isBusy == (context.displayBusy || context.windowsBusy), "\(label)")
                }
                let a = model.availability
                if context.displayBusy {
                    #expect(!a.saveLayout && !a.previewChanges && !a.applyLayout && !a.writeCheck && !a.deleteProfile, "\(label): экраны заняты")
                    #expect(!a.saveWindows && !a.applyWindows && !a.undo, "\(label): окна ждут экраны")
                }
                if context.windowsBusy { #expect(!a.saveWindows && !a.applyWindows && !a.undo, "\(label): окна заняты") }
            }
        }
    }

    @Test("Модель с отказом окон и сбором набора: «Сохранить» гаснет, а подсказка группы «Мониторы» говорит почему")
    func modelWithWindowFailureAndAssemblingDisplays() {
        let model = AppModel.showcase {
            $0.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: now), hasProfile: true, setIsComplete: false)
            $0.windows = WindowLayerState(status: .axUnresponsive, counts: .zero, hasProfile: true, canUndo: false)
        }
        #expect(model.status == .failed(.axUnresponsive))
        #expect(!model.availability.saveLayout && !model.availability.applyLayout)
        #expect(model.layoutHint == "Подождите: мониторы ещё меняются", "кнопки выключены не молча, хотя общее состояние — отказ окон")
        #expect(model.windowsHint == "macOS не отвечает на запросы к окнам")
        #expect(model.menuSpec.command(.remember)?.enabled == false && model.menuSpec.command(.restore)?.enabled == false,
                "в панели из строки меню «Запомнить» и «Вернуть» погашены тем же правилом")
    }

    // MARK: Подсказки

    @Test("Подсказки берут занятость из слоёв: у группы «Мониторы» — почему ждать, у группы «Окна» — возврат окон")
    func hintsFollowLayerBusy() {
        let masked = RestoreStatus.failed(.axUnresponsive)
        let displayBusy = ActionContext(setIsComplete: false, displayBusy: true)
        #expect(ActionHints.displays(status: masked, context: displayBusy) == "Подождите: мониторы ещё меняются")
        #expect(ActionHints.displays(status: .assembling(have: 3, want: 4, since: now), context: displayBusy) == "Ждём остальные мониторы набора")
        let late = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        #expect(ActionHints.displays(status: .assembling(have: 3, want: 4, since: now), context: displayBusy, missing: late) == "Ждём TriFold-R",
                "кого ждём, известно — по имени, а не «остальные мониторы»")
        #expect(ActionHints.displays(status: .restoring(done: 0, total: 2), context: displayBusy) == "Идёт возврат — подождите")

        let windowsBusy = ActionContext(windowsBusy: true)
        #expect(ActionHints.displays(status: .restoring(done: 1, total: 9), context: windowsBusy) == nil, "мониторы не заняты — подсказки нет")
        #expect(ActionHints.windows(status: .restoring(done: 1, total: 9), context: windowsBusy) == "Идёт возврат окон — подождите")
        #expect(ActionHints.windows(status: .settling, context: ActionContext(displayBusy: true)) == "Подождите: мониторы ещё меняются")
    }

    @Test("Неполный набор, запомненный целиком: «„Вернуть“ заработает, когда подключится TriFold-R», а не «ничего не запомнено»")
    func incompleteSetHintKnowsAboutWaitingProfile() {
        let status = RestoreStatus.incompleteSet(have: 3, want: 4)
        let waiting = ActionContext(hasLayoutProfile: false, setIsComplete: false, savedLayoutWaitsForScreens: true)
        let right = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        #expect(ActionHints.displays(status: status, context: waiting, missing: right) == "«Вернуть» заработает, когда подключится TriFold-R")
        #expect(ActionHints.displays(status: status, context: waiting) == "«Вернуть» заработает, когда подключатся все мониторы",
                "кого не хватает, не понять — без имени")
        let nothing = ActionContext(hasLayoutProfile: false, setIsComplete: false)
        #expect(ActionHints.displays(status: status, context: nothing) == "Этот набор мониторов ещё не запомнен", "и правда ничего нет")
        let complete = ActionContext(hasLayoutProfile: false, setIsComplete: true, savedLayoutWaitsForScreens: true)
        #expect(ActionHints.displays(status: .noProfile, context: complete) == "Этот набор мониторов ещё не запомнен", "набор полный: ждать нечего")
        let have = ActionContext(hasLayoutProfile: true, setIsComplete: false)
        #expect(ActionHints.displays(status: status, context: have, missing: right) == "«Вернуть» заработает, когда подключится TriFold-R")
    }

    @Test("Модель знает, что запомненное положение ждёт мониторы, по призракам на холсте, и называет недостающий так же, как состояние")
    func modelDetectsWaitingProfileFromCanvas() {
        let waiting = AppModel.showcase {
            $0.display = DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: false, setIsComplete: false)
            $0.canvas = MonitorFixtures.missingRight
        }
        #expect(waiting.actionContext.savedLayoutWaitsForScreens)
        #expect(waiting.layoutHint == "«Вернуть» заработает, когда подключится TriFold-R")
        #expect(waiting.presentation.subtitle?.contains("TriFold-R") == true, "состояние и подсказка называют один и тот же монитор")
        let nothing = AppModel.showcase {
            $0.display = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)
            $0.canvas = MonitorFixtures.completeSet
        }
        #expect(!nothing.actionContext.savedLayoutWaitsForScreens)
        #expect(nothing.layoutHint == "Этот набор мониторов ещё не запомнен")
    }
}
