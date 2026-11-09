import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Профили (в коде — расстановки окон) на один набор мониторов (решение владельца 21.10.2026, слово «профиль» — 09.11.2026): «Работа»,
// «Монтаж» — разные положения окон по рабочим столам для тех же мониторов. Выбранный возвращают «Вернуть» и «Возвращать после сна»,
// «Запомнить» обновляет выбранный, «Новый профиль» добавляет ещё один, «Запомнить сюда» выбирает профиль, не двигая окна, и запоминает в
// него. Нажатие на карточку — целиком: другой выбрать и поставить всё, как в нём (мониторы, если стоят не так, затем окна), выбранный —
// то же, что «Вернуть».
// Новые мониторы с теми же местами (новый тройной монитор) — другой набор: профили прежних мониторов предлагаются ОДИН раз — «Взять» или
// «Не нужно»; решение (и свой профиль на новых мониторах) хранится в настройках, и удалённые профили сами не возвращаются.
// И выбор разрешения экрана: ставится и сразу запоминается в раскладке набора.
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Расстановки подключённого набора

    /// Набор экранов, подключённый сейчас, — ровно один (`ProfileRow.isCurrent`: тот, по которому работает слой окон). «Подходящих»
    /// наборов (все их экраны подключены) бывает несколько: меньший набор на большом.
    public var currentProfile: ProfileRow? { profiles.first(where: \.isCurrent) }

    /// Окна набора мониторов, по которому слой окон работает сейчас (его капсулы): отмеченный слоем окон — даже если у слоя экранов строки
    /// этого набора нет (лишний монитор: раскладка и окна лежат под разными ключами). Набор подтверждён, а окон для него нет — `nil`:
    /// чужих капсул не показываем. Набор не подтверждён — окна подходящего набора, только если у него есть все подключённые мониторы:
    /// меньший набор на большом своих капсул не одалживает.
    public var currentWindows: WindowProfileInfo? {
        if let marked = windowProfiles.first(where: \.isCurrent) { return marked }
        if windowState.confirmedSetID != nil { return nil }
        guard let row = currentProfile, let windows = row.windows else { return nil }
        let connected = Set(canvas.monitors.filter { $0.presence == .active }.map(\.slot))
        return Set(row.screens.map(\.slot)).isSuperset(of: connected) ? windows : nil
    }

    /// Есть набор мониторов, к которому относятся расстановки: слой окон его подтвердил или для подключённых мониторов есть запомненный
    /// набор. Панель «Расстановки» показывает раздел «Для этих мониторов».
    public var hasCurrentSet: Bool {
        windowState.confirmedSetID != nil || currentProfile != nil || currentWindows != nil
    }

    /// Расстановки подключённого набора по порядку создания; пусто — окна набора не запомнены.
    public var arrangements: [ArrangementInfo] { currentWindows?.arrangements ?? [] }

    /// Выбранная расстановка подключённого набора.
    public var activeArrangement: ArrangementInfo? { arrangements.first(where: \.isActive) }

    /// Имя выбранной расстановки, когда их больше одной: подсказки у «Запомнить» и «Вернуть» называют её. Одна — без имени: выбирать
    /// не из чего.
    public var activeArrangementNameIfMany: String? { arrangements.count > 1 ? activeArrangement?.name : nil }

    /// «Новый профиль» и «Запомнить сюда»: как «Запомнить», но окна нужны обязательно (без доступа профиль был бы пустым).
    public var canSaveNewArrangement: Bool { availability.remember && permission == .granted }

    /// Капсулу расстановки можно нажать (`ActionAvailability.applyArrangement`): доступ к окнам, полный набор, окна набора записаны, слой
    /// окон не занят (пока он сам возвращает окна после сна, нажатие подождёт).
    public var canApplyArrangement: Bool { availability.applyArrangement }

    /// Почему капсулу сейчас не нажать (подсказка у капсул); `nil` — можно.
    public var applyArrangementHint: String? {
        guard !canApplyArrangement else { return nil }
        return windowsHint ?? layoutHint ?? "Подождите пару секунд"
    }

    /// Имя нового профиля без имени: по порядку («Третий»), первое свободное без учёта регистра — так же считает слой окон.
    func nextArrangementName() -> String {
        ArrangementNames.next(taken: arrangements.map(\.name))
    }

    // MARK: Капсулы в шапке окна

    /// Капсулы профилей этого набора для шапки окна и панели из строки меню (нажатие ставит всё, как в профиле). Профилей нет — `nil`:
    /// чужих (прежних мониторов) капсулами больше не показываем — их предлагает блок «Профили» один раз («Взять» / «Не нужно»).
    public var arrangementStrip: ArrangementStrip? {
        guard !arrangements.isEmpty else { return nil }
        let chips = arrangements.map { item in
            ArrangementStrip.Chip(
                id: item.id, name: item.name, isActive: item.isActive, windows: item.windowCount, desktops: item.desktops,
                command: .applyArrangement(item.id))
        }
        return ArrangementStrip(
            source: .current, chips: chips, offersNew: true, enabled: canApplyArrangement && activity == nil, hint: applyArrangementHint)
    }

    // MARK: Нажатие на карточку профиля

    /// Нажатие на карточку профиля — целиком. Другой: выбрать его (не вышло — сказать и остановиться), затем шаги «Вернуть» — мониторы,
    /// если стоят не так, потом окна; мониторы не встали — выбор остаётся, окна не трогаются, итог так и говорит. Выбранный — то же, что
    /// «Вернуть» («Вернула на места»). Второй щелчок двойного по карточке, которая только что стала выбранной, ничего не запускает.
    /// Вернулись не все окна — список «Не вернула N окон» под карточками, всплывающим сообщением итог не повторяется.
    func applyArrangement(_ id: String) async {
        guard let item = arrangements.first(where: { $0.id == id }) else { return }
        if item.isActive, let last = arrangementAppliedAt, last.id == id, !isAnswerable(since: last.at) { return }
        applyingArrangement = ArrangementApply(id: id, kind: item.isActive ? .reapplying : .switching)
        defer {
            applyingArrangement = nil
            arrangementAppliedAt = (id, time.now())
        }
        lastMissing = []
        if !item.isActive {
            let selected = await windows.selectArrangement(id)
            guard selected.isSuccess else {
                show(ActionMessages.text(for: selected, subject: .arrangement))
                await reloadProfiles()
                return
            }
            await reloadProfiles()
            preview = nil  // «Что изменится» считалось по прежнему профилю
        }
        let steps = await restoreSteps()
        let missing = Self.missing(in: steps.windows)
        lastMissing = missing
        if item.isActive {
            show(ActionMessages.restored(
                layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, autoRestore: settings.autoRestore),
                 toast: missing.isEmpty)
        } else {
            show(ActionMessages.switched(
                layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, name: item.name, autoRestore: settings.autoRestore),
                 toast: missing.isEmpty)
        }
        preview = nil
        await reloadCanvas()
    }

    // MARK: Профили прежних мониторов

    /// Чьи профили предложить подключённым мониторам («Взять» / «Не нужно»): у этого набора своих нет, а у прежнего (≥ 2 общих места
    /// внешних мониторов) есть, и про этот прежний набор владелец ещё не решал (`AppSettingsValues.carryOverHandled`: решённое не
    /// предлагается никогда, удалённые профили сами не возвращаются). Только у набора, новому для окон: мониторы ещё не запомнены
    /// (`.noProfile`), или слой окон подтвердил набор, у которого профилей нет. Пока мониторы в движении и пока не решено про второй вход
    /// монитора — `nil` (сначала полоса вопроса про второй вход).
    public var carryOverSource: CarryOverSource? {
        guard undecidedDuplicate == nil, !displayState.status.isBusy, arrangements.isEmpty else { return nil }
        guard displayState.status == .noProfile || windowState.confirmedSetID != nil else { return nil }
        return CarryOver.source(
            connected: canvas.monitors, candidates: windowProfiles, excluding: windowState.confirmedSetID ?? currentWindows?.setID,
            handled: Set(settings.carryOverHandled))
    }

    /// Предложение в блоке «Профили»: что осталось от прежних мониторов, «Взять» и «Не нужно»; предлагать нечего — `nil`.
    public var carryOverPrompt: CarryOverPrompt? { carryOverSource.map(CarryOverPrompt.make) }

    /// «Взять» можно нажать: есть чьи профили брать и это сейчас доступно.
    public var canCarryOver: Bool { carryOverSource != nil && availability.carryOver }

    /// Почему профили прежних мониторов сейчас не взять (подсказка у «Взять»); `nil` — можно.
    public var carryOverHint: String? {
        guard !availability.carryOver else { return nil }
        return ActionHints.carryOver(status: status, context: actionContext, missing: missingScreen, duplicate: undecidedDuplicateName)
            ?? "Подождите пару секунд"
    }

    /// «Взять»: мониторы ещё не запомнены — запомнить (запомненные не переписываем) → покой мониторов → подтверждение набора слоем окон →
    /// перенос. Окна не двигаются: встанут по нажатию на карточку или «Вернуть». Удалось — предложение решено навсегда.
    func carryOver(from setID: String) async {
        let source = windowProfiles.first { $0.setID == setID }?.arrangements ?? carryOverSource?.arrangements ?? []
        if !displayState.hasProfile {
            let layout = await displays.saveCurrentLayout()
            guard layout.isSuccess else {
                show(ActionMessages.notCarriedOver(layout))
                await reloadProfiles()
                await reloadCanvas()
                return
            }
            preview = nil
        }
        await waitUntilDisplaysCalm()
        await waitUntilWindowsConfirmed()
        let adopted = await windows.adoptArrangements(from: setID, selecting: nil)
        await reloadProfiles()
        guard adopted.kind == .done else {
            show(ActionMessages.notCarriedOver(adopted))
            await reloadCanvas()
            return
        }
        markCarryOverHandled(setID)
        show(ActionMessages.carriedOver(names: source.map(\.name), count: adopted.count))
        await reloadCanvas()
    }

    /// «Не нужно»: профили прежних мониторов (набор `setID`) не брать — предложение больше не появится.
    func declineCarryOver(_ setID: String) {
        markCarryOverHandled(setID)
    }

    /// Предложение взять профили прежних мониторов `setID` решено (взяли, отказались или завели свой профиль): запоминается в настройках
    /// сразу — переживает перезапуск, и удалённые профили сами не возвращаются.
    func markCarryOverHandled(_ setID: String) {
        guard !settings.carryOverHandled.contains(setID) else { return }
        settings.carryOverHandled.append(setID)
        settingsStore.save(settings)
    }

    // MARK: Новый профиль и «Запомнить сюда»

    /// «Новый профиль»: мониторы (их положение общее у профилей набора), затем окна сейчас — новым профилем с этим именем; пустое имя —
    /// по порядку («Третий»); он становится выбранным. Предложение взять профили прежних мониторов, если было, решено: свой профиль у
    /// мониторов есть. Имя длиннее 40 знаков или как у другого профиля — отказ словами, ничего не запоминается.
    func createProfile(named raw: String) async {
        let typed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, let problem = Self.renameProblem(typed, id: "", among: arrangements) {
            show((problem, .attention))
            return
        }
        let offer = carryOverSource
        let firstTime = !displayState.hasProfile
        lastMissing = []
        let layout = await displays.saveCurrentLayout()
        guard layout.isSuccess else {
            show(ActionMessages.text(for: layout, subject: .layout))
            await reloadProfiles()
            await reloadCanvas()
            return
        }
        preview = nil
        await waitUntilDisplaysCalm()
        // Мониторы запомнены впервые (новый набор): новый профиль ляжет в подтверждённый набор, а подтверждение приходит через мгновение.
        if firstTime { await waitUntilWindowsConfirmed() }
        await reloadProfiles()
        let name = typed.isEmpty ? nextArrangementName() : typed
        let result = await windows.saveNewArrangement(named: name)
        await reloadProfiles()
        if result.kind == .done, let offer { markCarryOverHandled(offer.setID) }
        show(ActionMessages.profileCreated(result, name: name))
        await reloadCanvas()
    }

    /// «Запомнить сюда, как всё стоит сейчас» (меню карточки): выбрать профиль, НЕ двигая окна (выбор окон не двигает), затем обычное
    /// «Запомнить» — мониторы и окна в него. Выбор не записался — сказать и ничего не запоминать.
    func rememberInto(_ id: String) async {
        guard let item = arrangements.first(where: { $0.id == id }) else { return }
        applyingArrangement = ArrangementApply(id: id, kind: .remembering)
        defer { applyingArrangement = nil }
        if !item.isActive {
            let selected = await windows.selectArrangement(id)
            guard selected.isSuccess else {
                show(ActionMessages.text(for: selected, subject: .arrangement))
                await reloadProfiles()
                return
            }
            await reloadProfiles()
        }
        await remember()
    }

    // MARK: Переименование

    /// Самое длинное имя профиля (столько же пускает слой окон).
    public static let maximumArrangementName = 40

    /// Чем плохо имя нового профиля (текст для владельца; поле «Новый профиль» показывает его под собой); `nil` — годится. Пустое годится:
    /// профиль получит имя по порядку.
    public func newProfileNameProblem(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : Self.renameProblem(name, id: "", among: arrangements)
    }

    /// Начать переименование профиля `id` (с его карточки или из панели): поле с нынешним именем. Панель при этом не открывается.
    public func beginRename(_ id: String) {
        guard let item = arrangements.first(where: { $0.id == id }), activity == nil else { return }
        pendingArrangementDeletion = nil
        renamingArrangement = id
        arrangementDraft = item.name
    }

    public func cancelRename() {
        renamingArrangement = nil
    }

    /// «Переименовать…» из капсулы в шапке окна: поле имени живёт в правой панели «Расстановки». Сначала открыть панель, потом начать:
    /// смена панели снимает все вопросы (`paneChanged` → `dropQuestions`), и начатое раньше поле тут же пропало бы.
    public func openArrangementRename(_ id: String) {
        guard arrangements.contains(where: { $0.id == id }), activity == nil else { return }
        selectedPane = .profiles
        beginRename(id)
    }

    /// «Удалить…» из капсулы в шапке окна: вопрос «Удалить?» — в строке расстановки правой панели (тот же порядок, что у имени).
    public func openArrangementDeletion(_ id: String) {
        guard arrangements.contains(where: { $0.id == id }), activity == nil else { return }
        selectedPane = .profiles
        requestArrangementDeletion(id)
    }

    /// В правой панели открыт вопрос в строке («Удалить?») или поле имени: Esc достаётся их «Отмена», а не закрытию панели.
    public var hasInlineQuestion: Bool {
        renamingArrangement != nil || pendingArrangementDeletion != nil || pendingDeletion != nil
    }

    /// Сохранить новое имя. Пустое, длиннее 40 знаков или как у другой расстановки — поле остаётся с объяснением, набранное не
    /// пропадает; то же имя — просто закрыть поле.
    public func commitRename() {
        guard let id = renamingArrangement else { return }
        let name = arrangementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = Self.renameProblem(name, id: id, among: arrangements) {
            show((problem, .attention))
            return
        }
        renamingArrangement = nil
        guard arrangements.first(where: { $0.id == id })?.name != name else { return }
        spawn { model in
            let result = await model.windows.renameArrangement(id, to: name)
            if !result.isSuccess { model.show(ActionMessages.text(for: result, subject: .arrangement)) }
            await model.reloadProfiles()
        }
    }

    /// «Сохранить» из кнопки. Сразу после «Переименовать» нажатие не принимается: «Сохранить» встаёт на место «Переименовать», и
    /// второй щелчок двойного закрыл бы поле, не дав набрать имя. Return в поле сохраняет сразу (`commitRename`).
    public func commitRenameTapped() {
        guard isAnswerable(since: renamingArrangementSince) else { return }
        commitRename()
    }

    /// Чем плохо имя (текст для владельца); `nil` — годится.
    static func renameProblem(_ name: String, id: String, among list: [ArrangementInfo]) -> String? {
        if name.isEmpty { return "Впишите имя" }
        if name.count > maximumArrangementName { return "Имя — не длиннее \(maximumArrangementName) знаков" }
        if list.contains(where: { $0.id != id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) {
            return "«\(name)» уже есть — нужно другое имя"
        }
        return nil
    }

    // MARK: Удаление (с подтверждением в строке)

    public func requestArrangementDeletion(_ id: String) {
        guard arrangements.contains(where: { $0.id == id }), activity == nil else { return }
        renamingArrangement = nil
        pendingArrangementDeletion = id
    }

    public func cancelArrangementDeletion() {
        pendingArrangementDeletion = nil
    }

    public var canConfirmArrangementDeletion: Bool {
        pendingArrangementDeletion != nil && activity == nil
    }

    /// Подтверждённое удаление; раньше `confirmationDelay` после вопроса «да» не принимается (двойной щелчок по корзине). Удалили
    /// выбранный — итог говорит, какой выбран теперь. Последний удалённый профиль не возвращает предложение взять профили прежних
    /// мониторов, если оно уже решено (`carryOverHandled`).
    public func confirmArrangementDeletion() async {
        guard let id = pendingArrangementDeletion, activity == nil, isAnswerable(since: pendingArrangementDeletionSince) else { return }
        let item = arrangements.first(where: { $0.id == id })
        pendingArrangementDeletion = nil
        activity = .deleting
        defer { activity = nil }
        let result = await windows.deleteArrangement(id)
        await reloadProfiles()
        if result.isSuccess {
            var text = item.map { "Удалила профиль «\($0.name)»" } ?? "Удалила профиль"
            if item?.isActive == true {
                if let now = activeArrangement { text += " · теперь «\(now.name)»" }
                preview = nil  // «Что изменится» считалось по удалённому
                lastMissing = []  // итог «Вернуть» был про удалённый профиль
            }
            show((text, .neutral))
        } else {
            show(ActionMessages.text(for: result, subject: .arrangement))
        }
        await reloadCanvas()
    }

    public func confirmArrangementDeletionTapped() {
        spawn { await $0.confirmArrangementDeletion() }
    }

    /// Вопросы профилей, оставшиеся без своей строки (профиль удалили, набор экранов сменился), снимаются: иначе, вернувшись, строка
    /// показала бы старый вопрос, и «Удалить» сработало бы сразу — защита от двойного щелчка давно истекла. Набор сменился — и итог
    /// прежнего «Вернуть» («Не вернула N окон») уже про другие мониторы.
    func dropStaleArrangementQuestions(previousSet: String?) {
        let setChanged = previousSet != currentWindows?.setID
        if setChanged, !lastMissing.isEmpty { lastMissing = [] }
        if let id = pendingArrangementDeletion, setChanged || !arrangements.contains(where: { $0.id == id }) {
            pendingArrangementDeletion = nil
        }
        if let id = renamingArrangement, setChanged || !arrangements.contains(where: { $0.id == id }) {
            renamingArrangement = nil
        }
    }

    // MARK: Разрешение экрана

    /// Менять разрешение можно на подтверждённом полном наборе, который стоит как запомнено: новое положение мониторов набора строится
    /// из запомненного, и слой экранов иначе откажет. Иначе список погашен, а почему — подсказкой при наведении (`modeUnavailableReason`).
    /// Видимой строки под списком нет: «Сначала «Запомнить»» повторялось на каждой карточке, а что нажать, и так говорят состояние и
    /// заметная кнопка страницы (владелец 07.11.2026).
    public var canSetMode: Bool { modeLock == nil }

    /// Почему список разрешений погашен; `nil` — можно выбирать.
    public var modeUnavailableReason: String? {
        guard let lock = modeLock else { return nil }
        switch lock {
        case .displaysBusy, .assembling, .layerDown: return layoutHint ?? "Мониторы ещё подключаются"
        case .waitingForMonitors: return "Подключены не все мониторы"
        case .nothingSaved: return "Сначала нажмите «Запомнить»"
        case .differs: return "Мониторы стоят не так — сначала «Вернуть» или «Запомнить»"
        case .notConfirmed: return "Сначала нажмите «Вернуть»"
        }
    }

    /// Почему разрешение сейчас не поставить.
    enum ModeLock: Equatable {
        /// Мониторы меняются или их положение пишется.
        case displaysBusy
        /// Набор собирается: ждём недостающий монитор.
        case assembling
        /// Часть программы, что следит за мониторами, не работает.
        case layerDown
        /// Подключены не все мониторы набора.
        case waitingForMonitors
        /// Для набора ничего не запомнено.
        case nothingSaved
        /// Мониторы стоят не так, как запомнено.
        case differs
        /// Положение мониторов не подтвердилось.
        case notConfirmed
    }

    var modeLock: ModeLock? {
        guard availability.saveLayout else {
            guard displayState.status.isBusy else { return .layerDown }
            if case .assembling = displayState.status { return .assembling }
            return .displaysBusy
        }
        guard displayState.hasProfile else { return .nothingSaved }
        guard displayState.setIsComplete else { return .waitingForMonitors }
        switch displayState.status {
        case .idle, .applied: return nil
        case .differs: return .differs
        case .degraded: return .notConfirmed
        default: return .displaysBusy
        }
    }

    /// По чему видно, что варианты разрешений устарели: какие экраны подключены и какого они размера (разрешение сменили в «Системных
    /// настройках», панель пришла позже остальных).
    var modeOptionsKeyNow: [SlotID: CGSize] {
        Dictionary(canvas.monitors.filter { $0.presence == .active }.map { ($0.slot, $0.bounds.size) }, uniquingKeysWith: { first, _ in first })
    }

    /// Перечитать разрешения подключённых экранов.
    func reloadModeOptions() async {
        let key = modeOptionsKeyNow
        var options: [SlotID: [DisplayModeOption]] = [:]
        for monitor in canvas.monitors where monitor.presence == .active {
            let list = await displays.modeOptions(for: monitor.slot)
            if !list.isEmpty { options[monitor.slot] = list }
        }
        guard !Task.isCancelled else { return }
        modeOptionsKey = key
        if options != modeOptions { modeOptions = options }
    }

    /// Варианты разрешений перечитываются, когда окно открыто и экраны сменились (подключились, сменили размер).
    func reloadModeOptionsIfStale() {
        guard isWindowVisible, modeOptionsKey != modeOptionsKeyNow else { return }
        background { await $0.reloadModeOptions() }
    }

    func setMode(_ optionID: String, for slot: SlotID) async {
        let option = modeOptions[slot]?.first(where: { $0.id == optionID })
        guard option?.isCurrent != true else { return }
        let name = canvas.monitor(for: slot)?.name ?? slot.rawValue
        changingModeSlot = slot
        defer { changingModeSlot = nil }
        let result = await displays.setMode(optionID, for: slot)
        show(ActionMessages.modeSet(result, screen: name, option: option))
        // Раскладка набора переписана — «Что изменится» считалось по прежней.
        if result.isSuccess { preview = nil }
        await reloadCanvas()
        await reloadModeOptions()
        await reloadProfiles()
    }
}
