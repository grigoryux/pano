import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Окно целиком — одна страница: состояние с «Запомнить» и «Вернуть», стол с окнами открытого стола, карточки экранов с рабочими
// столами, справа — системная боковая панель (профили, журнал, настройки, права). Всё, что проверено по отдельности (модель,
// панель из строки меню, подписи), здесь проверяется ещё раз «как человек»: настоящее окно программы поднимается в невидимом окне
// за экраном, и в него нажимают настоящими событиями мыши. Нажатие должно дойти до нужной службы — и ровно один раз.
//
// Шапка окна — системная полоса инструментов; у невидимого окна тестов (без рамки) её нет, поэтому над окном стоит её рисованная
// копия `WindowHeaderRow` с теми же кнопками и тем же действием (`stage(_:)`). Системные переключатель и ползунок синтетическим
// нажатием не трогаем (вешают процесс тестов): `nativeControl` находит сам элемент, проверяет, что нажатие владельца в него попало
// бы, и действует его средствами.
// ═══════════════════════════════════════════════════════════════════════════════

/// Окно для теста: рисованная шапка над окном программы — как в живом окне, где шапка над страницей.
@MainActor
func stage(_ rig: ModelRig, size: NSSize = NSSize(width: 1320, height: 1300)) -> HiddenWindow {
    HiddenWindow(
        VStack(spacing: 0) {
            WindowHeaderRow(model: rig.model)
            MainWindow(model: rig.model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top),
        size: size
    )
}

@MainActor
@Suite("Окно целиком: невидимое окно тестов не попадает на экран владельца", .serialized, .timeLimit(.minutes(1)))
struct HiddenWindowTests {
    func onScreen(_ rect: NSRect) -> Bool { NSScreen.screens.contains { $0.frame.intersects(rect) } }

    @Test("Окно стоит за всеми экранами, прозрачно, не ловит мышь и остаётся там, пока в нём что-то происходит")
    func stageStaysOffscreen() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(!onScreen(window.window.frame), "окно за экраном: \(window.window.frame)")
        #expect(window.window.alphaValue == 0 && window.window.ignoresMouseEvents)
        #expect(window.window.styleMask == [.borderless], "стиль окна тестов не меняют: с заголовком система тянет окно на экран")
        // Нажатия (значки шапки, капсула расстановки) и открытие правой панели окно с места не двигают.
        await window.click("toolbar.pane.profiles")
        await window.click("toolbar.pane.settings")
        #expect(await window.click("toolbar.arrangement.arr-edit"), "капсула расстановки в шапке нажимается")
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        await window.settle(200)
        #expect(!onScreen(window.window.frame), "после нажатий окно всё ещё за экраном: \(window.window.frame)")
        window.window.setFrameOrigin(NSPoint(x: 100, y: 100))
        #expect(!onScreen(window.window.frame), "перемещение окна на экран отклоняется («прибитое» окно)")
    }

    @Test("Окно тестов не выхватывает фокус: программа тестов не активна, окно не главное и не ключевое")
    func stageTakesNoFocus() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(!NSApp.isActive, "программа тестов не активна")
        #expect(!window.window.isKeyWindow && !window.window.isMainWindow)
    }
}

@MainActor
@Suite("Окно целиком: нажатия доходят до служб", .serialized, .timeLimit(.minutes(1)))
struct MainWindowTests {
    // MARK: Шапка и правая панель

