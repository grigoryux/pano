import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Окно целиком — одна страница: крупно что сейчас и «Запомнить» / «Вернуть», блок «Профили», макет с окнами открытого стола,
// карточки мониторов с рабочими столами, справа — системная боковая панель «Настройки». Всё, что проверено по отдельности (модель,
// панель из строки меню, подписи), здесь проверяется ещё раз «как человек»: настоящее окно программы поднимается в невидимом окне
// за экраном, и в него нажимают настоящими событиями мыши. Нажатие должно дойти до нужной службы — и ровно один раз.
//
// Шапка окна — системная полоса инструментов; у невидимого окна тестов (без рамки) её нет, поэтому над окном стоит её рисованная
// копия `WindowHeaderRow` с теми же кнопками и тем же действием (`stage(_:)`). Системные переключатель и ползунок синтетическим
// нажатием не трогаем (вешают процесс тестов): `nativeControl` находит сам элемент, проверяет, что нажатие владельца в него попало
// бы, и действует его средствами.
// ═══════════════════════════════════════════════════════════════════════════════

/// Окно для теста: рисованная шапка над окном программы — как в живом окне, где шапка над страницей.
/// - Parameter drawnGlass: снимок для глаз — вместо стекла, которого на снимке не видно, его рисованный двойник.
/// - Parameter drawnControls: картинка для страницы проекта — переключатель и ползунок такие, как в действующем окне, а не серые.
@MainActor
func stage(
    _ rig: ModelRig, size: NSSize = NSSize(width: 1320, height: 1300), drawnGlass: Bool = false, drawnControls: Bool = false
) -> HiddenWindow {
    HiddenWindow(
        VStack(spacing: 0) {
            WindowHeaderRow(model: rig.model)
                // На снимке шапка лежит на той же подложке, что страница: в живом окне она одна на всё окно.
                .background { if drawnGlass { WindowGlass(amount: rig.model.settings.windowGlass) } }
            MainWindow(model: rig.model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.drawnGlass, drawnGlass)
        .environment(\.drawnControls, drawnControls),
        size: size
    )
}

@MainActor
@Suite("Окно целиком: невидимое окно тестов не попадает на экран владельца", .serialized, .timeLimit(.hangGuard))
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
        // Нажатия («⚙», карточка профиля, «···») и открытие правой панели окно с места не двигают.
        await window.click("toolbar.pane.settings")
        await window.click("toolbar.pane.settings")
        #expect(await window.click("profile.arr-edit"), "карточка профиля нажимается")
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
@Suite("Окно целиком: нажатия доходят до служб", .serialized, .timeLimit(.hangGuard))
struct MainWindowTests {
    // MARK: Шапка и правая панель

    @Test("«⚙» открывает «Настройки» справа, повторное нажатие закрывает; крестик и Esc закрывают; значка «Права» в шапке нет даже без доступа")
    func headerOpensInspector() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.selectedPane == .now)
        #expect(window.frames.frame("toolbar.access") == nil && window.frames.frame("toolbar.pane.profiles") == nil, "в шапке — только «⚙»")
        #expect(await window.click("toolbar.pane.settings"), "«⚙» есть в шапке")
        await window.settle(150)
        #expect(rig.model.selectedPane == .settings)
        #expect(await window.frame("inspector.close") != nil, "правая панель открыта")
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(150)
        #expect(rig.model.selectedPane == .now, "второе нажатие на «⚙» закрывает панель")

        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(150)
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
        rig.model.togglePane(.settings)
        #expect(rig.model.selectedPane == .settings && rig.model.inspectorPane == .settings)
        rig.model.togglePane(.settings)
        #expect(rig.model.selectedPane == .now && rig.model.inspectorPane == .settings)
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

    @Test("«Доступ к окнам» в «Настройках», не выдан: «Выдать доступ…» — единственная кнопка, что показывает системный запрос; «Проверить» только проверяет; выдан — кнопок нет")
    func permissionButtonsRoute() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1600))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        #expect(rig.permissions.requestCount == 0, "«Настройки» открылись — запроса нет")
        #expect(await window.frame("settings.access") != nil, "строка «Доступ к окнам» — в «Настройках»")
        #expect(window.frames.frame("permission.openAccessibilitySettings") == nil, "у невыданного — запрос, а не «Открыть настройки»")

        let probes = rig.permissions.probeCount
        #expect(await window.click("permission.recheckPermission"))
        #expect(await eventually { rig.permissions.probeCount > probes }, "«Проверить» перепроверяет тихо")
        #expect(rig.permissions.requestCount == 0)

        #expect(await window.click("permission.requestPermission"))
        #expect(rig.permissions.requestCount == 1, "нажатие «Выдать доступ…» показало запрос ровно один раз")
        #expect(rig.permissions.settingsOpenCount == 0)

        rig.permissions.state = .granted
        await rig.model.recheckPermission()
        await window.settle(300)
        #expect(window.frames.frame("permission.requestPermission") == nil && window.frames.frame("permission.recheckPermission") == nil,
                "выдан — «выдан ✓» без кнопок («Проверить» — только когда доступа нет)")
        #expect(await window.frame("settings.access.value") != nil)
    }

    @Test("Доступ сброшен после обновления: запроса нет вовсе, есть «Открыть настройки» и «Проверить»; «Открыть настройки» открывает «Системные настройки», «Проверить» перепроверяет тихо")
    func earlierBuildButtons() async {
        let rig = ModelRig(permission: .grantedToEarlierBuild)
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1600))
        defer { window.close(); rig.model.stop() }
        rig.model.selectedPane = .settings
        await window.settle(300)
        #expect(window.frames.frame("permission.requestPermission") == nil, "кнопки запроса у залипшего права нет")
        #expect(await window.click("permission.openAccessibilitySettings"))
        #expect(await eventually { rig.permissions.settingsOpenCount == 1 })
        let before = rig.permissions.probeCount
        rig.permissions.state = .granted
        #expect(await window.click("permission.recheckPermission"))
        #expect(await eventually { rig.model.permission == .granted })
        #expect(rig.permissions.probeCount > before)
        #expect(rig.permissions.requestCount == 0)
    }

    @Test("Выдали право в «Системных настройках» — строка «Доступ к окнам» сама переходит в «выдан», нажимать ничего не нужно")
    func checklistFollowsGrant() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1600))
        defer { window.close(); rig.model.stop() }
        rig.model.selectedPane = .settings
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

    @Test("«Нужен доступ к окнам»: «Выдать доступ…» наверху страницы сразу показывает системный запрос — в окне и в панели из меню, ровно один раз")
    func statusCallToActionRequestsPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.presentation.callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission))
        #expect(rig.permissions.requestCount == 0, "окно открылось — запроса нет")
        #expect(rig.model.systemBanner?.primary == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission))
        #expect(await window.click("banner.primary"))
        #expect(await eventually { rig.permissions.requestCount == 1 }, "нажатие показало запрос")
        #expect(rig.model.selectedPane == .now, "без захода в «Настройки»")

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

    @Test("Вернула, а окно потом сдвинули: крупно — «2 окна не на месте», но «Отменить» в строке «вернула …» осталось и доходит до службы один раз")
    func undoSurvivesAMovedWindow() async {
        let rig = ModelRig(windows: WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: MonitorFixtures.ago(120)),
            counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: MonitorFixtures.oldSetID))
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await eventually { rig.model.headline.title == "2 окна не на месте" })
        #expect(rig.model.headline.main == .restore && rig.model.headline.tellsReturn)
        #expect(await window.click("action.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1)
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

    @Test("Полоса над профилями, доступ сброшен после обновления: «Открыть настройки» открывает «Системные настройки» сразу (заходить в «Настройки» PANO не нужно); системного запроса нет")
    func callToActionOpensSystemSettings() async {
        // У невыданного призыв — «Выдать доступ…» (системный запрос); у сброшенного после обновления запрос не поможет — нужен переключатель.
        let rig = ModelRig(permission: .grantedToEarlierBuild)
        rig.model.windowOpener = {}
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(rig.model.systemBanner?.primary == StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings))
        #expect(await window.click("banner.primary"))
        #expect(await eventually { rig.permissions.settingsOpenCount == 1 }, "открыты «Системные настройки → Универсальный доступ»")
        #expect(rig.permissions.requestCount == 0, "системный запрос тут не поможет — его нет")
        #expect(rig.model.selectedPane == .now, "правая панель не открывалась")
        await window.settle(300)
        #expect(await window.frame("banner.primary") != nil, "вопрос на месте, пока доступ не включат заново")
    }

    @Test("Пока ждём монитор или набор неполный, «Подключено 3 из 4 мониторов» под макетом не повторяется — это сказано крупно наверху; в остальных состояниях счёт на месте")
    func footerDoesNotRepeatWaiting() async {
        let rig = ModelRig(display: DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.referenceNow), hasProfile: true, setIsComplete: false))
        rig.displays.monitors = MonitorFixtures.lateRight()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.frame("banner") != nil, "о мониторе сказано наверху")
        #expect(rig.model.canvas.connectedCount == 3 && !rig.model.availability.remember, "монитора нет, кнопки погашены")
        #expect(window.frames.frame("desk.screensCount") == nil, "«3 из 4» не повторяется")

        rig.displays.emit(DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.status == .incompleteSet(have: 3, want: 4) })
        await window.settle(300)
        #expect(window.frames.frame("desk.screensCount") == nil, "неполный набор — тоже")

        rig.displays.emit(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        #expect(await eventually { rig.model.status == .noProfile })
        await window.settle(300)
        #expect(await window.frame("desk.screensCount") != nil, "монитора нет, а наверху о другом — «Подключено 3 из 4 мониторов» под макетом на месте")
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

    @Test("Нет раскладки, а профиль выбран: «Запомнить» в блоке «Профили» сохраняет раскладку")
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

    @Test("Отказ слоя: наверху «Перезапустить PANO», кнопка перезапускает программу; без отказа вопроса нет")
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
        #expect(await window.frame("banner") != nil, "сбой — крупно наверху")
        #expect(await window.click("banner.primary"))
        #expect(await eventually { relaunches.value == 1 })

        let calm = ModelRig()
        await calm.start()
        let calmWindow = stage(calm)
        defer { calmWindow.close(); calm.model.stop() }
        await calmWindow.settle()
        #expect(calmWindow.frames.frame("banner") == nil && calmWindow.frames.frame("banner.primary") == nil, "когда всё в порядке, вопроса нет вовсе")
    }

    // MARK: «Что изменится» и места окон

    @Test("Мышь над «Вернуть»: через мгновение окна на макете стоят там, куда встанут настоящие, и под ним подсказка об этом; мышь ушла — вернулись; отдельной кнопки «Что изменится» на странице нет")
    func hoverShowsGhostsOnTheCanvas() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(window.frames.frame("action.previewChanges") == nil && window.frames.frame("preview.close") == nil, "ни кнопки, ни карточки «Что изменится»")
        #expect(window.frames.frame("ghost.w6") == nil, "пока мышь не над «Вернуть», сохранённых мест окон на макете нет")
        #expect(rig.model.headline.explainsRings && window.frames.frame("desk.misplacedHint") == nil, "что значат оранжевые рамки, сказано крупно наверху — под макетом не повторяется")
        let sleepers = rig.time.clock.sleeperCount  // опрос окна (оно открыто) уже спит на ручных часах
        rig.model.beginReturnPreview()
        #expect(await eventually { rig.time.clock.sleeperCount > sleepers }, "прогон ждёт паузу наведения")
        await rig.time.advance(milliseconds: 300)
        #expect(await eventually { rig.model.preview != nil })
        await window.settle(400)
        #expect(await window.frame("ghost.w6") != nil, "место окна, которое сдвинется, можно перетащить")
        #expect(window.frames.frame("ghost.w1") == nil, "окно и так на своём месте — переносить нечего")
        #expect(await window.frame("desk.misplacedHint") != nil, "«Так встанут окна»")
        rig.model.endReturnPreview()
        #expect(await window.gone("ghost.w6"), "мышь ушла — макет снова показывает, как всё стоит сейчас")
        #expect(await window.gone("desk.misplacedHint"))
    }

    @Test("Перенос места окна: пунктир Календаря брошен на левую — служба получает новое место в долях экрана, «куда встанут окна» пересчитано")
    func dragGhostInPreview() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        await rig.model.run(.previewChanges)
        #expect(rig.model.preview != nil)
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
        // Окно на макете (не место) не тянется: мест окон не видно — переносить нечего.
        let right = try #require(await window.frame("monitor.правая"))
        window.drag(from: CGPoint(x: right.minX + right.width * 0.25, y: right.minY + right.height * 0.25), to: CGPoint(x: right.midX, y: right.maxY - 10))
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.allSatisfy { if case .moveGhost = $0 { false } else { true } }, "живое окно перетаскиванием не переносится")

        await rig.model.run(.previewChanges)
        #expect(rig.model.preview != nil)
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

    @Test("Нажатие на стол в карточке монитора показывает на макете окна того стола; повторное нажатие (или нажатие на открытый) — обратно; на самом макете столов-кнопок нет")
    func desktopRowSwitchesTheStage() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(rig.model.shownDesktopID(for: MonitorFixtures.left) == MonitorFixtures.Desks.left1, "макет показывает открытый стол")
        #expect(window.frames.frame("desk.левая.\(MonitorFixtures.Desks.left2)") == nil, "номеров столов на макете нет: их место — карточка монитора")
        #expect(await window.click("desk.row.левая.\(MonitorFixtures.Desks.left2)"), "у левой есть второй стол")
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == MonitorFixtures.Desks.left2 })
        #expect(rig.model.shownDesktopID(for: MonitorFixtures.left) == MonitorFixtures.Desks.left2)
        #expect(rig.model.isViewingOtherDesktop(on: MonitorFixtures.left))
        #expect(rig.windows.calls.isEmpty, "просмотр стола ничего не двигает и службам не шлёт")
        #expect(await window.click("desk.row.левая.\(MonitorFixtures.Desks.left2)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == nil }, "повторное нажатие вернуло открытый стол")

        #expect(await window.click("desk.row.левая.\(MonitorFixtures.Desks.left2)"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] != nil })
        #expect(await window.click("desk.row.левая.\(MonitorFixtures.Desks.left1)"), "нажатие на открытый стол — тоже обратно")
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == nil })
    }

    @Test("Столов много — в модуле видны все: открытый (тринадцатый) тоже, и до последнего можно дотянуться")
    func everyDesktopIsReachable() async throws {
        let rig = ModelRig()
        var desks = MonitorFixtures.desks()
        let index = try #require(desks.screens.firstIndex { $0.slot == MonitorFixtures.left })
        desks.screens[index].desktops = (1...14).map { DesktopOnScreen(id: "many-\($0)", kind: .regular(number: $0), isCurrent: $0 == 13) }
        rig.windows.desksSnapshot = desks
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1120, height: 1250))
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let card = try #require(await window.frame("screen.card.левая"))
        for number in 1...14 {
            let thumb = try #require(window.frames.frame("desk.row.левая.many-\(number)"), "стол \(number)")
            #expect(card.insetBy(dx: -0.5, dy: -0.5).contains(thumb), "стол \(number): \(thumb) в \(card)")
        }
        #expect(await window.click("desk.row.левая.many-14"))
        #expect(await eventually { rig.model.viewedDesktops[MonitorFixtures.left] == "many-14" })
    }

    @Test("Выбранный в карточке стол сбрасывается, когда его открыли на экране, и когда окно закрыли")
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

    @Test("«Запомненные мониторы»: «Забыть…» только спрашивает, «Отмена» ничего не стирает, подтверждение стирает положение и окна набора; у подключённых «Забыть» нет")
    func deleteProfileConfirmation() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1600))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        let target = "2be8d5a90c11"
        #expect(await window.frame("monitors.row.9f3ac01b27d4") != nil && window.frames.frame("monitors.forget.9f3ac01b27d4") == nil,
                "подключённые сейчас забыть нельзя — их профили в работе")

        #expect(await window.click("monitors.forget.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } }, "первое нажатие ничего не стёрло")

        #expect(await window.click("monitors.forget.cancel"))
        #expect(await eventually { rig.model.pendingDeletion == nil })
        #expect(rig.windows.calls.isEmpty)
        await window.settle(300)

        #expect(await window.click("monitors.forget.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        await rig.time.advance(milliseconds: 800)  // часы модели ручные: «Забыть» принимается не раньше 0,7 с после вопроса
        #expect(await window.click("monitors.forget.confirm"))
        #expect(await eventually { rig.displays.calls.contains(.deleteProfile(target)) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.contains(.deleteWindows(target)))
        #expect(!rig.model.profiles.contains { $0.id == target })
        #expect(rig.model.banner?.text == "Забыла эти мониторы")
    }

    @Test("«Забыть»: «Отмена» встаёт на место «Забыть…» и покрывает её целиком, «Забыть» вопроса левее — двойной щелчок набор не стирает")
    func deleteDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 1320, height: 1600))
        defer { window.close(); rig.model.stop() }
        await window.settle()
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(300)
        let target = "2be8d5a90c11"
        let forget = try #require(await window.frame("monitors.forget.\(target)"))
        let spot = CGPoint(x: forget.midX, y: forget.midY)

        window.click(at: spot)  // первый щелчок: «Забыть эти мониторы?»
        #expect(await eventually { rig.model.pendingDeletion == target })
        await window.settle(300)
        let cancel = try #require(await window.frame("monitors.forget.cancel"))
        let confirm = try #require(await window.frame("monitors.forget.confirm"))
        #expect(cancel.minX <= forget.minX + 1 && cancel.maxX >= forget.maxX - 1, "«Отмена» покрывает «Забыть…» по ширине: \(cancel) против \(forget)")
        #expect(abs(cancel.midY - forget.midY) < 2, "и по высоте: кнопки не сдвинулись вниз")
        #expect(cancel.contains(spot) && !confirm.contains(spot), "в точке первого щелчка теперь «Отмена», а не «Забыть»")
        #expect(confirm.maxX <= cancel.minX, "«Забыть» левее «Отмены»")
        let question = try #require(await window.frame("monitors.forget.question"), "вопрос встал вместо строки подробностей")
        #expect(question.maxY <= cancel.minY, "вопрос — над кнопками, а не втиснут в их строку: \(question) против \(cancel)")
        #expect(question.height >= 14, "вопрос обычного размера, не сжат: \(question.height)")

        window.click(at: spot)  // второй щелчок того же двойного
        #expect(await eventually { rig.model.pendingDeletion == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } } && rig.windows.calls.isEmpty, "набор не стёрт")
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
