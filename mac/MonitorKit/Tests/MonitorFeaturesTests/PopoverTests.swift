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

    @Test("«Профили» в панели — капсулами с именами: другой выбирается и окна встают по нему, выбранный — «Вернуть»; «Нового профиля», меню «···» и числа окон здесь нет")
    func arrangementChips() async {
        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.frame("popover.arrangement.arr-work") != nil)
        #expect(window.frames.frame("popover.arrangement.arr-edit") != nil)
        for id in ["popover.arrangement.new", "popover.arrangement.more", "toolbar.arrangement.new", "toolbar.arrangement.more", "arrangement.summary"] {
            #expect(window.frames.frame(id) == nil, "«\(id)» в панели нет: запомнить новую и все расстановки — в окне")
        }
        #expect(await window.click("popover.arrangement.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
        #expect(rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count == 1, "включить — значит сразу поставить окна")
        #expect(rig.model.banner?.text == "Включила профиль «Монтаж»", "\(rig.model.banner as Any)")
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })

        await rig.time.advance(1)
        await window.settle(200)
        #expect(await window.click("popover.arrangement.arr-edit"), "выбранная капсула нажимается")
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count == 2, "нажатие на выбранную — «Вернуть»")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
        #expect(rig.model.banner?.text == "Вернула на места", "\(rig.model.banner as Any)")
    }

    @Test("Новые мониторы: в панели прежних профилей нет — ни капсулами, ни пунктиром; вместо них состояние «Новые мониторы» с «Взять» и «Не нужно»")
    func predecessorProfilesAreNotChips() async throws {
        let rig = ModelRig(display: MonitorFixtures.replacedSetDisplay, windows: MonitorFixtures.replacedSetWindowState)
        rig.displays.monitors = MonitorFixtures.replacedSet
        rig.displays.profileList = MonitorFixtures.replacedSetProfiles()
        rig.windows.infoList = MonitorFixtures.replacedSetWindowProfiles()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.arrangements.isEmpty, "своих профилей у новых мониторов нет — и капсул нет")
        for id in ["arr-first", "arr-second"] {
            #expect(window.frames.frame("popover.arrangement.\(id)") == nil, "капсулы прежнего «\(id)» нет")
        }
        let spec = rig.model.menuSpec
        #expect(spec.callToAction?.title == "Взять" && spec.callToAction?.command == .carryOverArrangements(from: MonitorFixtures.oldSetID))
        #expect(spec.secondaryAction?.title == "Не нужно" && spec.secondaryAction?.command == .declineCarryOver(MonitorFixtures.oldSetID))
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .adoptArrangements = $0 { true } else { false } })
    }

    @Test("Второй вход в панели: «Спрятать» — синей кнопкой, «Это другой монитор» — тихой ссылкой рядом; настоящее нажатие на ссылку доходит до службы один раз")
    func duplicateSecondaryAction() async throws {
        let rig = ModelRig()
        rig.displays.monitors = MonitorFixtures.duplicateSet
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == 5 && !rig.model.profiles.isEmpty }
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.menuSpec.callToAction?.command == .hideDuplicate(MonitorFixtures.middleDuplicate))
        #expect(rig.model.menuSpec.secondaryAction?.title == "Это другой монитор")
        let primary = try #require(await window.frame("status.callToAction"))
        let secondary = try #require(await window.frame("status.secondaryAction"))
        #expect(secondary.minX >= primary.maxX && abs(secondary.midY - primary.midY) < 2, "ссылка — рядом с кнопкой: \(primary) · \(secondary)")
        #expect(await window.click("status.secondaryAction"))
        #expect(await eventually { rig.displays.calls.contains(.notDuplicate(MonitorFixtures.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .notDuplicate(MonitorFixtures.middleDuplicate) }.count == 1)
        #expect(!rig.displays.calls.contains(.hideDuplicate(MonitorFixtures.middleDuplicate)), "«Спрятать» не нажимали")
        #expect(rig.model.banner?.text == "Запомнила: это другой монитор")
    }

    @Test("Яркость в панели — без второго входа монитора: это та же панель, что и оригинал")
    func brightnessSkipsDuplicate() async {
        let rig = ModelRig()
        rig.displays.monitors = MonitorFixtures.duplicateSet
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == 5 && !rig.model.profiles.isEmpty }
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("popover.brightness.средняя") != nil)
        #expect(window.frames.frame("popover.brightness.\(MonitorFixtures.middleDuplicate.rawValue)") == nil, "строки второго входа нет")
    }

    @Test("«Запомнить» и «Вернуть» в панели доходят до служб; «Отменить» — словом в строке «Вернула …», пока есть что отменять")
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
        #expect(window.frames.frame("popover.undo") == nil, "состояние не говорит о возврате — отменять в строке нечего")
        rig.windows.emit(WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: rig.time.now), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true))
        #expect(await eventually { rig.model.presentation.offersUndo })
        #expect(await window.click("popover.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1)
    }

    @Test("«Возвращать после сна»: системный переключатель достижим и включает автовосстановление")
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

    @Test("«Последнее действие» — до двух строк: короткое целиком, длинное обрезано по границе слова и умещается в две строки")
    func lastActionFitsTwoLines() async throws {
        let short = "Расстановка запомнена · 4 экрана · 9 окон"
        #expect(MenuPopover.lastActionText(short) == RussianText.keepingNumbersWithWords(short), "влезает — целиком")
        let long = "Имя одного из экранов ещё не пришло от системы — подождите несколько секунд и нажмите «Запомнить» ещё раз, когда появятся все мониторы"
        let source = RussianText.keepingNumbersWithWords(long)
        let fitted = MenuPopover.lastActionText(long)
        #expect(fitted.hasSuffix("…"), "не влезло — с многоточием: \(fitted)")
        let kept = String(fitted.dropLast())
        #expect(source.hasPrefix(kept), "начало текста без изменений")
        let next = source[source.index(source.startIndex, offsetBy: kept.count)]
        #expect(next == " " || ",;:—–-·(".contains(next), "обрезано по границе слова, а не на полуслове: «\(kept)» + «\(next)»")
        #expect(kept.count > 72, "две строки вмещают больше прежних 72 знаков: \(kept.count)")
        let font = NSFont.systemFont(ofSize: 11)
        #expect(LastActionFit.lineCount(fitted, width: MenuPopover.lastActionTextWidth - 4, font: font) <= 2)
        #expect(LastActionFit.lineCount(source, width: MenuPopover.lastActionTextWidth - 4, font: font) > 2, "исходный текст правда длиннее")

        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        rig.model.show((long, .attention))
        await window.settle(300)
        let line = try #require(await window.frame("popover.lastAction"))
        #expect(line.height > 20 && line.height < 34, "в две строки: \(line.height)")
    }

    @Test("Последнее действие — строкой в панели, только когда что-то не вышло: удача уже видна по состоянию (владелец 22.10.2026: текста многовато)")
    func lastActionLine() async {
        let rig = ModelRig()
        await rig.start()
        let window = popover(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(window.frames.frame("popover.lastAction") == nil)
        rig.model.show(("Запомнила", .good))
        await window.settle(300)
        #expect(window.frames.frame("popover.lastAction") == nil, "удача — без строки")
        rig.model.show(("Не вышло запомнить мониторы: диск полон", .bad))
        await window.settle(300)
        #expect(await window.frame("popover.lastAction") != nil, "неудача — строкой")
    }
}
