import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Мелочи модели: итог проверки записи, «залипающий» итог провала, «сейчас» модели, устаревшее «Что изменится», открытие окна без
// открывателя, фоновые задачи окна и панели.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Мелочи модели: итог проверки записи, залипающий итог, часы, «Что изменится», задачи", .timeLimit(.minutes(1)))
struct HousekeepingTests {
    /// Спросить и подтвердить проверку записи, как владелец: вопрос, пауза больше 0,7 с, «Начать».
    func runWriteCheck(_ rig: ModelRig, _ check: WriteCheck = .swapNeighbors) async {
        rig.model.requestWriteCheck(check)
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmWriteCheck()
    }

    // MARK: Итог проверки записи

    @Test("Итог на панели — только «работает» или «не удалось»: отказ («нужны две панели») прежний зелёный итог не вытесняет")
    func refusalDoesNotReplaceLastWriteCheck() async {
        let rig = ModelRig()
        await rig.start()
        await runWriteCheck(rig, .swapNeighbors)
        let done = rig.model.lastWriteCheck
        #expect(done?.result.kind == .done && done?.check == .swapNeighbors)

        rig.displays.checkResult = .refused("нужны две внешние панели одного размера")
        await runWriteCheck(rig, .nudgeRightmost)
        #expect(rig.model.lastWriteCheck == done, "отказ — не итог проверки: прежний остаётся")
        #expect(rig.model.banner?.text == "Нужны две внешние панели одного размера" && rig.model.banner?.tone == .attention, "но сказано в сообщении")
        #expect(rig.model.banner?.sticky == false, "отказ — не провал: исчезает сам")

        rig.displays.checkResult = ActionResult(.nothingToDo)
        await runWriteCheck(rig, .nudgeRightmost)
        #expect(rig.model.lastWriteCheck == done, "«проверять нечего» тоже не итог")

        rig.displays.checkResult = .failed("macOS сразу вернула мониторы на прежние места — их положение не держится")
        await runWriteCheck(rig, .swapNeighbors)
        #expect(rig.model.lastWriteCheck?.result.kind == .failed, "провал записывается")
        rig.model.stop()
    }

