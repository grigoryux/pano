import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Окно целиком. Всё, что проверено по отдельности (модель, меню, подписи), здесь проверяется ещё раз «как человек»:
// настоящее окно программы поднимается в невидимом окне за экраном, и в него нажимают настоящими событиями мыши.
// Нажатие должно дойти до нужной службы — и ровно один раз.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно целиком: невидимое окно тестов не попадает на экран владельца", .serialized, .timeLimit(.minutes(1)))
struct HiddenWindowTests {
    func onScreen(_ rect: NSRect) -> Bool { NSScreen.screens.contains { $0.frame.intersects(rect) } }

    @Test("Окно стоит за всеми экранами, прозрачно, не ловит мышь и остаётся там, пока в нём что-то происходит")
    func stageStaysOffscreen() async {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(!onScreen(stage.window.frame), "окно за экраном: \(stage.window.frame)")
        #expect(stage.window.alphaValue == 0 && stage.window.ignoresMouseEvents)
        #expect(stage.window.styleMask == [.borderless], "стиль окна тестов не меняют: с заголовком система тянет окно на экран")
        // Нажатия и смена панелей окно с места не двигают.
        await stage.click("sidebar.journal")
        await stage.click("sidebar.settings")
        await stage.settle(200)
        #expect(!onScreen(stage.window.frame), "после нажатий окно всё ещё за экраном: \(stage.window.frame)")
        stage.window.setFrameOrigin(NSPoint(x: 100, y: 100))
        #expect(!onScreen(stage.window.frame), "перемещение окна на экран отклоняется («прибитое» окно)")
    }

    @Test("Окно тестов не выхватывает фокус: программа тестов не активна, окно не главное и не ключевое")
    func stageTakesNoFocus() async {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(!NSApp.isActive, "программа тестов не активна")
        #expect(!stage.window.isKeyWindow && !stage.window.isMainWindow)
    }
}

@MainActor
@Suite("Окно целиком: нажатия доходят до служб", .serialized, .timeLimit(.minutes(1)))
struct MainWindowTests {
    // MARK: Боковая панель

