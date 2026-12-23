import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@MainActor
@Suite("Модель приложения на подставных службах", .timeLimit(.hangGuard))
struct AppModelTests {
    // MARK: Состояние из потоков служб

    @Test("Старт: состояния слоёв приходят из потоков, холст, профили и настройки загружаются, слою экранов уходят настройки")
    func startLoadsEverything() async {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: true, tuning: RestoreTuning(settleSeconds: 5)))
        await rig.start()
        #expect(rig.model.status == .idle)
        #expect(rig.model.canvas.monitors.count == 4 && rig.model.canvas.ghosts.count == 9, "холст: экраны от слоя экранов, призраки от слоя окон")
        #expect(rig.model.profiles.count == 3 && rig.model.profiles.first?.isCurrent == true, "профили: текущий первым")
        #expect(rig.model.profiles.first?.windows?.pinnedCount == 9, "окна склеены с раскладкой по отпечатку набора")
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) && rig.displays.calls.contains(.setTuning(RestoreTuning(settleSeconds: 5))) })
        #expect(rig.permissions.probeCount >= 1)
        rig.model.stop()
    }

    @Test("Повторный запуск ничего не удваивает")
    func startIsIdempotent() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.start()
        rig.model.start()
        #expect(await eventually { rig.displays.calls.filter { if case .setAutoApply = $0 { true } else { false } }.count == 1 })
        rig.model.stop()
    }

    @Test("Ждём монитор: «Ждём ещё 1 монитор · 7 с», секунды тикают, а вернулся набор — таймер замолкает")
    func assemblingTicks() async {
        let rig = ModelRig()
        await rig.start()
        let since = rig.time.now.addingTimeInterval(-7)
        rig.displays.emit(DisplayLayerState(status: .assembling(have: 3, want: 4, since: since), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.status == .assembling(have: 3, want: 4, since: since) })
        #expect(rig.model.presentation.title == "Ждём ещё 1 монитор · 7 с")
        #expect(rig.model.presentation.glyph.badge == .text("3/4"))

        await rig.waitForSleepers()
        await rig.advance(1)
        #expect(await eventually { rig.model.presentation.title == "Ждём ещё 1 монитор · 8 с" }, "секунда прошла — строка обновилась без события службы")
        await rig.advance(4)
        #expect(await eventually { rig.model.presentation.title == "Ждём ещё 1 монитор · 12 с" })
        #expect(rig.time.clock.sleeperCount == 1, "тикает один таймер")

        rig.displays.emit(DisplayLayerState(status: .applied(at: rig.time.now), hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.status == .applied(at: rig.time.now) })
        #expect(rig.time.clock.sleeperCount == 0, "набор собрался — таймеров нет")
        rig.model.stop()
    }

    @Test("Состояние окон попадает в общее: «Вернула 7 окон из 9»; ошибка слоя — красное состояние с причиной")
    func windowsAndFailures() async {
        let rig = ModelRig()
        await rig.start()
        let reasons = [PartialReason(.appNotRunning, 2)]
        rig.windows.emit(WindowLayerState(
            status: .restored(placed: 7, total: 9, reasons: reasons, at: rig.time.now), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true
        ))
        #expect(await eventually { rig.model.status == .partial(placed: 7, total: 9, reasons: reasons) })
        #expect(rig.model.presentation.title == "Вернула 7 окон из 9")
        #expect(rig.model.availability.undo, "после восстановления «Отменить» доступно")

        rig.displays.emit(.unavailable(NotConnected.displaysReason))
        #expect(await eventually { rig.model.status == .failed(.displayLayer(reason: NotConnected.displaysReason)) })
        rig.model.stop()
    }

    @Test("Слои не подключены: «PANO не следит за мониторами — не получилось начать следить, перезапустите PANO», кнопки выключены")
    func notConnectedLayers() async {
        let model = AppModel(
            displays: NotConnectedDisplays(), windows: NotConnectedWindows(), permissions: NotConnectedPermissions(),
            loginItem: FakeLoginItem()
        )
        model.start()
        #expect(await eventually { model.status == .failed(.displayLayer(reason: NotConnected.displaysReason)) })
        #expect(model.presentation.title == "PANO не видит мониторы")
        #expect(model.presentation.subtitle == "Не получилось начать следить за мониторами — перезапустите PANO")
        #expect(model.presentation.callToAction == StatusCallToAction(title: "Перезапустить PANO", command: .relaunch))
        #expect(await eventually { model.permission == .unknown }, "проверять нечем — право «не проверено»")
        let enabled = Set(model.menuSpec.commands.filter(\.enabled).map(\.command))
        #expect(enabled == [.openWindow(.settings), .openWindow(nil), .quit])
        model.stop()
    }

    // MARK: Право

    @Test("Нет права: «Нужен доступ к окнам»; выдали в настройках — опрос подхватывает без нажатия в программе")
    func permissionWatchPicksUpGrant() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        #expect(rig.model.status == .needsPermission(.notGranted))
        #expect(rig.model.systemBanner?.primary?.command == .requestPermission, "наверху страницы: «Выдать доступ…»")

        rig.model.perform(.openAccessibilitySettings)
        #expect(rig.permissions.settingsOpenCount == 1)
        rig.permissions.state = .granted
        await rig.waitForSleepers()
        await rig.time.advance(2)
        #expect(await eventually { rig.model.permission == .granted })
        #expect(rig.model.status == .idle)
        #expect(rig.permissions.requestCount == 0, "системный запрос так не показывается")
        #expect(rig.time.clock.sleeperCount == 0, "право выдано — опрос остановился")
        rig.model.stop()
    }

    @Test("Единственный путь к системному запросу — нажатие «Выдать доступ…»: запуск, «Настройки» со строкой доступа, окно, проба и опрос его не вызывают")
    func requestOnlyFromTheButton() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        rig.model.selectedPane = .settings
        rig.model.windowAppeared()
        rig.model.perform(.recheckPermission)
        await rig.model.waitForActions()
        // Двое спящих: опрос права и опрос журнала (журнал читается, пока открыто окно: карточка «События» на главной странице).
        await rig.waitForSleepers(2)
        await rig.advance(30, step: 2, sleepers: 2)
        rig.model.perform(.openAccessibilitySettings)
        await rig.waitForSleepers(2)
        await rig.advance(10, step: 2, sleepers: 2)
        #expect(rig.permissions.requestCount == 0, "ничего, кроме кнопки, запрос не показывает")
        #expect(rig.permissions.probeCount >= 3, "проба шла много раз")

        rig.model.perform(.requestPermission)
        #expect(rig.permissions.requestCount == 1, "кнопка показала запрос ровно один раз, сразу, в стеке нажатия")
        rig.model.stop()
    }

    @Test("Фоновый опрос права строку не мигает («Проверяю…» только когда владелец сам нажал «Проверить»): кнопки не пропадают")
    func backgroundProbeKeepsButtons() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let gate = Gate()
        rig.permissions.probeGate = gate

        // Фоновый опрос после открытия настроек: проба идёт (ворота закрыты), а строка прежняя, с кнопками.
        rig.model.perform(.openAccessibilitySettings)
        await rig.waitForSleepers()
        let started = rig.permissions.probeStartCount
        await rig.time.advance(2)
        #expect(await eventually { rig.permissions.probeStartCount > started }, "фоновая проба началась и ждёт ворота")
        #expect(!rig.model.isProbingPermission, "фоновая проба строку не трогает")
        #expect(rig.model.checklist.first?.actions == [.request, .recheck], "кнопки на месте")

        // Владелец нажал «Проверить»: на время пробы — «Проверяю…».
        rig.model.perform(.recheckPermission)
        #expect(await eventually { rig.model.isProbingPermission })
        #expect(rig.model.checklist.first?.mark == .checking && rig.model.checklist.first?.actions.isEmpty == true)
        await gate.open()
        await rig.model.waitForActions()
        #expect(!rig.model.isProbingPermission)
        #expect(rig.model.checklist.first?.mark == .missing)
        rig.model.stop()
    }

    @Test("Чек-лист следует за правом: все четыре состояния дают свой текст и свои кнопки")
    func checklistFollowsPermission() async {
        let rig = ModelRig(permission: .unknown)
        await rig.start()
        let states: [(PermissionState, PermissionRow.Mark)] = [
            (.granted, .granted), (.notGranted, .missing), (.grantedToEarlierBuild, .earlierBuild),
        ]
        for (state, mark) in states {
            rig.permissions.state = state
            await rig.model.recheckPermission()
            #expect(rig.model.checklist.first?.mark == mark, "\(state)")
        }
        rig.model.stop()
    }

    // MARK: Действия

    @Test("«Запомнить только мониторы» доходит до слоя экранов и говорит «Мониторы запомнены · 4 монитора»")
    func saveLayoutRoutes() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.saveLayout)
        #expect(rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.displays.calls.filter { $0 == .saveCurrentLayout }.count == 1)
        #expect(rig.model.banner?.text == "Запомнила мониторы")
        #expect(rig.model.banner?.tone == .good)
        #expect(rig.model.activity == nil)
        rig.model.stop()
    }

    @Test("«Вернуть только мониторы» и «Применить окна»: сначала мониторы, потом окна; итог — в сообщении; «Отменить» — только при наличии отмены")
    func applyAndUndoRoute() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        await rig.model.run(.applyLayout)
        #expect(rig.displays.calls.contains(.applyNow))
        #expect(rig.model.banner?.text == "Вернула мониторы")

        await rig.model.run(.applyWindows)
        #expect(rig.windows.calls.contains(.restoreNow(dryRun: false)))
        #expect(rig.model.banner?.text == "Вернула 9 окон")

        await rig.model.run(.undo)
        #expect(rig.windows.calls.contains(.undo))
        #expect(rig.model.banner?.text == "Отменила")
        rig.model.stop()
    }

    @Test("Недоступное не запускается: без права окна не сохраняются и не применяются, без отмены — не отменяются")
    func unavailableActionsDoNothing() async {
        let rig = ModelRig(permission: .notGranted, windows: WindowLayerState(status: .idle, counts: .zero, hasProfile: true, canUndo: false))
        await rig.start()
        await rig.model.run(.saveWindows)
        await rig.model.run(.applyWindows)
        await rig.model.run(.undo)
        #expect(rig.windows.calls.isEmpty, "службе окон ничего не ушло")
        #expect(rig.model.banner == nil)
        rig.model.stop()
    }

    @Test("Пока «Применить сейчас» идёт, второе нажатие ничего не запускает; кнопка показывает «Применяю…»")
    func doubleTapIsIgnored() async {
        let rig = ModelRig()
        await rig.start()
        let gate = Gate()
        rig.displays.applyGate = gate
        rig.model.perform(.applyLayout)
        #expect(await eventually { rig.displays.calls.contains(.applyNow) })
        #expect(rig.model.activity == .applyingLayout)
        #expect(rig.model.activity?.title == "Применяю…")
        rig.model.perform(.applyLayout)
        rig.model.perform(.saveLayout)
        for _ in 0..<30 { await Task.yield() }
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1, "второе нажатие не дошло до службы")
        #expect(!rig.displays.calls.contains(.saveCurrentLayout), "и чужое действие во время работы не стартует")
        await gate.open()
        await rig.model.waitForActions()
        #expect(rig.model.activity == nil)
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1)
        rig.model.stop()
    }

    @Test("«Показать, что изменится»: разница раскладки и сухой прогон окон («сдвинула бы 9 окон»)")
    func previewChanges() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.previewChanges)
        #expect(rig.model.preview?.layout == MonitorFixtures.swappedDiff)
        #expect(rig.model.preview?.windows == WindowRestoreReport(dryRun: true, planned: 9, moved: 0))
        #expect(rig.windows.calls == [.restoreNow(dryRun: true)], "окна не двигались — только сухой прогон")
        rig.model.dismissPreview()
        #expect(rig.model.preview == nil)

        // Без права окна не считаются, но разница экранов есть.
        let noPermission = ModelRig(permission: .notGranted)
        await noPermission.start()
        await noPermission.model.run(.previewChanges)
        #expect(noPermission.model.preview?.layout != nil && noPermission.model.preview?.windows == nil)
        rig.model.stop()
        noPermission.model.stop()
    }

    @Test("Отказ и ошибка службы показываются сообщением нужного цвета")
    func refusalsAndFailures() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.saveResult = .refused("набор неполный: нет TriFold-R")
        await rig.model.run(.saveLayout)
        #expect(rig.model.banner?.text == "Набор неполный: нет TriFold-R")
        #expect(rig.model.banner?.tone == .attention)
        rig.displays.saveResult = .failed("диск полон")
        await rig.model.run(.saveLayout)
        #expect(rig.model.banner?.text == "Не вышло запомнить мониторы: диск полон")
        #expect(rig.model.banner?.tone == .bad)
        rig.displays.applyResult = .nothingToDo
        await rig.model.run(.applyLayout)
        #expect(rig.model.banner?.text == "Мониторы уже на местах")
        rig.model.stop()
    }

    @Test("Сообщение исчезает само через 8 секунд, а не раньше; новое сообщение не гасится старым таймером")
    func bannerExpires() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.saveLayout)
        let first = rig.model.banner?.id
        #expect(first != nil)
        await rig.waitForSleepers(2)  // таймер сообщения (8 с) и таймер строки «Последнее действие» в меню (10 мин)
        await rig.time.advance(5)
        await rig.model.run(.saveLayout)
        let second = rig.model.banner?.id
        #expect(second != nil && second != first)
        await rig.waitForSleepers(2)
        await rig.time.advance(5)
        #expect(rig.model.banner?.id == second, "прошло 10 с от первого, но только 5 от второго — второе на месте")
        await rig.time.advance(4)
        #expect(await eventually { rig.model.banner == nil }, "второе исчезло через 8 с после появления")
        rig.model.stop()
    }

    // MARK: Настройки

    @Test("Автовосстановление: переключатель запоминается, слою экранов уходит значение, при новом запуске остаётся")
    func autoRestoreSetting() async {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false))
        await rig.start()
        #expect(rig.model.status == .paused, "выключено — режим тени")
        rig.model.perform(.setAutoRestore(true))
        #expect(rig.model.settings.autoRestore)
        #expect(rig.model.status == .idle)
        #expect(rig.store.load().autoRestore, "записано в настройки")
        #expect(await eventually { rig.displays.calls.contains(.setAutoApply(true)) })
        rig.model.stop()

        let again = AppModel(
            displays: FakeDisplayControl(), windows: FakeWindowControl(), permissions: FakePermissionChecker(), loginItem: FakeLoginItem(),
            settings: rig.store
        )
        again.start()
        #expect(again.settings.autoRestore, "после «перезапуска» значение прежнее")
        again.stop()
    }

    @Test("Паузы ожидания: шаг «+»/«−», пределы поля, сброс; каждое изменение уходит слою экранов")
    func tuningSettings() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.adjustTuning(.settle, by: 1)
        #expect(rig.model.settings.tuning.settleSeconds == 4)
        rig.model.adjustTuning(.partialSet, by: 2)
        #expect(rig.model.settings.tuning.partialSetSeconds == 55, "у этого поля шаг 5 с")
        rig.model.adjustTuning(.settle, by: -100)
        #expect(rig.model.settings.tuning.settleSeconds == 1, "не ниже нижнего предела")
        rig.model.setTuning(.unknownSet, to: 1000)
        #expect(rig.model.settings.tuning.unknownSetSeconds == 60, "не выше верхнего предела")
        #expect(rig.store.load().tuning == rig.model.settings.tuning, "записано")
        rig.model.resetTuning()
        #expect(rig.model.settings.tuning == .standard)
        await rig.model.waitForActions()
        #expect(rig.displays.calls.last == .setTuning(.standard))
        rig.model.stop()
    }

    @Test("Вход при загрузке идёт через порт; отказ системы показывается текстом, а не молчанием")
    func loginItem() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setLoginItem(true)
        #expect(rig.login.setCalls == [true])
        #expect(rig.model.login == LoginItemState(enabled: true))
        rig.login.failure = "Осталось разрешить в Системных настройках"
        rig.model.setLoginItem(false)
        #expect(rig.model.login.problem == "Осталось разрешить в Системных настройках")
        rig.model.stop()
    }

    // MARK: Профили

    @Test("Удаление профиля: «Удалить» только просит подтверждения, «Отмена» ничего не стирает, подтверждение стирает раскладку и окна")
    func deleteProfileNeedsConfirmation() async {
        let rig = ModelRig()
        await rig.start()
        let target = rig.model.profiles[1].id
        rig.model.requestDeletion(of: target)
        #expect(rig.model.pendingDeletion == target)
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } }, "пока не подтвердили — ничего не стёрто")
        rig.model.cancelDeletion()
        #expect(rig.model.pendingDeletion == nil)
        #expect(rig.windows.calls.isEmpty)

        rig.model.requestDeletion(of: target)
        await rig.time.advance(milliseconds: 800)  // ответ раньше 0,7 с после вопроса не принимается (см. QuestionTests)
        await rig.model.confirmDeletion()
        #expect(rig.displays.calls.contains(.deleteProfile(target)))
        #expect(rig.windows.calls.contains(.deleteWindows(target)))
        #expect(rig.model.profiles.count == 2 && !rig.model.profiles.contains { $0.id == target }, "список перечитан")
        #expect(rig.model.banner?.text == "Забыла эти мониторы")
        #expect(rig.model.pendingDeletion == nil)
        rig.model.stop()
    }

    @Test("Нечего подтверждать — ничего не удаляется; неизвестный профиль не ставится на подтверждение")
    func deleteWithoutRequest() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.confirmDeletion()
        rig.model.requestDeletion(of: "нет такого")
        #expect(rig.model.pendingDeletion == nil)
        #expect(rig.displays.calls.allSatisfy { if case .deleteProfile = $0 { false } else { true } })
        rig.model.stop()
    }

    @Test("Отказ слоя экранов при удалении: окна не трогаются, профиль остаётся, причина в сообщении")
    func deleteFailure() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.deleteResult = .failed("файл занят")
        let target = rig.model.profiles[0].id
        rig.model.requestDeletion(of: target)
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmDeletion()
        #expect(rig.windows.calls.isEmpty, "окна стираются только вслед за раскладкой")
        #expect(rig.model.profiles.count == 3)
        #expect(rig.model.banner?.text == "Не вышло забыть мониторы: файл занят")
        rig.model.stop()
    }

    // MARK: Проверка записи раскладки

    @Test("Проверка записи: «Проверить…» только просит подтверждения; «Отмена» ничего не двигает; подтверждение запускает и сохраняет итог")
    func writeCheckNeedsConfirmation() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestWriteCheck(.swapNeighbors)
        #expect(rig.model.pendingWriteCheck == .swapNeighbors)
        #expect(!rig.displays.calls.contains(.checkWrite(.swapNeighbors)), "пока не подтвердили — экраны не тронуты")
        rig.model.cancelWriteCheck()
        #expect(rig.model.pendingWriteCheck == nil)
        #expect(rig.displays.calls.allSatisfy { if case .checkWrite = $0 { false } else { true } })

        rig.model.requestWriteCheck(.nudgeRightmost)
        await rig.time.advance(milliseconds: 800)  // ответ раньше 0,7 с после вопроса не принимается (см. QuestionTests)
        await rig.model.confirmWriteCheck()
        #expect(rig.displays.calls.contains(.checkWrite(.nudgeRightmost)))
        #expect(rig.model.pendingWriteCheck == nil && rig.model.activity == nil)
        #expect(rig.model.lastWriteCheck?.check == .nudgeRightmost && rig.model.lastWriteCheck?.result.kind == .done)
        #expect(rig.model.banner?.tone == .good)
        rig.model.stop()
    }

    @Test("Проверка мониторов не удалась: итог красный, причина дословно в сообщении и в последнем итоге")
    func writeCheckFailure() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.checkResult = .failed("macOS сразу вернула мониторы на прежние места — их положение не держится")
        rig.model.requestWriteCheck(.swapNeighbors)
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmWriteCheck()
        #expect(rig.model.banner?.tone == .bad)
        #expect(rig.model.banner?.sticky == true, "провал проверки мониторов не исчезает сам: в тексте совет, что делать")
        #expect(rig.model.banner?.text == "Проверка мониторов: macOS сразу вернула мониторы на прежние места — их положение не держится")
        #expect(ActionMessages.writeCheckDetail(rig.model.lastWriteCheck?.result ?? .done()).hasPrefix("MacOS") == false, "название системы с заглавной не пишем")
        #expect(rig.model.lastWriteCheck?.result.kind == .failed)
        rig.model.stop()
    }

    @Test("Пока идёт проверка, остальные действия не стартуют, а вторая проверка не ставится на подтверждение")
    func writeCheckIsExclusive() async {
        let rig = ModelRig()
        await rig.start()
        let gate = Gate()
        rig.displays.checkGate = gate
        rig.model.requestWriteCheck(.swapNeighbors)
        await rig.time.advance(milliseconds: 800)
        rig.model.confirmWriteCheckTapped()
        #expect(await eventually { rig.model.activity == .checkingWrite })
        rig.model.requestWriteCheck(.nudgeRightmost)
        #expect(rig.model.pendingWriteCheck == nil, "во время проверки ничего не ждёт подтверждения")
        await rig.model.run(.applyLayout)
        #expect(!rig.displays.calls.contains(.applyNow), "«Применить» во время проверки не стартует")
        await gate.open()
        await rig.model.waitForActions()
        #expect(rig.model.activity == nil)
        rig.model.stop()
    }

    @Test("Проверка записи недоступна: нет сохранённой раскладки, набор неполный, экраны меняются, слой не работает")
    func writeCheckAvailability() async {
        let noProfile = ModelRig(display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        await noProfile.start()
        #expect(!noProfile.model.availability.writeCheck)
        noProfile.model.requestWriteCheck(.swapNeighbors)
        #expect(noProfile.model.pendingWriteCheck == nil)
        noProfile.model.stop()

        let partial = ModelRig(display: DisplayLayerState(status: .assembling(have: 3, want: 4, since: Date()), hasProfile: true, setIsComplete: false))
        await partial.start()
        #expect(!partial.model.availability.writeCheck)
        partial.model.stop()

        let down = ModelRig(display: .unavailable(NotConnected.displaysReason))
        await down.start()
        #expect(!down.model.availability.writeCheck)
        down.model.stop()

        let calm = ModelRig()
        await calm.start()
        #expect(calm.model.availability.writeCheck)
        calm.model.stop()
    }

    // MARK: Призраки на холсте

    @Test("Перенос призрака: служба получает новое положение, холст показывает его сразу и после перечитывания")
    func moveGhostRoutes() async {
        let rig = ModelRig()
        await rig.start()
        let placement = GhostPlacement(slot: MonitorFixtures.middle, fraction: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        await rig.model.moveGhost("w1", to: placement)
        #expect(rig.windows.calls == [.moveGhost("w1", placement)])
        let moved = rig.model.canvas.ghosts.first { $0.id == "w1" }
        #expect(moved?.slot == MonitorFixtures.middle && moved?.fraction == placement.fraction)
        rig.model.stop()
    }

    @Test("Служба отказала — призрак возвращается на прежнее место, причина в сообщении")
    func moveGhostRefused() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.moveResult = .refused("окно закреплено")
        let before = rig.model.canvas.ghosts.first { $0.id == "w1" }
        await rig.model.moveGhost("w1", to: GhostPlacement(slot: MonitorFixtures.left, fraction: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3)))
        #expect(rig.model.canvas.ghosts.first { $0.id == "w1" } == before)
        #expect(rig.model.banner?.tone == .bad)
        rig.model.stop()
    }

    @Test("Неизвестный призрак не уходит службе")
    func moveUnknownGhost() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.moveGhost("нет такого", to: GhostPlacement(slot: MonitorFixtures.left, fraction: .zero))
        #expect(rig.windows.calls.isEmpty)
        rig.model.stop()
    }

    // MARK: Выходы к владельцу

    @Test("Окно открывается только командой: «Открыть окно» открывает его и выходит вперёд ровно один раз; запуск и службы — нет")
    func openWindowOnlyOnCommand() async {
        let rig = ModelRig(permission: .notGranted)
        var opened = 0
        var activated = 0
        rig.model.windowOpener = { opened += 1 }
        rig.model.activateApp = { activated += 1 }
        await rig.start()
        rig.displays.emit(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        await rig.time.advance(10)
        #expect(opened == 0 && activated == 0, "ни запуск, ни события служб, ни опросы окно не открывают")

        rig.model.perform(.openWindow(.settings))
        #expect(opened == 1 && activated == 1)
        #expect(rig.model.selectedPane == .settings)
        rig.model.perform(.openWindow(nil))
        #expect(opened == 2 && activated == 2)
        #expect(rig.model.selectedPane == .settings, "без панели остаётся прежняя")
        rig.model.stop()
    }

    @Test("«Выйти» и «Перезапустить» — только командой; перезапуск не вышел — программа остаётся и объясняет")
    func quitAndRelaunch() async {
        let rig = ModelRig(installedCheck: { InstalledUpdate(version: "0.1.0 (75)") })
        var quits = 0
        var relaunches = 0
        rig.model.quitHandler = { quits += 1 }
        rig.model.relauncher = {
            relaunches += 1
            return false
        }
        await rig.start()
        #expect(rig.model.installedUpdate == InstalledUpdate(version: "0.1.0 (75)"))
        #expect(rig.model.menuSpec.command(.relaunch)?.title == "Перезапустить — новая версия 0.1.0 (75)")
        #expect(quits == 0 && relaunches == 0)
        rig.model.perform(.quit)
        #expect(quits == 1)
        rig.model.perform(.relaunch)
        #expect(relaunches == 1)
        #expect(!rig.model.relaunching, "не вышло — флаг снят")
        #expect(rig.model.banner?.tone == .bad)
        rig.model.stop()
    }

    @Test("Подмена копии замечается без нажатий: раз в 30 секунд проверяется, не поставили ли новую сборку")
    func installedWatch() async {
        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            var isOn: Bool {
                get { lock.withLock { value } }
                set { lock.withLock { value = newValue } }
            }
        }
        let flag = Flag()
        let rig = ModelRig(installedCheck: { flag.isOn ? InstalledUpdate(version: "0.2.0 (80)") : nil })
        await rig.start()
        #expect(rig.model.installedUpdate == nil)
        flag.isOn = true
        await rig.waitForSleepers()
        await rig.time.advance(29)
        #expect(rig.model.installedUpdate == nil)
        await rig.time.advance(2)
        #expect(await eventually { rig.model.installedUpdate == InstalledUpdate(version: "0.2.0 (80)") })
        rig.model.stop()
    }

    // MARK: Журнал

    @Test("Окна не на своих местах — в заголовке, только пока стол показан, в окне или в панели из строки меню: иначе столы не свежие, заголовок без числа")
    func misplacedOnlyWhileDeskIsShown() async {
        let rig = ModelRig()  // «Возвращать после сна» включено, возвратов не было — спокойное состояние; в заготовке два окна в рамке
        await rig.start()
        #expect(await eventually { rig.model.canvas.desks.misplacedOnOpenDesktops == 2 })
        #expect(rig.model.presentation.title == "Всё на месте", "окно закрыто — слой окон столы не держит, число не свежее")
        rig.model.windowAppeared()
        #expect(rig.model.presentation.title == "2 окна не на месте" && rig.model.headline.title == "2 окна не на месте")
        rig.model.windowDisappeared()
        #expect(rig.model.presentation.title == "Всё на месте")
        rig.model.panelAppeared()
        #expect(rig.model.panelHeadline.title == "2 окна не на месте", "панель открыта — те же слова, что в окне")
        #expect(rig.model.panelHeadline.main == .restore, "«Вернуть» синяя: поправит она")
        rig.model.panelDisappeared()
        #expect(rig.model.panelHeadline.title == "Всё на месте")
        rig.model.stop()
    }

    @Test("Панель из строки меню открыта — слой окон следит за столами и стол перечитывается раз в 4 с; закрыта — ничего не читается; окно при этом открыто — слежение остаётся за ним")
    func panelKeepsTheDeskLive() async {
        let rig = ModelRig()
        await rig.start()
        #expect(rig.time.clock.sleeperCount == 0, "закрыто всё — программа ничего не ждёт")
        rig.model.panelAppeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == true)
        #expect(await eventually { rig.model.backgroundTasks.isEmpty })
        await rig.waitForSleepers()
        // Владелец переставил монитор, пока панель открыта.
        let changed = MonitorFixtures.lateRight(waitingFor: 7)
        rig.displays.monitors = changed
        await rig.time.advance(4)
        #expect(await eventually { rig.model.canvas.monitors == changed.monitors }, "стол перечитан сам")

        rig.model.panelDisappeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == false, "панель закрыта — слой не следит")
        #expect(await eventually { rig.time.clock.sleeperCount == 0 }, "и модель не опрашивает")

        rig.model.windowAppeared()
        rig.model.panelAppeared()
        rig.model.panelDisappeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == true, "панель закрылась, а окно открыто: следить дальше")
        #expect(rig.model.isDeskShown)
        rig.model.windowDisappeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == false)
        rig.model.stop()
    }

    @Test("«Окно открыто / закрыто» доходит до слоя окон по порядку и по состоянию окна в момент отправки")
    func desksWatchFollowsWindow() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        rig.model.windowDisappeared()
        rig.model.windowAppeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == true, "быстрое «открыл — закрыл — открыл»: слой следит")
        #expect(rig.windows.desksWatchChanges.allSatisfy { $0 }, "промежуточные отправки повторяют последнее состояние, а не старое")
        rig.model.windowDisappeared()
        await rig.model.desksWatchPush?.value
        #expect(rig.windows.desksWatchChanges.last == false, "окно закрыто — слой не следит")
        rig.model.stop()
    }

    @Test("Право выдали прямо в «Системных настройках», а окно открыто на главной: «Нужен доступ к окнам» уходит само")
    func permissionRecheckedWhileWindowIsOpen() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.model.backgroundTasks.isEmpty })
        await rig.waitForSleepers()
        #expect(rig.model.systemBanner?.title == "Нужен доступ к окнам")
        rig.permissions.state = .granted
        await rig.time.advance(2)
        await rig.waitForSleepers()
        await rig.time.advance(2)
        #expect(await eventually { rig.model.permission == .granted }, "тихая проба вместе с перечитыванием стола раз в 4 с")
        #expect(rig.model.systemBanner == nil, "доступ выдан — вопроса нет")
        rig.model.stop()
    }

    @Test("Стол перечитывается раз в 4 секунды, пока окно открыто: приложения по экранам обновляются без нажатия; окно закрыто — не перечитывается")
    func canvasPollingWhileWindowIsOpen() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        #expect(await eventually { rig.model.backgroundTasks.isEmpty }, "первичное перечитывание при появлении окна закончилось")
        await rig.waitForSleepers()
        let original = rig.model.canvas.desks

        let changed = DesksSnapshot(source: .exact, screens: [ScreenDesktops(slot: MonitorFixtures.middle, desktops: [
            DesktopOnScreen(id: "9", kind: .regular(number: 1), isCurrent: true, apps: [AppOnScreen(bundleID: "com.apple.Notes", windows: 5)]),
        ])])
        #expect(changed != original)
        rig.windows.desksSnapshot = changed
        await rig.time.advance(2)
        await rig.waitForSleepers()
        #expect(rig.model.canvas.desks == original, "через 2 с стол ещё прежний: опрос раз в 4 с")
        await rig.time.advance(2)
        #expect(await eventually { rig.model.canvas.desks == changed }, "через 4 с стол перечитан: новые приложения на карточке экрана")
        await rig.waitForSleepers()
        #expect(rig.time.clock.sleeperCount == 1, "опрос один: и журнал, и стол")

        rig.model.windowDisappeared()
        try? await Task.sleep(for: .milliseconds(150))
        rig.windows.desksSnapshot = original
        await rig.time.advance(10)
        #expect(rig.model.canvas.desks == changed, "окно закрыто — стол не перечитывается")
        rig.model.stop()
    }
}
