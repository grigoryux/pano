import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Что делает модель по нажатию владельца. Один вход — `perform(_:)` (его вызывают кнопки окна и пункты меню);
// тесты ждут итога через `run(_:)` или `waitForActions()`.
//
// ⛔ Системный запрос права вызывается ровно в одном месте — `requestPermission()`, а оно — только из `perform`,
// то есть из нажатия. Ни `start()`, ни открытие панели, ни опрос, ни проба его не вызывают.
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Вход

    /// Нажатие владельца. Быстрые действия (открыть окно, выйти, запрос права) делаются сразу, в стеке нажатия;
    /// остальные идут задачей: вид не ждёт службу.
    public func perform(_ command: AppCommand) {
        switch command {
        case .openWindow(let pane): openWindow(pane)
        case .quit: quitHandler()
        case .relaunch: relaunch()
        case .requestPermission: requestPermission()
        case .openAccessibilitySettings: openAccessibilitySettings()
        case .setAutoRestore(let on): setAutoRestore(on)
        case .openScreenRecordingSettings: openScreenRecordingSettings()
        case .openMenuBarSettings: openMenuBarSettings()
        case .declineCarryOver(let setID): declineCarryOver(setID)
        case .remember, .restore, .saveLayout, .previewChanges, .applyLayout, .saveWindows, .applyWindows, .undo, .recheckPermission,
             .createProfile, .rememberInto, .applyArrangement, .carryOverArrangements, .hideDuplicate, .notDuplicate, .showDuplicate,
             .setMode, .startDisplayLink, .installDisplayLink:
            spawn { await $0.run(command) }
        }
    }

    /// То же, что `perform`, но с ожиданием итога (для тестов и для цепочек действий).
    public func run(_ command: AppCommand) async {
        switch command {
        case .remember:
            await exclusive(.remembering, if: availability.remember) { await self.remember() }
        case .restore:
            await exclusive(.restoringAll, if: availability.restore) { await self.restoreAll() }
        case .saveLayout:
            await exclusive(.savingLayout, if: availability.saveLayout) { await self.saveLayout() }
        case .previewChanges:
            await exclusive(.previewing, if: availability.previewChanges) { await self.previewChanges() }
        case .applyLayout:
            await exclusive(.applyingLayout, if: availability.applyLayout) { await self.applyLayout() }
        case .saveWindows:
            await exclusive(.savingWindows, if: availability.saveWindows) { await self.saveWindows() }
        case .applyWindows:
            await exclusive(.applyingWindows, if: availability.applyWindows) { await self.applyWindows() }
        case .undo:
            await exclusive(.undoing, if: availability.undo) { await self.undo() }
        case .recheckPermission:
            await recheckPermission(showsProgress: true)
        case .createProfile(let name):
            await exclusive(.savingArrangement, if: canSaveNewArrangement) { await self.createProfile(named: name) }
        case .rememberInto(let id):
            await exclusive(.remembering, if: canSaveNewArrangement) { await self.rememberInto(id) }
        case .applyArrangement(let id):
            await exclusive(.applyingArrangement, if: canApplyArrangement) { await self.applyArrangement(id) }
        case .carryOverArrangements(let setID):
            await exclusive(.carryingOver, if: availability.carryOver) { await self.carryOver(from: setID) }
        case .hideDuplicate(let slot):
            await exclusive(.hidingDuplicate, if: availability.decideDuplicate) { await self.hideDuplicate(slot) }
        case .notDuplicate(let slot):
            await exclusive(.decidingDuplicate, if: availability.decideDuplicate) { await self.notDuplicate(slot) }
        case .showDuplicate(let slot):
            await exclusive(.showingDuplicate, if: availability.decideDuplicate) { await self.showDuplicate(slot) }
        case .setMode(let slot, let optionID):
            await exclusive(.settingMode, if: canSetMode) { await self.setMode(optionID, for: slot) }
        case .startDisplayLink:
            await startDisplayLink()
        case .installDisplayLink:
            await exclusive(.installingDisplayLink, if: displayLinkSetup == .notInstalled || displayLinkSetup == .installerOpened) {
                await self.installDisplayLink()
            }
        case .openWindow, .quit, .relaunch, .requestPermission, .openAccessibilitySettings, .setAutoRestore, .openScreenRecordingSettings,
             .openMenuBarSettings, .declineCarryOver:
            perform(command)
        }
    }

    /// Запускает действие задачей, которую можно дождаться (`waitForActions`).
    func spawn(_ body: @escaping @MainActor (AppModel) async -> Void) {
        let id = UUID()
        actionTasks[id] = Task { [weak self] in
            guard let self else { return }
            await body(self)
            self.actionTasks.removeValue(forKey: id)
        }
    }

    /// Передача настройки слою экранов — строго по порядку: быстрые «+ + +» на шаговике или «вкл-выкл» не должны прийти
    /// навыворот (раньше каждая шла отдельной задачей, и слой мог остаться со старым значением, пока окно показывало новое).
    /// Каждая передача читает значение В МОМЕНТ отправки, поэтому лишние промежуточные просто повторяют последнее.
    func pushConfig(_ body: @escaping @MainActor (AppModel) async -> Void) {
        let previous = configPush
        let id = UUID()
        let task = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await body(self)
            self.actionTasks.removeValue(forKey: id)
        }
        actionTasks[id] = task
        configPush = task
    }

    /// Слежение слоя окон за столами (полная опись и столы окон) — по порядку, своей цепочкой: быстрое «закрыл — открыл» не
    /// оставит слой следить, когда стол нигде не показан (опись каждые 2 с впустую), или не следить, когда показан. Значение читается в момент
    /// отправки. Не через `pushConfig`: ответ слоя окон может ждать его пересчёта столов, и настройки слоя экранов (и
    /// `waitForActions`) ждали бы вместе с ним.
    func pushDesksWatch() {
        guard started else { return }
        let previous = desksWatchPush
        desksWatchPush = Task { [weak self] in
            await previous?.value
            guard let self, self.started else { return }
            await self.windows.setDesksWatched(self.isDeskShown)
        }
    }

    func pushAutoRestore() {
        pushConfig { await $0.displays.setAutoApply($0.settings.autoRestore) }
    }

    func pushTuning() {
        pushConfig { await $0.displays.setTuning($0.settings.tuning) }
    }

    /// Ждёт, пока закончатся все запущенные нажатиями действия.
    func waitForActions() async {
        while let task = actionTasks.values.first {
            await task.value
            // Задача сама убирает себя из списка; на случай отмены — не крутимся вхолостую.
            if task.isCancelled { actionTasks = [:] }
        }
    }

    /// Выполняет действие, если оно доступно и ничего другого сейчас не идёт; пока идёт — `activity` не `nil`,
    /// и второе нажатие ничего не запускает. Сухой прогон «куда встанут окна» (мышь над «Вернуть») сначала дожидается: слой окон держит
    /// его до конца, и «Вернуть» сразу за наведением получило бы «возврат уже идёт».
    /// «Вернуть»: окна макета едут на места сразу по нажатию и держатся там до конца действия (`StageReturn.working`) — в конце оно
    /// перечитывает столы, и те, что на самом деле не встали, возвращаются туда, где стоят.
    func exclusive(_ activity: Activity, if allowed: Bool, _ body: @MainActor () async -> Void) async {
        guard allowed, self.activity == nil else { return }
        self.activity = activity
        if activity == .restoringAll || activity == .applyingWindows { stageReturn = .working }
        defer {
            self.activity = nil
            if stageReturn == .working { stageReturn = nil }
        }
        await settleReturnPreview()
        await body()
    }

    // MARK: «Запомнить» и «Вернуть» — два главных действия

    /// Сколько ждать, пока слой экранов успокоится после записи или сохранения раскладки, прежде чем заняться окнами.
    static let calmTimeout: Duration = .seconds(8)

    /// Ждёт, пока слой экранов перестанет двигаться (набор собирается, раскладка пишется): окна привязаны к подтверждённому набору,
    /// и слой окон отказал бы «экраны ещё не подтверждены». Предел нужен на случай, если слой так и не успокоится.
    func waitUntilDisplaysCalm() async {
        var waited: Duration = .zero
        let step: Duration = .milliseconds(200)
        while displayState.status.isBusy, waited < Self.calmTimeout, !Task.isCancelled {
            try? await time.sleep(step)
            waited += step
        }
    }

    /// Ждёт, пока слой окон подтвердит набор мониторов (`WindowLayerState.confirmedSetID`): перенос и окна идут только в подтверждённый
    /// набор, а подтверждение приходит через мгновение после того, как слой экранов запомнил и проверил мониторы. Предел — тот же, что у
    /// покоя мониторов: не дождались — слой окон откажет словами.
    func waitUntilWindowsConfirmed() async {
        var waited: Duration = .zero
        let step: Duration = .milliseconds(200)
        while windowState.confirmedSetID == nil, waited < Self.calmTimeout, !Task.isCancelled {
            try? await time.sleep(step)
            waited += step
        }
    }

    /// «Запомнить»: раскладка экранов, затем окна набора (если есть право) — в выбранный профиль. Одно сообщение об итоге обоих. Профилей
    /// у этих мониторов не было — окна ложатся первым («Первый»), и предложение взять профили прежних мониторов, если было, решено: свой
    /// профиль у мониторов уже есть.
    func remember() async {
        let offer = carryOverSource
        let firstTime = !displayState.hasProfile
        lastMissing = []
        let layout = await displays.saveCurrentLayout()
        var windowsResult: ActionResult?
        var hadProfiles = true
        if layout.isSuccess, permission == .granted {
            await waitUntilDisplaysCalm()
            // Мониторы запомнены впервые (новый набор): окна идут в подтверждённый набор, а подтверждение приходит через мгновение.
            if firstTime { await waitUntilWindowsConfirmed() }
            // Были ли у набора профили — по набору, который подтвердил слой окон (до подтверждения его профилей могло быть не видно).
            await reloadProfiles()
            hadProfiles = !arrangements.isEmpty
            windowsResult = await windows.saveWindows(pinned: true)
            // Снимок трогается до того, как карточка узнает новые окна: её картинку сменит он, когда долетит.
            if windowsResult?.kind == .done, let profile = activeArrangement { flySnapshot(into: profile.id, before: profile.windows) }
        }
        if layout.isSuccess { preview = nil }
        await reloadProfiles()
        let created = !hadProfiles && windowsResult?.kind == .done && !arrangements.isEmpty
        // Профилей не было: карточка «Первый» появляется только сейчас — снимок трогается, пока она ещё не показала окна.
        if created { flySnapshot(into: activeArrangement?.id) }
        if created, let offer { markCarryOverHandled(offer.setID) }
        show(ActionMessages.remembered(
            layout: layout, windows: windowsResult, permission: permission, profile: activeArrangement?.name, created: created))
        await reloadCanvas()
    }

    /// Шаги «Вернуть» без итога словами (их зовут «Вернуть» и карточка профиля): раскладка экранов (если стоят не так), затем окна.
    /// Раскладка не получилась — окна не трогаем: они привязаны к экранам.
    /// - Returns: итог мониторов, отчёт окон (`nil` — окна не трогали) и почему окна не тронуты.
    func restoreSteps() async -> (layout: ActionResult, windows: WindowRestoreReport?, skipped: String?) {
        var layout = ActionResult.nothingToDo
        // Экраны трогаем, только когда слой сам говорит, что они стоят не так (или прежняя запись не удалась): «Применить сейчас» —
        // полный цикл с паузой на тишину, и тратить её, когда всё и так на месте, незачем.
        let layoutNeedsWork: Bool = switch displayState.status {
        case .differs, .degraded: true
        default: false
        }
        if layoutNeedsWork, availability.applyLayout {
            layout = await displays.applyNow()
        }
        var report: WindowRestoreReport?
        // Окна не тронуты — человек должен узнать почему, а не прочитать «Всё уже на месте» (нет права, окна не записаны, слой занят).
        var windowsSkipped: String?
        if layout.isSuccess {
            await waitUntilDisplaysCalm()
            if availability.applyWindows {
                report = await windows.restoreNow(dryRun: false)
            } else {
                // Подсказки нет, когда право ещё не проверено (`.unknown`): окна всё равно не тронуты.
                windowsSkipped = windowsHint ?? "доступ к окнам ещё не проверен"
            }
        }
        return (layout, report, windowsSkipped)
    }

    /// «Вернуть»: раскладка экранов (если стоят не так), затем окна. Вернулись не все — список «Не вернула N окон» под профилями, а
    /// всплывающим сообщением итог не повторяется.
    func restoreAll() async {
        lastMissing = []
        let steps = await restoreSteps()
        let missing = Self.missing(in: steps.windows)
        lastMissing = missing
        show(ActionMessages.restored(
            layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, autoRestore: settings.autoRestore),
             toast: missing.isEmpty)
        await settleStage()
    }

    /// Конец возврата по нажатию: сначала перечитать столы, потом отпустить окна макета. Наоборот они на мгновение уехали бы на прежние места.
    func settleStage() async {
        await reloadCanvas()
        previewFromHover = false
        preview = nil
    }

    /// Окна, которые возврат не вернул (только у настоящего прогона, который состоялся).
    static func missing(in report: WindowRestoreReport?) -> [MissingWindow] {
        guard let report, !report.dryRun, report.refusal == nil else { return [] }
        return report.missing
    }

    // MARK: Раскладка экранов

    func saveLayout() async {
        let result = await displays.saveCurrentLayout()
        show(ActionMessages.text(for: result, subject: .layout))
        // Сохранённая раскладка изменилась — разница в карточке «Что изменится» считалась по прежней.
        if result.isSuccess { preview = nil }
        await reloadProfiles()
        await reloadCanvas()
    }

    /// «Показать, что изменится»: разница раскладки и сухой прогон окон (если есть право и записанные окна).
    func previewChanges() async {
        let fresh = await computePreview()
        previewFromHover = false
        preview = fresh
    }

    /// Разница раскладки и сухой прогон окон — без показа.
    func computePreview() async -> ChangePreview {
        let layout = await displays.previewDiff()
        var report: WindowRestoreReport?
        if permission == .granted, windowState.hasProfile {
            report = await windows.restoreNow(dryRun: true)
        }
        return ChangePreview(layout: layout, windows: report, createdAt: time.now(), screens: connectedScreens)
    }

    /// Какие экраны подключены и включены прямо сейчас (по местам). Сменился набор — «Что изменится» устарело.
    var connectedScreens: Set<SlotID> {
        Set(canvas.monitors.filter { $0.presence == .active }.map(\.slot))
    }

    /// «Что изменится» считалось для другого набора экранов — убирается.
    func dropStalePreview() {
        guard let preview, !preview.screens.isEmpty, preview.screens != connectedScreens else { return }
        self.preview = nil
    }

    func applyLayout() async {
        let result = await displays.applyNow()
        show(ActionMessages.applyLayout(result))
        if result.isSuccess { preview = nil }
        await reloadCanvas()
    }

    // MARK: Окна

    func saveWindows() async {
        let result = await windows.saveWindows(pinned: true)
        show(ActionMessages.text(for: result, subject: .windows))
        if result.isSuccess { preview = nil }
        await reloadProfiles()
        await reloadCanvas()
    }

    func applyWindows() async {
        lastMissing = []
        let report = await windows.restoreNow(dryRun: false)
        let missing = Self.missing(in: report)
        lastMissing = missing
        show(ActionMessages.applyWindows(report, autoRestore: settings.autoRestore), toast: missing.isEmpty)
        await settleStage()
    }

    func undo() async {
        let result = await windows.undo()
        // Окна вернулись, как стояли до «Вернуть»: список того, что «Вернуть» не вернуло, больше не про них.
        if result.isSuccess { lastMissing = [] }
        show(ActionMessages.text(for: result, subject: .undo))
        if result.isSuccess { preview = nil }
        await reloadCanvas()
    }

    /// Владелец отпустил призрак окна на холсте: новое положение запоминается в профиле. Пока служба отвечает,
    /// призрак стоит на новом месте; отказала — возвращается и объясняет.
    public func moveGhost(_ id: String, to placement: GhostPlacement) async {
        let before = canvas
        guard placeGhost(id, at: placement) else { return }
        await commitGhostMove(id, placement, rollbackTo: before)
    }

    /// То же из обработчика жеста: призрак встаёт на место сразу (без мигания), служба отвечает следом.
    public func dropGhost(_ id: String, at placement: GhostPlacement) {
        let before = canvas
        guard placeGhost(id, at: placement) else { return }
        spawn { await $0.commitGhostMove(id, placement, rollbackTo: before) }
    }

    /// Ставит призрак на новое место на холсте; `false` — такого призрака нет.
    private func placeGhost(_ id: String, at placement: GhostPlacement) -> Bool {
        guard let index = canvas.ghosts.firstIndex(where: { $0.id == id }) else { return false }
        canvas.ghosts[index].move(to: placement)
        return true
    }

    private func commitGhostMove(_ id: String, _ placement: GhostPlacement, rollbackTo before: MonitorsCanvasModel) async {
        let result = await windows.moveGhost(id, to: placement)
        if result.isSuccess {
            await reloadCanvas()
            // Призраки видны только в «Что изменится»: после переноса прежний сухой прогон устарел — считаем заново, чтобы
            // карточка и холст говорили про новое место.
            if preview != nil, availability.previewChanges, activity == nil {
                await exclusive(.previewing, if: true) { await self.previewChanges() }
            }
        } else {
            canvas = before
            show((ActionMessages.text(for: result, subject: .windows).text, .bad))
        }
    }

    // MARK: Профили

    /// Сколько секунд после появления вопроса «Начать?» / «Удалить?» ответ «да» молча игнорируется. Быстрый двойной щелчок по
    /// кнопке, на месте которой встал вопрос, иначе подтвердил бы то, о чём владелец ещё не успел прочитать.
    public static let confirmationDelay: TimeInterval = 0.7

    /// Вопрос задан достаточно давно, чтобы «да» не было случайным. Время — часы модели (в тестах ручные).
    func isAnswerable(since: Date?) -> Bool {
        guard let since else { return false }
        return time.now().timeIntervalSince(since) >= Self.confirmationDelay
    }

    /// Все вопросы, поля имени и меню «···» снимаются: окно закрыли — открыв его снова, владелец не должен найти их ждущими.
    func dropQuestions() {
        pendingDeletion = nil
        pendingWriteCheck = nil
        pendingArrangementDeletion = nil
        renamingArrangement = nil
        profileMenu = nil
        newProfileOpen = false
        newProfileDraft = ""
    }

    /// Вопросы, на которые уже нельзя ответить «да» (действие стало недоступно), снимаются. Кнопка подтверждения, которая молча
    /// ничего не делает, хуже её отсутствия.
    func dropStaleQuestions() {
        if pendingWriteCheck != nil, !availability.writeCheck { pendingWriteCheck = nil }
        if pendingDeletion != nil, !availability.deleteProfile { pendingDeletion = nil }
    }

    /// Можно ли сейчас подтвердить удаление: вопрос задан, ничего другого не идёт, действие доступно. Так же гаснет кнопка.
    public var canConfirmDeletion: Bool {
        pendingDeletion != nil && activity == nil && availability.deleteProfile
    }

    /// То же для проверки записи («Начать»).
    public var canConfirmWriteCheck: Bool {
        pendingWriteCheck != nil && activity == nil && availability.writeCheck
    }

    /// «Удалить» у строки профиля: ждёт подтверждения владельца (в строке появляются «Удалить» и «Отмена»).
    public func requestDeletion(of id: String) {
        guard profiles.contains(where: { $0.id == id }), activity == nil, availability.deleteProfile else { return }
        pendingDeletion = id
    }

    public func cancelDeletion() {
        pendingDeletion = nil
    }

    /// Подтверждённое удаление: раскладка и окна набора стираются, список перечитывается. Раньше `confirmationDelay` после вопроса
    /// и пока удаление недоступно, «да» не принимается (в первом случае вопрос остаётся, во втором снимается).
    public func confirmDeletion() async {
        guard let id = pendingDeletion, activity == nil else { return }
        guard availability.deleteProfile else {
            pendingDeletion = nil
            return
        }
        guard isAnswerable(since: pendingDeletionSince) else { return }
        activity = .deleting
        defer { activity = nil }
        pendingDeletion = nil
        let layout = await displays.deleteProfile(id)
        guard layout.isSuccess else {
            show(ActionMessages.text(for: layout, subject: .profile))
            return
        }
        preview = nil
        let windowsResult = await windows.deleteWindows(setID: id)
        show(ActionMessages.text(for: windowsResult.kind == .failed ? windowsResult : layout, subject: .profile))
        await reloadProfiles()
        await reloadCanvas()
    }

    /// То же из кнопки: сразу возвращается.
    public func confirmDeletionTapped() {
        spawn { await $0.confirmDeletion() }
    }

    // MARK: Затемнение экранов

    /// Сколько процентов затемнения у экрана этого места (0 — не затемнён).
    public func dimmingPercent(for slot: SlotID) -> Int {
        settings.dimming[slot.rawValue] ?? 0
    }

    /// Задаёт затемнение экрана (проценты приводятся к шагу и пределу) и сразу применяет к подключённым экранам. `persist: false` —
    /// пока ползунок тянут: слой видит каждое положение, а файл настроек пишется один раз в конце (`persistDimming`).
    public func setDimming(_ percent: Int, for slot: SlotID, persist: Bool = true) {
        let value = DimmingRules.clamped(percent)
        var updated = settings.dimming
        if value > 0 { updated[slot.rawValue] = value } else { updated[slot.rawValue] = nil }
        guard updated != settings.dimming else {
            if persist { persistDimming() }
            return
        }
        settings.dimming = updated
        applyDimming()
        if persist {
            settingsStore.save(settings)
            dimmingNeedsSave = false
        } else {
            dimmingNeedsSave = true
        }
    }

    /// Записывает затемнение в файл настроек, если оно менялось без записи (конец движения ползунка).
    public func persistDimming() {
        guard dimmingNeedsSave else { return }
        settingsStore.save(settings)
        dimmingNeedsSave = false
    }

    /// Яркость экрана для окна: 100 % — без затемнения. Настоящей яркостью панелей программа не управляет (они не отвечают на команды,
    /// а правая идёт через DisplayLink), поэтому «яркость» здесь — затемнение картинки поверх экрана; ниже `minimumBrightness` не опускается.
    public func brightness(for slot: SlotID) -> Int { 100 - dimmingPercent(for: slot) }

    /// Самая низкая яркость, которую можно выбрать: темнее экран перестаёт читаться, и владелец мог бы не найти, как его вернуть.
    public static let minimumBrightness = 100 - DimmingRules.maximum

    public func setBrightness(_ percent: Int, for slot: SlotID, persist: Bool = true) {
        setDimming(100 - percent, for: slot, persist: persist)
    }

    /// Шаг кнопок «−» и «+» у экрана.
    public func adjustDimming(_ slot: SlotID, by steps: Int) {
        setDimming(dimmingPercent(for: slot) + steps * DimmingRules.step, for: slot)
    }

    /// «Убрать затемнение»: со всех экранов, в том числе отключённых сейчас.
    public func resetDimming() {
        guard !settings.dimming.isEmpty else { return }
        settings.dimming = [:]
        settingsStore.save(settings)
        applyDimming()
    }

    /// Затемнён ли хоть один экран.
    public var isDimmed: Bool { !settings.dimming.isEmpty }

    /// Отдаёт слою затемнения то, что выбрано, для ПОДКЛЮЧЁННЫХ экранов (по подписям, как их видит окно). Отключённый экран
    /// не затемняется, но его место помнится и вернётся вместе с ним.
    func applyDimming() {
        guard let dimmer else { return }
        var byLabel: [String: Int] = [:]
        for monitor in canvas.monitors where monitor.presence == .active {
            if let percent = settings.dimming[monitor.slot.rawValue], percent > 0 { byLabel[monitor.name] = percent }
        }
        dimmer.apply(levels: byLabel)
    }

    // MARK: Проверка записи

    /// «Проверить…» у строки проверки: ждёт подтверждения (в строке появляются «Начать» и «Отмена»; «Отмена» встаёт на место
    /// нажатой кнопки — двойной щелчок попадает в безопасную).
    public func requestWriteCheck(_ check: WriteCheck) {
        guard availability.writeCheck, activity == nil else { return }
        pendingWriteCheck = check
    }

    public func cancelWriteCheck() {
        pendingWriteCheck = nil
    }

    /// Подтверждённая проверка: экраны сдвигаются и возвращаются (около 25 секунд); итог остаётся на панели и в сообщении.
    /// Раньше `confirmationDelay` после вопроса «да» молча игнорируется (вопрос остаётся); если проверка стала недоступной,
    /// вопрос снимается.
    public func confirmWriteCheck() async {
        guard let check = pendingWriteCheck, activity == nil else { return }
        guard availability.writeCheck else {
            pendingWriteCheck = nil
            return
        }
        guard isAnswerable(since: pendingWriteCheckSince) else { return }
        pendingWriteCheck = nil
        activity = .checkingWrite
        defer { activity = nil }
        let result = await displays.checkWrite(check)
        // Итогом считаются только «работает» и «не удалось»: отказ («нужны две панели») не вытесняет прежний итог на панели.
        if result.kind == .done || result.kind == .failed {
            lastWriteCheck = WriteCheckRecord(check: check, result: result, at: time.now())
        }
        // Провал держится на экране, пока владелец сам не закроет: в тексте совет, что делать, если экраны не вернулись.
        show(ActionMessages.writeCheck(result), sticky: result.kind == .failed)
        await reloadCanvas()
    }

    /// То же из кнопки: сразу возвращается.
    public func confirmWriteCheckTapped() {
        spawn { await $0.confirmWriteCheck() }
    }

    // MARK: Настройки

    /// Автовосстановление: модель запоминает сразу, слою экранов значение передаётся следом.
    public func setAutoRestore(_ on: Bool) {
        guard settings.autoRestore != on else { return }
        settings.autoRestore = on
        settingsStore.save(settings)
        stateChanged()
        pushAutoRestore()
    }

    /// Пауза ожидания: значение подгоняется под допустимые пределы поля.
    public func setTuning(_ field: RestoreTuning.Field, to value: Int) {
        var tuning = settings.tuning
        tuning.set(field, to: value)
        applyTuning(tuning)
    }

    /// Шаг кнопок «−» и «+» у поля пауз.
    public func adjustTuning(_ field: RestoreTuning.Field, by steps: Int) {
        setTuning(field, to: settings.tuning.value(field) + steps * field.step)
    }

    public func resetTuning() {
        applyTuning(.standard)
    }

    private func applyTuning(_ tuning: RestoreTuning) {
        guard tuning != settings.tuning else { return }
        settings.tuning = tuning
        settingsStore.save(settings)
        pushTuning()
    }

    /// «Открывать при входе в Mac».
    public func setLoginItem(_ on: Bool) {
        loginItem.set(on)
        login = loginItem.state
    }

    /// «Открыть «Объекты входа»» (только по нажатию владельца): macOS ждёт, пока владелец разрешит запуск при входе. Пока он там
    /// переключает, программа раз в 2 с (до 2 минут) перечитывает состояние у системы — строка с кнопкой уходит сама, как только
    /// разрешение выдано. Фокус программа не берёт: «Системные настройки» открывает система.
    public func openLoginItemsSettings() {
        loginItem.openSettings()
        background { model in
            for _ in 0..<60 {
                do { try await model.time.sleep(.seconds(2)) } catch { return }
                guard !Task.isCancelled else { return }
                model.loginItem.refresh()
                model.login = model.loginItem.state
                if !model.login.needsApproval { return }
            }
        }
    }

    // MARK: Выходы к владельцу

    /// Открыть окно (на заданной панели). Вызывается только из нажатия владельца (меню или кнопка) и при повторном
    /// запуске программы; выход на передний план — замыкание оболочки.
    func openWindow(_ pane: Pane?) {
        // Открывалки нет — окно открыть нечем, и программа не выходит вперёд без окна.
        guard let opener = windowOpenerOverride ?? windowOpener else { return }
        if let pane { selectedPane = pane }
        opener()
        activateApp()
    }

    func relaunch() {
        guard let relauncher, !relaunching else { return }
        relaunching = true
        if !relauncher() {
            relaunching = false
            show(("Не получилось перезапустить — откройте программу вручную", .bad))
        }
    }

    // MARK: Право

    /// ⛔ Единственный вызов системного запроса права.
    func requestPermission() {
        permissions.requestFromOwnerAction()
        startPermissionWatch()
    }

    func openAccessibilitySettings() {
        permissions.openAccessibilitySettings()
        startPermissionWatch()
    }
}