    @Test("Нажатие на строку боковой панели выбирает панель; точка у «Права» горит, пока права нет")
    func sidebarSelectsPanes() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(rig.model.selectedPane == .now)
        for pane in [Pane.profiles, .permissions, .journal, .settings, .now] {
            #expect(await stage.click("sidebar.\(pane.rawValue)"), "строка «\(pane.title)» есть в окне")
            await stage.settle(120)
            #expect(rig.model.selectedPane == pane)
        }
        #expect(rig.model.permissionNeedsAttention)
    }

    // MARK: Права

    @Test("Права: «Выдать доступ…» — единственная кнопка, что показывает системный запрос; «Открыть настройки» открывает панель; «Проверить» только проверяет")
    func permissionButtonsRoute() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.permissions"))
        await stage.settle(300)
        #expect(rig.permissions.requestCount == 0, "панель «Права» открылась — запроса нет")

        #expect(await stage.click("permission.openAccessibilitySettings"))
        #expect(rig.permissions.settingsOpenCount == 1)
        #expect(rig.permissions.requestCount == 0, "открытие настроек запроса не показывает")

        #expect(await stage.click("permission.requestPermission"))
        #expect(rig.permissions.requestCount == 1, "нажатие «Выдать доступ…» показало запрос ровно один раз")
        #expect(rig.permissions.settingsOpenCount == 1)
    }

    @Test("Выдано прежней сборке: запроса нет вовсе, есть «Открыть настройки» и «Проверить»; «Проверить» перепроверяет право тихо")
    func earlierBuildButtons() async {
        let rig = ModelRig(permission: .grantedToEarlierBuild)
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        rig.model.selectedPane = .permissions
        await stage.settle(300)
        #expect(stage.frames.frame("permission.requestPermission") == nil, "кнопки запроса у залипшего права нет")
        let before = rig.permissions.probeCount
        rig.permissions.state = .granted
        #expect(await stage.click("permission.recheckPermission"))
        #expect(await eventually { rig.model.permission == .granted })
        #expect(rig.permissions.probeCount > before)
        #expect(rig.permissions.requestCount == 0)
    }

    @Test("Выдали право в настройках — чек-лист сам переходит в «Выдано», нажимать ничего не нужно")
    func checklistFollowsGrant() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        rig.model.selectedPane = .permissions
        await stage.settle(300)
        #expect(stage.frames.frame("permission.requestPermission") != nil)
        rig.permissions.state = .granted
        await rig.waitForSleepers()
        await rig.time.advance(2)
        #expect(await eventually { rig.model.permission == .granted })
        await stage.settle(300)
        #expect(rig.model.checklist.first?.mark == .granted)
        #expect(rig.permissions.requestCount == 0)
    }

    // MARK: «Применить» и «Отменить»

    @Test("«Применить сейчас», «Применить окна» и «Отменить» доходят до своих служб, каждая — один раз")
    func applyAndUndoRoute() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()

        #expect(await stage.click("action.applyLayout"))
        #expect(await eventually { rig.displays.calls.contains(.applyNow) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1)

        #expect(await stage.click("action.applyWindows"))
        #expect(await eventually { rig.windows.calls.contains(.restoreNow(dryRun: false)) })
        await rig.model.waitForActions()

        #expect(await stage.click("action.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls == [.restoreNow(dryRun: false), .undo])
        #expect(rig.model.banner?.text == "Отменено · 9 окон")
    }

    @Test("Недоступная кнопка не нажимается: без права «Применить окна» и «Сохранить окна» службе окон ничего не отправляют")
    func disabledButtonsDoNothing() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        await stage.click("action.applyWindows")
        await stage.click("action.saveWindows")
        await stage.click("action.undo")
        await stage.settle(200)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner == nil)
        // А доступная рядом — работает.
        #expect(await stage.click("action.saveLayout"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
    }

    @Test("«Показать, что изменится» открывает карточку с разницей; крестик закрывает её")
    func previewCard() async {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("action.previewChanges"))
        #expect(await eventually { rig.model.preview != nil })
        await rig.model.waitForActions()
        await stage.settle(300)
        #expect(stage.frames.frame("preview.close") != nil, "карточка «Что изменится» появилась")
        #expect(await stage.click("preview.close"))
        #expect(await eventually { rig.model.preview == nil })
    }

    @Test("Призыв «Сохранить» у состояния «Раскладка не сохранена» сохраняет раскладку")
    func heroCallToAction() async {
        let rig = ModelRig(display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(rig.model.status == .noProfile)
        #expect(await stage.click("hero.callToAction"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
    }

    // MARK: Профили

    @Test("Удаление профиля: «Удалить» только спрашивает, «Отмена» ничего не стирает, подтверждение стирает раскладку и окна")
    func deleteProfileConfirmation() async {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.profiles"))
        await stage.settle(300)
        let target = "2be8d5a90c11"

        #expect(await stage.click("profile.delete.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await stage.settle(300)
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } }, "первое нажатие ничего не стёрло")

        #expect(await stage.click("profile.cancel"))
        #expect(await eventually { rig.model.pendingDeletion == nil })
        #expect(rig.windows.calls.isEmpty)
        await stage.settle(300)

        #expect(await stage.click("profile.delete.\(target)"))
        #expect(await eventually { rig.model.pendingDeletion == target })
        await stage.settle(300)
        await rig.time.advance(milliseconds: 800)  // часы модели ручные: «Удалить» принимается не раньше 0,7 с после вопроса
        #expect(await stage.click("profile.confirm"))
        #expect(await eventually { rig.displays.calls.contains(.deleteProfile(target)) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.contains(.deleteWindows(target)))
        #expect(!rig.model.profiles.contains { $0.id == target })
        #expect(rig.model.banner?.text == "Профиль удалён")
    }

    @Test("Удаление профиля: «Отмена» встаёт на место корзины и покрывает её целиком, «Удалить» левее — двойной щелчок по корзине профиль не удаляет")
    func deleteDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.profiles"))
        await stage.settle(300)
        let target = "2be8d5a90c11"
        let trash = try #require(await stage.frame("profile.delete.\(target)"))
        let spot = CGPoint(x: trash.midX, y: trash.midY)

        stage.click(at: spot)  // первый щелчок: «Удалить профиль?»
        #expect(await eventually { rig.model.pendingDeletion == target })
        await stage.settle(300)
        let cancel = try #require(await stage.frame("profile.cancel"))
        let confirm = try #require(await stage.frame("profile.confirm"))
        #expect(cancel.minX <= trash.minX + 1 && cancel.maxX >= trash.maxX - 1, "«Отмена» покрывает корзину по ширине: \(cancel) против \(trash)")
        #expect(abs(cancel.midY - trash.midY) < 2, "и по высоте: кнопки не сдвинулись вниз")
        #expect(cancel.contains(spot) && !confirm.contains(spot), "в точке первого щелчка теперь «Отмена», а не «Удалить»")
        #expect(cancel.contains(CGPoint(x: trash.minX + 2, y: trash.midY)) && !confirm.contains(CGPoint(x: trash.minX + 2, y: trash.midY)), "и у левого края прежней кнопки")
        #expect(confirm.maxX <= cancel.minX, "«Удалить» левее «Отмены»")

        stage.click(at: spot)  // второй щелчок того же двойного
        #expect(await eventually { rig.model.pendingDeletion == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } } && rig.windows.calls.isEmpty, "профиль не удалён")
    }

    // MARK: Холст

    @Test("Одно перетаскивание на холсте: призрак окна с правой панели брошен на среднюю — служба получает новое место в долях экрана")
    func dragGhostOnCanvas() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle(600)
        let ghost = try #require(await stage.frame("ghost.w1"), "призрак окна нарисован")
        let middle = try #require(await stage.frame("monitor.средняя"), "средний экран нарисован")
        #expect(middle.contains(CGPoint(x: middle.midX, y: middle.midY)))

        stage.drag(from: CGPoint(x: ghost.midX, y: ghost.midY), to: CGPoint(x: middle.midX, y: middle.midY))
        #expect(await eventually { rig.windows.calls.contains { if case .moveGhost("w1", _) = $0 { true } else { false } } })
        await rig.model.waitForActions()

        let call = try #require(rig.windows.calls.first, "нет вызова службы окон")
        guard case .moveGhost(_, let placement) = call else { Issue.record("первый вызов — не moveGhost: \(call)"); return }
        #expect(placement.slot == MonitorFixtures.middle, "окно село на среднюю панель")
        // Окно 1280×785 на панели 2048×1280: доли 0,625 и 0,613; прижим не даёт выйти за экран.
        #expect(abs(placement.fraction.width - 1280.0 / 2048.0) < 0.001)
        #expect(abs(placement.fraction.height - 785.0 / 1280.0) < 0.001)
        #expect(placement.fraction.minX >= 0 && placement.fraction.maxX <= 1.0001)
        #expect(placement.fraction.minY >= 0 && placement.fraction.maxY <= 1.0001)
        #expect(rig.windows.calls.count == 1, "одно перетаскивание — один вызов")
        let moved = rig.model.canvas.ghosts.first { $0.id == "w1" }
        #expect(moved?.slot == MonitorFixtures.middle, "холст показывает призрак на новом месте")
    }

    @Test("Нажатие на призрак без движения — не перенос; бросок далеко от экранов — окно остаётся на месте")
    func tapAndFarDropDoNothing() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle(600)
        let ghost = try #require(await stage.frame("ghost.w1"))
        let center = CGPoint(x: ghost.midX, y: ghost.midY)
        stage.click(at: center)
        await stage.settle(100)
        // Бросок за правый нижний угол окна: центр далеко от всех экранов.
        stage.drag(from: center, to: CGPoint(x: stage.size.width - 2, y: stage.size.height - 2))
        await stage.settle(300)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.allSatisfy { if case .moveGhost = $0 { false } else { true } })
        #expect(rig.model.canvas.ghosts.first { $0.id == "w1" }?.slot == MonitorFixtures.right)
    }

    // MARK: Настройки

    @Test("Проверка записи: «Отмена» встаёт на место «Проверить…» и покрывает её целиком, «Начать» левее — двойной щелчок проверку не запускает")
    func writeCheckDoubleClickHitsCancel() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.settings"))
        await stage.settle(300)
        let check = try #require(await stage.frame("settings.writeCheck.swapNeighbors"))
        let spot = CGPoint(x: check.midX, y: check.midY)

        stage.click(at: spot)  // первый щелчок: «Экраны сдвинутся. Начать?»
        #expect(await eventually { rig.model.pendingWriteCheck == .swapNeighbors })
        await stage.settle(300)
        let cancel = try #require(await stage.frame("settings.writeCheck.cancel"))
        let start = try #require(await stage.frame("settings.writeCheck.start"))
        #expect(cancel.minX <= check.minX + 1 && cancel.maxX >= check.maxX - 1, "«Отмена» покрывает «Проверить…» по ширине: \(cancel) против \(check)")
        #expect(abs(cancel.midY - check.midY) < 2, "и по высоте: кнопки не сдвинулись вниз")
        #expect(cancel.contains(spot) && !start.contains(spot), "в точке первого щелчка теперь «Отмена», а не «Начать»")
        #expect(cancel.contains(CGPoint(x: check.minX + 2, y: check.midY)) && !start.contains(CGPoint(x: check.minX + 2, y: check.midY)), "и у левого края прежней кнопки")
        #expect(start.maxX <= cancel.minX, "«Начать» левее «Отмены»")

        stage.click(at: spot)  // второй щелчок того же двойного
        #expect(await eventually { rig.model.pendingWriteCheck == nil }, "двойной щелчок отменил вопрос")
        await rig.model.waitForActions()
        #expect(rig.displays.calls.allSatisfy { if case .checkWrite = $0 { false } else { true } }, "экраны не тронуты")
    }

    @Test("Проверка записи: «Начать» нажимается настоящей мышью не раньше 0,7 с после вопроса и запускает проверку один раз")
    func writeCheckStartButton() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.settings"))
        await stage.settle(300)
        #expect(await stage.click("settings.writeCheck.swapNeighbors"))
        #expect(await eventually { rig.model.pendingWriteCheck == .swapNeighbors })
        await stage.settle(300)
        #expect(await stage.click("settings.writeCheck.start"))  // часы модели ручные: прошло 0 с
        await stage.settle(200)
        await rig.model.waitForActions()
        #expect(rig.model.pendingWriteCheck == .swapNeighbors, "рано: вопрос остался")
        #expect(rig.displays.calls.allSatisfy { if case .checkWrite = $0 { false } else { true } })

        await rig.time.advance(milliseconds: 800)
        #expect(await stage.click("settings.writeCheck.start"))
        #expect(await eventually { rig.displays.calls.contains(.checkWrite(.swapNeighbors)) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { if case .checkWrite = $0 { true } else { false } }.count == 1)
    }

    // MARK: Итог, который нужно дочитать

    @Test("Залипший итог (провал проверки записи): у него есть крестик, нажатие закрывает; у обычного итога крестика нет")
    func stickyBannerHasCloseButton() async throws {
        let rig = ModelRig()
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        rig.model.show(("Проверка записи: экраны не удалось вернуть на место. Расставьте их в «Системных настройках → Мониторы»", .bad), sticky: true)
        await stage.settle(800)  // сообщение выезжает снизу полсекунды: рамка крестика встаёт на место после анимации
        #expect(stage.frames.frame("banner.close") != nil, "у залипшего итога есть крестик")
        #expect(await stage.click("banner.close"))
        #expect(await eventually { rig.model.banner == nil })

        let plain = ModelRig()
        await plain.start()
        let plainStage = HiddenWindow(MainWindow(model: plain.model))
        defer { plainStage.close(); plain.model.stop() }
        await plainStage.settle()
        plain.model.show(("Раскладка сохранена · 4 экрана", .good))
        await plainStage.settle(800)
        #expect(plain.model.banner != nil && plainStage.frames.frame("banner.close") == nil, "у обычного итога крестика нет — он исчезает сам")
    }

    @Test("Настройки: переключатель автовосстановления и шаговик пауз нажимаются настоящей мышью")
    func settingsControls() async throws {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false))
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("sidebar.settings"))
        await stage.settle(300)

        #expect(!rig.model.settings.autoRestore)
        #expect(await stage.click("settings.autoRestore"))
        #expect(await eventually { rig.model.settings.autoRestore })
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) })

        #expect(await stage.click("settings.loginItem"))
        #expect(await eventually { rig.login.setCalls == [true] })

        let stepper = try #require(await stage.frame("settings.tuning.settle"))
        let before = rig.model.settings.tuning.settleSeconds
        stage.click(at: CGPoint(x: stepper.maxX - 14, y: stepper.midY))
        #expect(await eventually { rig.model.settings.tuning.settleSeconds == before + 1 }, "«+» прибавил секунду")
        stage.click(at: CGPoint(x: stepper.minX + 14, y: stepper.midY))
        stage.click(at: CGPoint(x: stepper.minX + 14, y: stepper.midY))
        #expect(await eventually { rig.model.settings.tuning.settleSeconds == before - 1 }, "«−» убавил")

        await stage.settle(300)  // кнопка «Сбросить» включается следом за паузами: даём виду перерисоваться
        #expect(await stage.click("settings.resetTuning"))
        #expect(await eventually { rig.model.settings.tuning == .standard })
    }

    // MARK: «Перезапустить»

    @Test("Полоса «Перезапустить» появляется, когда поверх открытой программы поставили новую сборку, и запускает перезапуск")
    func relaunchBar() async {
        final class Counter: @unchecked Sendable { var value = 0 }
        let rig = ModelRig(installedCheck: { InstalledUpdate(version: "0.1.0 (75)") })
        let relaunches = Counter()
        rig.model.relauncher = {
            relaunches.value += 1
            return false
        }
        await rig.start()
        let stage = HiddenWindow(MainWindow(model: rig.model))
        defer { stage.close(); rig.model.stop() }
        await stage.settle()
        #expect(await stage.click("update.relaunch"))
        #expect(await eventually { relaunches.value == 1 })
    }
}