    @Test("Значок шапки открывает правую панель с нужным разделом, повторное нажатие закрывает; «Права» — своя кнопка; крестик и Esc закрывают")
    func headerOpensInspector() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.selectedPane == .now)
        for pane in WindowToolbarSpec.paneOrder {
            #expect(await window.click("toolbar.pane.\(pane.rawValue)"), "значок «\(pane.title)» есть в шапке")
            await window.settle(150)
            #expect(rig.model.selectedPane == pane)
            #expect(await window.frame("inspector.close") != nil, "правая панель открыта")
            #expect(await window.click("toolbar.pane.\(pane.rawValue)"))
            await window.settle(150)
            #expect(rig.model.selectedPane == .now, "второе нажатие на тот же значок закрывает панель")
        }
        #expect(await window.click("toolbar.access"))
        await window.settle(150)
        #expect(rig.model.selectedPane == .permissions)
        #expect(rig.model.permissionNeedsAttention)
        #expect(await window.click("inspector.close"))
        await window.settle(150)
        #expect(rig.model.selectedPane == .now, "крестик правой панели закрывает её")

        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(150)
        #expect(rig.model.selectedPane == .settings)
        #expect(window.pressEscape(), "Esc нашёл кнопку «Закрыть» правой панели")
        await window.settle(150)
        #expect(rig.model.selectedPane == .now, "Esc закрывает правую панель")
    }

    @Test("Правая панель лежит справа от страницы и не закрывает её: её кнопки нажимаются, а стол остаётся на месте")
    func inspectorSitsBesidePage() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(400)
        let root = try #require(await window.frame("inspector.root"), "правая панель нарисовалась")
        let remember = try #require(await window.frame("action.remember"))
        #expect(root.minX >= remember.maxX - 1, "панель правее главных кнопок страницы: \(root) против \(remember)")
        #expect(abs(root.maxX - window.host.bounds.width) < 2, "панель у правого края окна: \(root)")
        #expect(root.width >= 399 && root.width <= 521, "ширина панели в пределах: \(root.width)")
        #expect(await window.click("action.remember"), "страница рядом с панелью нажимается")
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        await rig.model.waitForActions()
    }

    @Test("Пока правая панель закрывается, она показывает последний раздел, а не главную страницу")
    func inspectorKeepsLastPane() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .settings
        rig.model.closeInspector()
        #expect(rig.model.selectedPane == .now)
        #expect(rig.model.inspectorPane == .settings, "закрытие доигрывает настройки")
        rig.model.togglePane(.profiles)
        #expect(rig.model.selectedPane == .profiles && rig.model.inspectorPane == .profiles)
        rig.model.stop()
    }

    @Test("«Перезапустить» появляется в шапке, только когда поверх открытой программы поставили новую сборку, и запускает перезапуск")
    func relaunchButton() async {
        final class Counter: @unchecked Sendable { var value = 0 }
        let plain = ModelRig()
        await plain.start()
        let plainWindow = stage(plain)
        defer { plainWindow.close(); plain.model.stop() }
        await plainWindow.settle()
        #expect(plainWindow.frames.frame("toolbar.relaunch") == nil, "новой сборки нет — кнопки нет")

        let rig = ModelRig(installedCheck: { InstalledUpdate(version: "0.1.0 (75)") })
        let relaunches = Counter()
        rig.model.relauncher = {
            relaunches.value += 1
            return false
        }
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.relaunch"))
        #expect(await eventually { relaunches.value == 1 })
    }

    // MARK: Права

    @Test("Права: «Выдать доступ…» — единственная кнопка, что показывает системный запрос; «Открыть настройки» открывает панель; «Проверить» только проверяет")
    func permissionButtonsRoute() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.access"))
        await window.settle(300)
        #expect(rig.permissions.requestCount == 0, "панель «Права» открылась — запроса нет")

        #expect(await window.click("permission.openAccessibilitySettings"))
        #expect(rig.permissions.settingsOpenCount == 1)
        #expect(rig.permissions.requestCount == 0, "открытие настроек запроса не показывает")

        #expect(await window.click("permission.requestPermission"))
        #expect(rig.permissions.requestCount == 1, "нажатие «Выдать доступ…» показало запрос ровно один раз")
        #expect(rig.permissions.settingsOpenCount == 1)
    }

    @Test("Выдано прежней сборке: запроса нет вовсе, есть «Открыть настройки» и «Проверить»; «Проверить» перепроверяет право тихо")
    func earlierBuildButtons() async {
        let rig = ModelRig(permission: .grantedToEarlierBuild)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        rig.model.selectedPane = .permissions
        await window.settle(300)
        #expect(window.frames.frame("permission.requestPermission") == nil, "кнопки запроса у залипшего права нет")
        let before = rig.permissions.probeCount
        rig.permissions.state = .granted
        #expect(await window.click("permission.recheckPermission"))
        #expect(await eventually { rig.model.permission == .granted })
        #expect(rig.permissions.probeCount > before)
        #expect(rig.permissions.requestCount == 0)
    }

    @Test("Выдали право в настройках — чек-лист сам переходит в «Выдано», нажимать ничего не нужно")
    func checklistFollowsGrant() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        rig.model.selectedPane = .permissions
        await window.settle(300)
        #expect(window.frames.frame("permission.requestPermission") != nil)
        rig.permissions.state = .granted
        await rig.waitForSleepers(2)  // опрос права и опрос журнала (окно открыто)
        await rig.time.advance(2)
        #expect(await eventually { rig.model.permission == .granted })
        await window.settle(300)
        #expect(rig.model.checklist.first?.mark == .granted)
        #expect(rig.permissions.requestCount == 0)
    }

    @Test("«Нужен доступ к окнам»: призыв под состоянием «Выдать доступ…» сразу показывает системный запрос — в окне и в панели из меню, ровно один раз")
    func statusCallToActionRequestsPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.presentation.callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission))
        #expect(rig.permissions.requestCount == 0, "окно открылось — запроса нет")
        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.permissions.requestCount == 1 }, "нажатие показало запрос")
        #expect(rig.model.selectedPane == .now, "без захода в «Права»")

        let popover = HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 760))
        defer { popover.close() }
        await popover.settle()
        #expect(await popover.click("status.callToAction"))
        #expect(await eventually { rig.permissions.requestCount == 2 }, "в панели из меню — тот же призыв")
        await window.settle(200)
        #expect(rig.permissions.requestCount == 2, "каждое нажатие — ровно один запрос")
    }

    // MARK: «Запомнить», «Вернуть», «Отменить»

    @Test("«Запомнить» сохраняет раскладку и окна, «Вернуть» возвращает окна, «Отменить» откатывает: каждая кнопка — своя служба, один раз")
    func rememberRestoreUndoRoute() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()

        #expect(await window.click("action.remember"))
        #expect(await eventually { rig.windows.calls.contains(.saveWindows(pinned: true)) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .saveCurrentLayout }.count == 1)
        #expect(rig.windows.calls.filter { $0 == .saveWindows(pinned: true) }.count == 1)

        #expect(await window.click("action.restore"))
        #expect(await eventually { rig.windows.calls.contains(.restoreNow(dryRun: false)) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count == 1)
        #expect(!rig.displays.calls.contains(.applyNow), "экраны стоят верно: раскладку не трогаем")

        // Слой окон, как настоящий, говорит «вернула», и окна на своих местах — в строке «Вернула …» появляется «Отменить».
        rig.windows.desksSnapshot = desksInPlace()
        await rig.model.reloadCanvas()
        rig.windows.emit(WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: rig.time.now), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true))
        #expect(await eventually { rig.model.presentation.offersUndo })
        #expect(await window.click("action.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1)
        #expect(rig.model.banner?.text == "Отменила")
    }

    /// Столы заготовки, где все окна на своих местах: иначе состояние — «2 окна сдвинуты», а не «Вернула …».
    func desksInPlace() -> DesksSnapshot {
        var desks = MonitorFixtures.desks()
        for index in desks.windows.indices { desks.windows[index].misplacedGhostID = nil }
        return desks
    }

    /// Рамки на одном месте (с точностью до долей точки).
    func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    @Test("«Запомнить» и «Вернуть» всегда в правом верхнем углу: длинное пояснение переносится слева; «Отменить» — словом в строке «Вернула …», а не третьей кнопкой; главные кнопки не сдвигаются, «Отменить» доходит до службы")
    func mainButtonsStayTopRight() async throws {
        let rig = ModelRig()
        await rig.start()
        // Узкая страница (как при открытой правой панели): длинное пояснение здесь переносится на несколько строк.
        let window = stage(rig, size: NSSize(width: 760, height: 1300))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        let short = try #require(await window.frame("status.text"))
        let remember = try #require(await window.frame("action.remember"))
        let restore = try #require(await window.frame("action.restore"))
        #expect(restore.maxX > window.host.bounds.width - 40, "«Вернуть» у правого края страницы: \(restore)")
        #expect(remember.maxX <= restore.minX && abs(remember.midY - restore.midY) < 1, "обе кнопки в одной строке")
        #expect(abs(remember.minY - short.minY) < 1, "кнопки наверху, на уровне заголовка: \(remember) против \(short)")
        #expect(window.frames.frame("action.undo") == nil, "отменять нечего — строки «Отменить» нет")

        // Длинное пояснение и призыв под ним: DisplayLink Manager выключен, а правую ждут.
        rig.displays.monitors = MonitorFixtures.rightWithDisplayLinkOff()
        rig.displays.emit(DisplayLayerState(status: .assembling(have: 3, want: 4, since: rig.time.now), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.presentation.callToAction?.command == .startDisplayLink })
        await window.settle(400)
        let long = try #require(await window.frame("status.text"))
        #expect(long.height > short.height + 20, "пояснение выросло: \(short.height) → \(long.height)")
        #expect(long.maxX <= remember.minX, "пояснение переносится в левой колонке и не заходит под кнопки: \(long) против \(remember)")
        let rememberLong = try #require(await window.frame("action.remember"))
        let restoreLong = try #require(await window.frame("action.restore"))
        #expect(same(rememberLong, remember), "«Запомнить» на месте: \(remember) → \(rememberLong)")
        #expect(same(restoreLong, restore), "«Вернуть» на месте: \(restore) → \(restoreLong)")

        // Набор собрался, окна вернули (и все на своих местах) — в строке «Вернула …» появилось «Отменить».
        rig.windows.desksSnapshot = desksInPlace()
        rig.displays.monitors = MonitorFixtures.completeSet
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        rig.windows.emit(WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: rig.time.now), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true))
        #expect(await eventually { rig.model.availability.undo && rig.model.presentation.offersUndo })
        await window.settle(400)
        let undo = try #require(await window.frame("action.undo"))
        let statusUndo = try #require(await window.frame("status.text"))
        let rememberUndo = try #require(await window.frame("action.remember"))
        let restoreUndo = try #require(await window.frame("action.restore"))
        #expect(same(rememberUndo, remember), "«Запомнить» на месте и с «Отменить»: \(remember) → \(rememberUndo)")
        #expect(same(restoreUndo, restore), "«Вернуть» на месте и с «Отменить»: \(restore) → \(restoreUndo)")
        #expect(statusUndo.insetBy(dx: -1, dy: -1).contains(undo), "«Отменить» — в строке состояния, а не у кнопок: \(undo) против \(statusUndo)")
        #expect(undo.maxX <= remember.minX, "не третья кнопка рядом с «Вернуть»: \(undo) против \(remember)")

        #expect(await window.click("action.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1, "одно нажатие — одна отмена")
    }

    @Test("Призыв под заголовком — синей кнопкой: доступ, который macOS сбросила, — «Открыть настройки» открывает «Системные настройки» сразу (панели «Права» не нужно); системного запроса нет")
    func callToActionOpensSystemSettings() async {
        // У невыданного призыв — «Выдать доступ…» (системный запрос); у сброшенного после обновления запрос не поможет — нужен переключатель.
        let rig = ModelRig(permission: .grantedToEarlierBuild)
        rig.model.windowOpener = {}
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.presentation.callToAction == StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings))
        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.permissions.settingsOpenCount == 1 }, "открыты «Системные настройки → Универсальный доступ»")
        #expect(rig.permissions.requestCount == 0, "системный запрос тут не поможет — его нет")
        #expect(rig.model.selectedPane == .now, "правая панель не открывалась")
        await window.settle(300)
        #expect(await window.frame("status.callToAction") != nil, "призыв на месте, пока доступ не включат заново")
    }

    @Test("Пока ждём монитор или набор неполный, под столом нет «3 из 4 экранов» и подсказки о погашенных кнопках — это уже в заголовке; в остальных состояниях они на месте")
    func footerDoesNotRepeatWaiting() async {
        let rig = ModelRig(display: DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: false))
        rig.displays.monitors = MonitorFixtures.lateRight()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("status.text") != nil)
        #expect(rig.model.canvas.connectedCount == 3 && !rig.model.availability.remember, "монитора нет, кнопки погашены")
        #expect(window.frames.frame("desk.screensCount") == nil, "«3 из 4 экранов» не повторяется")
        #expect(window.frames.frame("desk.hint") == nil, "«Ждём остальные экраны» не повторяется")

        rig.displays.emit(DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.status == .incompleteSet(have: 3, want: 4) })
        await window.settle(300)
        #expect(window.frames.frame("desk.screensCount") == nil && window.frames.frame("desk.hint") == nil, "неполный набор — тоже")

        rig.displays.emit(DisplayLayerState(status: .settling(since: rig.time.now), hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.status == .settling })
        await window.settle(300)
        #expect(await window.frame("desk.hint") != nil, "экраны меняются — почему кнопки погашены, сказано под столом")

        rig.displays.emit(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        #expect(await eventually { rig.model.status == .noProfile })
        await window.settle(300)
        #expect(await window.frame("desk.screensCount") != nil, "монитора нет, а заголовок о другом — «3 из 4 экранов» на месте")
    }

    @Test("Отдельные шаги живут в настройках под «Дополнительно» («Только мониторы», «Только окна»): пока блок свёрнут, их нет, раскрыли — каждая кнопка доходит до своей службы")
    func advancedActionsRoute() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1800))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(window.frames.frame("settings.advanced.applyLayout") == nil, "блок свёрнут: отдельных кнопок не видно")
        #expect(await window.click("settings.advanced"))
        #expect(await eventually { rig.model.settingsAdvancedOpen })
        await window.settle(300)

        #expect(await window.click("settings.advanced.applyLayout"))
        #expect(await eventually { rig.displays.calls.contains(.applyNow) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1)

        #expect(await window.click("settings.advanced.applyWindows"))
        #expect(await eventually { rig.windows.calls.contains(.restoreNow(dryRun: false)) })
        await rig.model.waitForActions()

        #expect(await window.click("settings.advanced.saveLayout"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        await rig.model.waitForActions()

        #expect(await window.click("settings.advanced.saveWindows"))
        #expect(await eventually { rig.windows.calls.contains(.saveWindows(pinned: true)) })
        await rig.model.waitForActions()

        #expect(await window.click("settings.advanced"))
        #expect(await eventually { !rig.model.settingsAdvancedOpen }, "второе нажатие сворачивает блок")
    }

    @Test("Недоступная кнопка не нажимается: пока экраны собирают набор, «Запомнить» и «Вернуть» службам ничего не отправляют")
    func disabledButtonsDoNothing() async {
        let rig = ModelRig(display: DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: false))
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(!rig.model.availability.remember && !rig.model.availability.restore)
        await window.click("action.remember")
        await window.click("action.restore")
        await window.click("action.undo")
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.displays.calls.allSatisfy { if case .saveCurrentLayout = $0 { false } else if case .applyNow = $0 { false } else { true } })
        #expect(rig.model.banner == nil)
    }

    @Test("Нет права на окна: «Запомнить» запоминает мониторы и честно говорит, что окна нет; службе окон ничего не уходит")
    func rememberWithoutPermissionRoutes() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("action.remember"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.text == "Запомнила мониторы, а окна — нет: нужен доступ", "\(rig.model.banner as Any)")
    }

    @Test("Нет раскладки: «Запомнить» — главная кнопка страницы и сохраняет раскладку")
    func rememberIsMainWithoutProfile() async {
        let rig = ModelRig(display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.status == .noProfile)
        #expect(await window.click("action.remember"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
    }

    @Test("Отказ слоя: у состояния есть призыв «Перезапустить PANO», он перезапускает программу; без отказа призыва нет")
    func callToActionRelaunches() async {
        final class Counter: @unchecked Sendable { var value = 0 }
        let relaunches = Counter()
        let rig = ModelRig(display: DisplayLayerState(status: .unavailable(reason: NotConnected.displaysReason), hasProfile: false, setIsComplete: false))
        rig.model.windowOpener = {}
        rig.model.relauncher = { relaunches.value += 1; return true }
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("status.callToAction"))
        #expect(await eventually { relaunches.value == 1 })

        let calm = ModelRig()
        await calm.start()
        let calmWindow = stage(calm)
        defer { calmWindow.close(); calm.model.stop() }
        await calmWindow.settle()
        #expect(calmWindow.frames.frame("status.callToAction") == nil, "когда всё в порядке, ссылки нет")
    }

    // MARK: «Что изменится» и места окон

    @Test("«Что изменится» открывает карточку с разницей и места окон на столе; «Скрыть изменения» и крестик закрывают")
    func previewCardAndGhosts() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(window.frames.frame("ghost.w6") == nil, "пока «Что изменится» закрыто, сохранённых мест окон на столе нет")
        #expect(await window.click("action.previewChanges"))
        #expect(await eventually { rig.model.preview != nil })
        await rig.model.waitForActions()
        await window.settle(400)
        #expect(window.frames.frame("preview.close") != nil, "карточка «Что изменится» появилась")
        #expect(window.frames.frame("ghost.w6") != nil, "место окна, которое сдвинется, видно на столе")
        #expect(window.frames.frame("ghost.w1") == nil, "окно на своём месте пунктиром не рисуется")
        #expect(await window.click("preview.close"))
        #expect(await eventually { rig.model.preview == nil })
        // Места окон уходят анимацией (до полсекунды): ждём, пока рамка правда исчезнет, а не фиксированную паузу.
        #expect(await window.gone("ghost.w6"), "закрыли — места окон ушли со стола")

        #expect(await window.click("action.previewChanges"))
        #expect(await eventually { rig.model.preview != nil })
        await rig.model.waitForActions()
        await window.settle(300)
        #expect(await window.click("action.previewChanges"), "та же кнопка теперь «Скрыть изменения»")
        #expect(await eventually { rig.model.preview == nil })
    }

    @Test("Перенос места окна: в «Что изменится» пунктир Календаря брошен на левую — служба получает новое место в долях экрана, «Что изменится» пересчитано")
    func dragGhostInPreview() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await window.click("action.previewChanges"))
        #expect(await eventually { rig.model.preview != nil })
        await rig.model.waitForActions()
        await window.settle(400)
        let ghost = try #require(await window.frame("ghost.w6"), "место Календаря нарисовано")
        let left = try #require(await window.frame("monitor.левая"), "левый экран нарисован")
        let dryRunsBefore = rig.windows.calls.filter { $0 == .restoreNow(dryRun: true) }.count

        window.drag(from: CGPoint(x: ghost.midX, y: ghost.midY), to: CGPoint(x: left.midX, y: left.midY))
        #expect(await eventually { rig.windows.calls.contains { if case .moveGhost("w6", _) = $0 { true } else { false } } })
        await rig.model.waitForActions()

        let moves = rig.windows.calls.compactMap { call -> GhostPlacement? in
            if case .moveGhost(_, let placement) = call { return placement }
            return nil
        }
        #expect(moves.count == 1, "одно перетаскивание — один перенос")
        let placement = try #require(moves.first)
        #expect(placement.slot == MonitorFixtures.left, "окно село на левую панель")
        // Окно 0,26×0,5 средней (2048×1280) — 532×640 точек; на левой той же величины доли те же.
        #expect(abs(placement.fraction.width - 0.26) < 0.001)
        #expect(abs(placement.fraction.height - 0.5) < 0.001)
        #expect(placement.fraction.minX >= 0 && placement.fraction.maxX <= 1.0001)
        #expect(placement.fraction.minY >= 0 && placement.fraction.maxY <= 1.0001)
        #expect(await eventually { rig.windows.calls.filter { $0 == .restoreNow(dryRun: true) }.count > dryRunsBefore },
                "«Что изменится» пересчитано под новое место")
        #expect(rig.model.canvas.ghosts.first { $0.id == "w6" }?.slot == MonitorFixtures.left, "стол показывает место на новом экране")
        #expect(rig.model.canvas.ghosts.first { $0.id == "w6" }?.desktopID == nil, "стол прежнего экрана снят")
        await window.settle(300)
        let moved = try #require(await window.frame("ghost.w6"), "брошенный пунктир не пропал со стола")
        #expect(left.contains(CGPoint(x: moved.midX, y: moved.midY)), "пунктир стоит на левой: \(moved) в \(left)")
    }

    @Test("Нажатие на место окна без движения — не перенос; бросок далеко от экранов — место остаётся прежним; живые окна не тянутся")
    func tapAndFarDropDoNothing() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        // Окно на столе (не место) не тянется: «Что изменится» закрыто — переносить нечего.
        let right = try #require(await window.frame("monitor.правая"))
        window.drag(from: CGPoint(x: right.minX + right.width * 0.25, y: right.minY + right.height * 0.25), to: CGPoint(x: right.midX, y: right.maxY - 10))
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.allSatisfy { if case .moveGhost = $0 { false } else { true } }, "живое окно перетаскиванием не переносится")

        #expect(await window.click("action.previewChanges"))
        #expect(await eventually { rig.model.preview != nil })
        await rig.model.waitForActions()
        await window.settle(400)
        let ghost = try #require(await window.frame("ghost.w6"))
        let center = CGPoint(x: ghost.midX, y: ghost.midY)
        window.click(at: center)
        await window.settle(100)
        // Бросок за правый нижний угол окна: центр далеко от всех экранов.
        window.drag(from: center, to: CGPoint(x: window.host.bounds.width - 2, y: window.host.bounds.height - 2))
        await window.settle(300)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.allSatisfy { if case .moveGhost = $0 { false } else { true } })
        #expect(rig.model.canvas.ghosts.first { $0.id == "w6" }?.slot == MonitorFixtures.middle)
    }

    // MARK: Рабочие столы

    @Test("Точка стола под плиткой показывает на плитке окна того стола, подпись говорит «не открыт»; повторное нажатие — обратно к открытому")
    func desktopDotsSwitchTheTile() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(rig.model.shownDesktopID(for: MonitorFixtures.left) == MonitorFixtures.Desks.left1, "плитка показывает открытый стол")
        #expect(await window.click("desk.левая.\(MonitorFixtures.Desks.left2)"), "у левой есть точка второго стола")
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == MonitorFixtures.Desks.left2 })
        #expect(rig.model.shownDesktopID(for: MonitorFixtures.left) == MonitorFixtures.Desks.left2)
        #expect(rig.model.isViewingOtherDesktop(on: MonitorFixtures.left))
        #expect(rig.windows.calls.isEmpty, "просмотр стола ничего не двигает и службам не шлёт")
        #expect(await window.click("desk.левая.\(MonitorFixtures.Desks.left2)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == nil }, "повторное нажатие вернуло открытый стол")

        #expect(await window.click("desk.левая.\(MonitorFixtures.Desks.left2)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] != nil })
        #expect(await window.click("desk.левая.\(MonitorFixtures.Desks.left1)"), "нажатие на открытый стол — тоже обратно")
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == nil })
    }

    @Test("Строка стола на карточке экрана делает то же, что точка; выбор сбрасывается, когда этот стол открыли на экране, и когда окно закрыли")
    func desktopRowsAndReset() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await window.click("desk.row.средняя.\(MonitorFixtures.Desks.middle3)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.middle] == MonitorFixtures.Desks.middle3 })

        // Владелец открыл на средней панели стол 3: выбор больше не нужен — плитка и так его показывает.
        var desks = MonitorFixtures.desks()
        if let index = desks.screens.firstIndex(where: { $0.slot == MonitorFixtures.middle }) {
            for desktop in desks.screens[index].desktops.indices {
                desks.screens[index].desktops[desktop].isCurrent = desks.screens[index].desktops[desktop].id == MonitorFixtures.Desks.middle3
            }
        }
        rig.windows.desksSnapshot = desks
        await rig.model.reloadCanvas()
        #expect(rig.model.viewedDesktops[MonitorFixtures.middle] == nil, "открытый стол выбор снял")

        #expect(await window.click("desk.row.левая.\(MonitorFixtures.Desks.left2)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] != nil })
        rig.model.windowDisappeared()
        #expect(rig.model.viewedDesktops.isEmpty, "окно закрыли — открыв снова, владелец видит то, что на экранах сейчас")
    }

    @Test("Окно программы открыто — слой окон держит столы свежими; закрыто — перестаёт")
    func desksWatchFollowsWindow() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.windows.desksWatchChanges.last == true })
        rig.model.windowDisappeared()
        #expect(await eventually { rig.windows.desksWatchChanges.last == false })
        rig.model.stop()
    }

    // MARK: Профили

    @Test("Удаление профиля: «Удалить» только спрашивает, «Отмена» ничего не стирает, подтверждение стирает раскладку и окна")
    func deleteProfileConfirmation() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.profiles"))
        await window.settle(300)
        let target = "2be8d5a90c11"

        #expect(await window.click("profile.delete.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } }, "первое нажатие ничего не стёрло")

        #expect(await window.click("profile.cancel"))
        #expect(await eventually { rig.model.pendingDeletion == nil })
        #expect(rig.windows.calls.isEmpty)
        await window.settle(300)

        #expect(await window.click("profile.delete.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        await rig.time.advance(milliseconds: 800)  // часы модели ручные: «Удалить» принимается не раньше 0,7 с после вопроса
        #expect(await window.click("profile.confirm"))
        #expect(await eventually { rig.displays.calls.contains(.deleteProfile(target)) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.contains(.deleteWindows(target)))
        #expect(!rig.model.profiles.contains { $0.id == target })
        #expect(rig.model.banner?.text == "Забыла эти мониторы")
    }

    @Test("Удаление профиля: «Отмена» встаёт на место корзины и покрывает её целиком, «Удалить» левее — двойной щелчок по корзине профиль не удаляет")
    func deleteDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.profiles"))
        await window.settle(300)
        let target = "2be8d5a90c11"
        let trash = try #require(await window.frame("profile.delete.\(target)"))
        let spot = CGPoint(x: trash.midX, y: trash.midY)

        window.click(at: spot)  // первый щелчок: «Удалить профиль?»
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        let cancel = try #require(await window.frame("profile.cancel"))
        let confirm = try #require(await window.frame("profile.confirm"))
        #expect(cancel.minX <= trash.minX + 1 && cancel.maxX >= trash.maxX - 1, "«Отмена» покрывает корзину по ширине: \(cancel) против \(trash)")
        #expect(abs(cancel.midY - trash.midY) < 2, "и по высоте: кнопки не сдвинулись вниз")
        #expect(cancel.contains(spot) && !confirm.contains(spot), "в точке первого щелчка теперь «Отмена», а не «Удалить»")
        #expect(cancel.contains(CGPoint(x: trash.minX + 2, y: trash.midY)) && !confirm.contains(CGPoint(x: trash.minX + 2, y: trash.midY)), "и у левого края прежней кнопки")
        #expect(confirm.maxX <= cancel.minX, "«Удалить» левее «Отмены»")
        let question = try #require(await window.frame("profile.question"), "вопрос встал вместо строк подробностей")
        #expect(question.maxY <= cancel.minY, "вопрос — над кнопками, а не втиснут в их строку: \(question) против \(cancel)")
        #expect(question.height >= 14, "вопрос обычного размера, не сжат: \(question.height)")

        window.click(at: spot)  // второй щелчок того же двойного
        #expect(await eventually { rig.model.pendingDeletion == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } } && rig.windows.calls.isEmpty, "профиль не удалён")
    }

    // MARK: Настройки

    @Test("Проверка записи: «Отмена» встаёт на место «Проверить…» и покрывает её целиком, «Начать» левее — двойной щелчок проверку не запускает")
    func writeCheckDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1800))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(await window.click("settings.advanced"))
        await window.settle(300)
        let check = try #require(await window.frame("settings.writeCheck.swapNeighbors"))
        let spot = CGPoint(x: check.midX, y: check.midY)

        window.click(at: spot)  // первый щелчок: «Экраны сдвинутся. Начать?»
        #expect(await eventually { rig.model.pendingWriteCheck == .swapNeighbors })
        await window.settle(300)
        let cancel = try #require(await window.frame("settings.writeCheck.cancel"))
        let start = try #require(await window.frame("settings.writeCheck.start"))
        #expect(cancel.minX <= check.minX + 1 && cancel.maxX >= check.maxX - 1, "«Отмена» покрывает «Проверить…» по ширине: \(cancel) против \(check)")
        #expect(abs(cancel.midY - check.midY) < 2, "и по высоте: кнопки не сдвинулись вниз")
        #expect(cancel.contains(spot) && !start.contains(spot), "в точке первого щелчка теперь «Отмена», а не «Начать»")
        #expect(cancel.contains(CGPoint(x: check.minX + 2, y: check.midY)) && !start.contains(CGPoint(x: check.minX + 2, y: check.midY)), "и у левого края прежней кнопки")
        #expect(start.maxX <= cancel.minX, "«Начать» левее «Отмены»")

        window.click(at: spot)  // второй щелчок того же двойного
        #expect(await eventually { rig.model.pendingWriteCheck == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(rig.displays.calls.allSatisfy { if case .checkWrite = $0 { false } else { true } }, "экраны не тронуты")
    }

    @Test("Проверка записи: «Начать» нажимается настоящей мышью не раньше 0,7 с после вопроса и запускает проверку один раз")
    func writeCheckStartButton() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1800))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(await window.click("settings.advanced"))
        await window.settle(300)
        #expect(await window.click("settings.writeCheck.swapNeighbors"))
        #expect(await eventually { rig.model.pendingWriteCheck == .swapNeighbors })
        await window.settle(300)
        #expect(await window.click("settings.writeCheck.start"))  // часы модели ручные: прошло 0 с
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.model.pendingWriteCheck == .swapNeighbors, "рано: вопрос остался")
        #expect(rig.displays.calls.allSatisfy { if case .checkWrite = $0 { false } else { true } })

        await rig.time.advance(milliseconds: 800)
        #expect(await window.click("settings.writeCheck.start"))
        #expect(await eventually { rig.displays.calls.contains(.checkWrite(.swapNeighbors)) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { if case .checkWrite = $0 { true } else { false } }.count == 1)
    }

    @Test("Настройки: системные переключатели «Возвращать после сна» и «Открывать при входе» достижимы и переключают; пауза выбирается системным списком и записывается")
    func settingsControls() async throws {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false))
        await rig.start()
        // С раскрытым «Дополнительно» панель длиннее окна: кнопка «Сбросить» внизу, в невидимом окне повыше, иначе она за краем прокрутки.
        let window = stage(rig, size: NSSize(width: 1320, height: 2400))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)

        #expect(!rig.model.settings.autoRestore)
        let auto = try #require(await window.nativeControl(NSControl.self, in: "settings.autoRestore"), "системный переключатель в строке")
        #expect(window.isReachable(auto), "нажатие владельца попадает в переключатель, а не в обводку поверх")
        auto.performClick(nil)
        #expect(await eventually { rig.model.settings.autoRestore })
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) })

        let login = try #require(await window.nativeControl(NSControl.self, in: "settings.loginItem"))
        #expect(window.isReachable(login))
        login.performClick(nil)
        #expect(await eventually { rig.login.setCalls == [true] })

        #expect(await window.click("settings.advanced"))
        await window.settle(300)
        let popup = try #require(await window.nativeControl(NSPopUpButton.self, in: "settings.tuning.settle"), "системный список паузы")
        #expect(window.isReachable(popup))
        #expect(popup.itemTitles == SettingsPane.tuningChoices(.settle, current: 3).map { RussianText.elapsed($0) }, "\(popup.itemTitles)")
        #expect(popup.titleOfSelectedItem == "3 с", "выбрано нынешнее значение")
        let index = try #require(popup.itemTitles.firstIndex(of: "8 с"), "\(popup.itemTitles)")
        // Пункт системного списка — его собственным действием (как при выборе мышью; цикл слежения меню не запускается).
        try #require(popup.menu).performActionForItem(at: index)
        #expect(await eventually { rig.model.settings.tuning.settleSeconds == 8 }, "выбрано 8 с")
        #expect(await eventually { rig.displays.calls.contains(.setTuning(rig.model.settings.tuning)) }, "слой экранов получил новую паузу")
        #expect(rig.store.load().tuning.settleSeconds == 8, "и она записана в настройки")

        await window.settle(300)  // кнопка «Сбросить» включается следом за паузами: даём виду перерисоваться
        #expect(await window.click("settings.resetTuning"))
        #expect(await eventually { rig.model.settings.tuning == .standard })
    }

    @Test("Готовые значения пауз: в пределах поля и кратные шагу, с паузой по умолчанию и нынешней, даже если её нет среди готовых")
    func tuningChoices() {
        #expect(SettingsPane.tuningChoices(.settle, current: 3) == [1, 2, 3, 5, 6, 8, 10, 15, 20, 30])
        #expect(SettingsPane.tuningChoices(.settle, current: 7) == [1, 2, 3, 5, 6, 7, 8, 10, 15, 20, 30], "7 с — не из готовых, но в списке")
        #expect(SettingsPane.tuningChoices(.settleAfterWake, current: 6).first == 2, "не ниже предела поля")
        #expect(SettingsPane.tuningChoices(.partialSet, current: 45) == [10, 15, 20, 30, 45, 60, 90, 120, 180, 300], "шаг 5 с, до 5 минут")
        for field in RestoreTuning.Field.allCases {
            let choices = SettingsPane.tuningChoices(field, current: RestoreTuning.standard.value(field))
            #expect(choices.allSatisfy(field.range.contains), "\(field): всё в пределах")
            #expect(choices.contains(RestoreTuning.standard.value(field)), "\(field): есть значение по умолчанию")
        }
    }

    @Test("Запуск при входе ждёт разрешения: вместо пути словами — кнопка «Открыть «Объекты входа»»; нажатие доходит до службы один раз, разрешили — строка уходит сама")
    func loginItemsApproval() async throws {
        let rig = ModelRig()
        rig.login.requiresApproval = true
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(window.frames.frame("settings.loginItems.open") == nil, "пока запуск при входе не включали — кнопки нет")

        let login = try #require(await window.nativeControl(NSControl.self, in: "settings.loginItem"))
        login.performClick(nil)
        #expect(await eventually { rig.model.login.needsApproval }, "macOS ждёт разрешения")
        await window.settle(300)
        #expect(await window.click("settings.loginItems.open"))
        #expect(await eventually { rig.login.settingsOpenCount == 1 })
        await window.settle(200)
        #expect(rig.login.settingsOpenCount == 1, "одно нажатие — одно открытие «Объектов входа»")

        // Владелец разрешил в «Системных настройках»: через 2 с программа перечитала состояние — строка с кнопкой ушла.
        rig.login.approve()
        await rig.waitForSleepers(2)  // перечитывание после «Открыть «Объекты входа»» и опрос окна (оно открыто)
        await rig.time.advance(2)
        #expect(await eventually { !rig.model.login.needsApproval && rig.model.login.enabled })
        await window.settle(300)
        #expect(window.frames.frame("settings.loginItems.open") == nil, "разрешено — кнопки больше нет")
    }

    @Test("«Стекло окна»: системный ползунок достижим, меняет прозрачность окна и записывает её в настройки, когда его отпустили")
    func windowGlassSlider() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(rig.model.settings.windowGlass == WindowGlassDefaults.standard)
        let slider = try #require(await window.nativeControl(NSSlider.self, in: "settings.windowGlass"), "системный ползунок")
        #expect(window.isReachable(slider))
        slider.doubleValue = slider.minValue + (slider.maxValue - slider.minValue) * 0.8
        slider.sendAction(slider.action, to: slider.target)
        #expect(await eventually { abs(rig.model.settings.windowGlass - 0.8) < 0.001 }, "прозрачность 80 %")
        #expect(await eventually { abs(rig.store.load().windowGlass - 0.8) < 0.001 }, "и записана в файл настроек")
    }

    @Test("Яркость на карточке экрана: системный ползунок достижим и затемняет именно этот экран")
    func brightnessSlider() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let slider = try #require(await window.nativeControl(NSSlider.self, in: "brightness.левая"))
        #expect(window.isReachable(slider))
        // Ползунок 30…100 % в долях: 0 — самый тёмный (30 %).
        slider.doubleValue = slider.minValue
        slider.sendAction(slider.action, to: slider.target)
        #expect(await eventually { rig.model.brightness(for: MonitorFixtures.left) == AppModel.minimumBrightness })
        #expect(rig.model.brightness(for: MonitorFixtures.middle) == 100, "соседний экран не тронут")
        #expect(await eventually { rig.store.load().dimming[MonitorFixtures.left.rawValue] == 100 - AppModel.minimumBrightness })
    }

    @Test("«Возвращать после сна» на странице: системный переключатель достижим и включает автовосстановление")
    func pageAutoRestoreSwitch() async throws {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false))
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        let toggle = try #require(await window.nativeControl(NSControl.self, in: "action.autoRestore.switch"))
        #expect(window.isReachable(toggle))
        toggle.performClick(nil)
        #expect(await eventually { rig.model.settings.autoRestore })
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) })
    }

    // MARK: Итог, который нужно дочитать

    @Test("Залипший итог (провал проверки записи): у него есть крестик, нажатие закрывает; у обычного итога крестика нет")
    func stickyBannerHasCloseButton() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        rig.model.show(("Мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова", .bad), sticky: true)
        await window.settle(800)  // сообщение выезжает снизу полсекунды: рамка крестика встаёт на место после анимации
        #expect(window.frames.frame("banner.close") != nil, "у залипшего итога есть крестик")
        #expect(await window.click("banner.close"))
        #expect(await eventually { rig.model.banner == nil })

        let plain = ModelRig()
        await plain.start()
        let plainWindow = stage(plain)
        defer { plainWindow.close(); plain.model.stop() }
        await plainWindow.settle()
        plain.model.show(("Мониторы запомнены · 4 монитора", .good))
        await plainWindow.settle(800)
        #expect(plain.model.banner != nil && plainWindow.frames.frame("banner.close") == nil, "у обычного итога крестика нет — он исчезает сам")
    }
}