    @Test("Первая проверка отказала — итога на панели нет вовсе (а не красная строка про отказ)")
    func firstRefusalLeavesNoRecord() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.checkResult = .refused("нужны две панели одного размера")
        await runWriteCheck(rig)
        #expect(rig.model.lastWriteCheck == nil)
        rig.model.stop()
    }

    // MARK: Залипающий итог

    @Test("Провал проверки мониторов висит, пока владелец не закроет: за минуту не исчезает, 8-секундного таймера у него нет, строка в меню остаётся")
    func stickyBanner() async {
        let rig = ModelRig()
        await rig.start()
        // Мониторы не вернулись — два предложения: что случилось и что делать; приставка «Проверка мониторов:» лишняя — о проверке уже сказано.
        let text = "мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова"
        let shown = "Мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова"
        rig.displays.checkResult = .failed(text)
        await runWriteCheck(rig)
        #expect(rig.model.banner?.sticky == true && rig.model.banner?.tone == .bad)
        #expect(rig.model.banner?.text == shown)
        await rig.waitForSleepers(1)  // только таймер строки в меню: 8-секундного таймера у залипшего сообщения нет
        await rig.time.advance(60)
        #expect(rig.model.banner != nil, "через минуту на месте")
        rig.model.dismissBanner()
        #expect(rig.model.banner == nil)
        #expect(rig.model.lastAction?.text == shown, "строка в меню остаётся")
        rig.model.stop()
    }

    @Test("Провал проверки без слова «проверка» в причине — с приставкой «Проверка мониторов:», чтобы в меню было видно, о чём речь")
    func failurePrefix() {
        let failed = ActionMessages.writeCheck(.failed("macOS сразу вернула мониторы на прежние места — их положение не держится"))
        #expect(failed == ("Проверка мониторов: macOS сразу вернула мониторы на прежние места — их положение не держится", .bad))
        #expect(ActionMessages.writeCheck(.failed("диск полон")).text == "Проверка мониторов: диск полон")
        #expect(ActionMessages.writeCheck(.done()).text == "Мониторы держат положение")
        #expect(ActionMessages.writeCheckDetail(.failed("диск полон")) == "Диск полон", "на панели рядом с «Последняя проверка» — без приставки")
    }

    @Test("Обычный итог по-прежнему исчезает за 8 секунд; следующее сообщение заменяет залипшее")
    func ordinaryBannerStillExpires() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.checkResult = .failed("диск полон")
        await runWriteCheck(rig)
        #expect(rig.model.banner?.sticky == true)
        await rig.model.run(.saveLayout)
        #expect(rig.model.banner?.sticky == false && rig.model.banner?.text == "Запомнила мониторы", "новое сообщение заменило залипшее")
        await rig.waitForSleepers(2)
        await rig.time.advance(9)
        #expect(await eventually { rig.model.banner == nil })
        rig.model.stop()
    }

    // MARK: «Сейчас» модели

    @Test("«Сейчас» модели обновляется при появлении окна и при смене панели, а не только событиями слоёв")
    func clockRefreshesWithWindow() async {
        let rig = ModelRig()
        await rig.start()
        await rig.time.advance(3 * 3600)
        #expect(rig.model.now != rig.time.now, "тихий день: событий нет — «сейчас» отстало")
        rig.model.windowAppeared()
        #expect(rig.model.now == rig.time.now, "окно появилось — «сейчас» свежее")
        await rig.time.advance(3600)
        #expect(rig.model.now != rig.time.now)
        rig.model.selectedPane = .settings
        #expect(rig.model.now == rig.time.now, "панель сменилась — «сейчас» свежее")
        rig.model.stop()
    }

    // MARK: «Что изменится»

    @Test("«Что изменится» убирается, когда после него что-то сохранили, применили, отменили или удалили")
    func previewDropsAfterActions() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        func showPreview(_ label: String) async {
            await rig.model.run(.previewChanges)
            #expect(rig.model.preview != nil, "\(label): карточка есть")
        }
        await showPreview("перед сохранением раскладки")
        await rig.model.run(.saveLayout)
        #expect(rig.model.preview == nil, "сохранили раскладку")
        await showPreview("перед сохранением окон")
        await rig.model.run(.saveWindows)
        #expect(rig.model.preview == nil, "сохранили окна")
        await showPreview("перед отменой")
        await rig.model.run(.undo)
        #expect(rig.model.preview == nil, "отменили")
        await showPreview("перед применением раскладки")
        await rig.model.run(.applyLayout)
        #expect(rig.model.preview == nil, "применили раскладку")
        await showPreview("перед применением окон")
        await rig.model.run(.applyWindows)
        #expect(rig.model.preview == nil, "применили окна")
        await showPreview("перед удалением")
        rig.model.requestDeletion(of: rig.model.profiles[1].id)
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmDeletion()
        #expect(rig.model.preview == nil, "удалили профиль")
        rig.model.stop()
    }

    @Test("Если действие отказало, ничего не изменилось и «Что изменится» остаётся")
    func previewStaysWhenActionRefused() async {
        let rig = ModelRig(windows: WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true))
        await rig.start()
        await rig.model.run(.previewChanges)
        rig.displays.saveResult = .refused("имя одного из экранов ещё не пришло от системы")
        await rig.model.run(.saveLayout)
        rig.windows.saveResult = .refused("нет окон, которые можно записать")
        await rig.model.run(.saveWindows)
        rig.windows.undoResult = .refused("возврат окон ещё идёт")
        await rig.model.run(.undo)
        rig.displays.applyResult = .refused("набор неполный")
        await rig.model.run(.applyLayout)
        #expect(rig.model.preview != nil, "четыре отказа подряд карточку не тронули")
        rig.model.stop()
    }

    @Test("Сменился набор экранов — «Что изменится» убирается; тот же набор при другом состоянии слоя — остаётся")
    func previewDropsWhenScreenSetChanges() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.previewChanges)
        #expect(rig.model.preview?.screens == Set([MonitorFixtures.left, MonitorFixtures.middle, MonitorFixtures.laptop, MonitorFixtures.right]))

        // Тот же набор, слой экранов перешёл в другое состояние: карточка остаётся.
        rig.displays.emit(DisplayLayerState(status: .settling(since: rig.time.now), hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.displayState.status == .settling(since: rig.time.now) })
        await rig.model.reloadTask?.value
        #expect(rig.model.preview != nil, "набор экранов прежний")

        // Правая панель пропала: набор другой.
        rig.displays.monitors = MonitorFixtures.missingRight
        rig.displays.emit(DisplayLayerState(status: .assembling(have: 3, want: 4, since: rig.time.now), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.canvas.monitors.contains { $0.isGhost } })
        #expect(await eventually { rig.model.preview == nil }, "набор сменился — прежняя разница устарела")
        rig.model.stop()
    }

    // MARK: Открытие окна

    @Test("Без открывателя окна команда «Открыть окно» ничего не делает: программа не выходит вперёд без окна и панель не переключается")
    func openWindowWithoutOpenerDoesNothing() {
        let rig = ModelRig()
        var activated = 0
        var opened = 0
        rig.model.activateApp = { activated += 1 }
        rig.model.perform(.openWindow(.settings))
        rig.model.perform(.openWindow(nil))
        #expect(activated == 0 && opened == 0 && rig.model.selectedPane == .now)

        rig.model.windowOpener = { opened += 1 }
        rig.model.perform(.openWindow(.settings))
        #expect(opened == 1 && activated == 1 && rig.model.selectedPane == .settings, "с открывателем — как раньше")
    }

    // MARK: Фоновые задачи

    @Test("Фоновое перечитывание окна и панели хранится и отменяется при остановке")
    func backgroundTasksAreCancelledOnStop() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let gate = Gate()
        rig.permissions.probeGate = gate  // проба права зависнет: фоновая задача остаётся в работе
        rig.model.windowAppeared()
        #expect(await eventually { rig.permissions.probeStartCount >= 2 })
        let tasks = Array(rig.model.backgroundTasks.values)
        #expect(tasks.count == 1, "задача окна записана, а не потеряна")

        rig.model.selectedPane = .settings
        #expect(await eventually { rig.model.backgroundTasks.count == 2 }, "задача панели (проба для строки «Доступ к окнам») тоже; прежняя не отменена")
        let all = Array(rig.model.backgroundTasks.values)

        rig.model.stop()
        #expect(all.allSatisfy { $0.isCancelled }, "остановка отменила обе")
        #expect(rig.model.backgroundTasks.isEmpty)
        await gate.open()
    }

    @Test("Опросы без запуска не включаются; запуск подхватывает уже открытое окно; остановка снимает опрос")
    func pollingNeedsStart() async {
        let rig = ModelRig()
        rig.model.windowAppeared()
        rig.model.selectedPane = .settings
        for _ in 0..<30 { await Task.yield() }
        #expect(rig.time.clock.sleeperCount == 0, "модель не запущена: опроса стола нет")
        #expect(rig.model.backgroundTasks.isEmpty, "и фоновых задач тоже")

        await rig.start()
        await rig.waitForSleepers(1)
        #expect(rig.time.clock.sleeperCount == 1, "запуск включил опрос стола для открытого окна")
        rig.model.stop()
        #expect(rig.time.clock.sleeperCount == 0)
    }
}
