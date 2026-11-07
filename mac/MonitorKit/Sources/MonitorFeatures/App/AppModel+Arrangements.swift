import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Несколько расстановок окон на один набор экранов (решение владельца 21.10.2026): «Работа», «Монтаж» — разные положения окон
// по рабочим столам для тех же мониторов. Выбранную возвращают «Вернуть» и «Возвращать после сна», «Запомнить» обновляет выбранную,
// «Запомнить как новую» добавляет ещё одну. Нажатие на капсулу — целиком (решение владельца 07.11.2026): другую выбрать и поставить
// всё, как в ней (мониторы, если стоят не так, затем окна), выбранную — то же, что «Вернуть».
// Новые мониторы с теми же местами (новый тройной монитор) — другой набор: расстановки прежних мониторов переносятся одной кнопкой
// «Перенести» или нажатием на их серую капсулу (перенести и сразу включить её).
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

    /// «Запомнить как новую»: как «Запомнить», но окна нужны обязательно (без права расстановка была бы пустой).
    public var canSaveNewArrangement: Bool { availability.remember && permission == .granted }

    /// Капсулу расстановки можно нажать (`ActionAvailability.applyArrangement`): доступ к окнам, полный набор, окна набора записаны, слой
    /// окон не занят (пока он сам возвращает окна после сна, нажатие подождёт).
    public var canApplyArrangement: Bool { availability.applyArrangement }

    /// Почему капсулу сейчас не нажать (подсказка у капсул); `nil` — можно.
    public var applyArrangementHint: String? {
        guard !canApplyArrangement else { return nil }
        return windowsHint ?? layoutHint ?? "Подождите пару секунд"
    }

    /// Имя новой расстановки: по порядку («Третья»), первое свободное — так же считает слой окон.
    func nextArrangementName() -> String {
        ArrangementNames.next(taken: arrangements.map(\.name))
    }

    // MARK: Капсулы в шапке окна

    /// Капсулы расстановок для шапки окна (их же — копия шапки в тестах и панель из строки меню): расстановки этого набора — нажатие
    /// ставит всё, как в ней; у новых мониторов своих нет, а у прежних есть — их серые капсулы (нажатие переносит и включает). Ни тех ни
    /// других — `nil`: первую расстановку создаёт «Запомнить».
    public var arrangementStrip: ArrangementStrip? {
        if let source = carryOverSource {
            let chips = source.arrangements.map { item in
                ArrangementStrip.Chip(
                    id: item.id, name: item.name, isActive: item.isActive, windows: item.windows, desktops: item.desktops,
                    command: .carryOverArrangements(from: source.setID, apply: item.id))
            }
            return ArrangementStrip(
                source: .predecessor(setID: source.setID), chips: chips, offersNew: false,
                enabled: availability.carryOver && activity == nil, hint: carryOverHint)
        }
        guard !arrangements.isEmpty else { return nil }
        let chips = arrangements.map { item in
            ArrangementStrip.Chip(
                id: item.id, name: item.name, isActive: item.isActive, windows: item.windows, desktops: item.desktops,
                command: .applyArrangement(item.id))
        }
        return ArrangementStrip(
            source: .current, chips: chips, offersNew: true, enabled: canApplyArrangement && activity == nil, hint: applyArrangementHint)
    }

    // MARK: Нажатие на капсулу

    /// Нажатие на капсулу расстановки — целиком. Другая: выбрать её (не вышло — сказать и остановиться), затем шаги «Вернуть» — мониторы,
    /// если стоят не так, потом окна; мониторы не встали — выбор остаётся, окна не трогаются, итог так и говорит. Выбранная — то же, что
    /// «Вернуть» («Вернула на места»). Второй щелчок двойного по капсуле, которая только что стала выбранной, ничего не запускает.
    func applyArrangement(_ id: String) async {
        guard let item = arrangements.first(where: { $0.id == id }) else { return }
        if item.isActive, let last = arrangementAppliedAt, last.id == id, !isAnswerable(since: last.at) { return }
        applyingArrangement = ArrangementApply(id: id, kind: item.isActive ? .reapplying : .switching)
        defer {
            applyingArrangement = nil
            arrangementAppliedAt = (id, time.now())
        }
        if !item.isActive {
            let selected = await windows.selectArrangement(id)
            guard selected.isSuccess else {
                show(ActionMessages.text(for: selected, subject: .arrangement))
                await reloadProfiles()
                return
            }
            await reloadProfiles()
            preview = nil  // «Что изменится» считалось по прежней расстановке
        }
        let steps = await restoreSteps()
        if item.isActive {
            show(ActionMessages.restored(
                layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, autoRestore: settings.autoRestore))
        } else {
            show(ActionMessages.switched(
                layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, name: item.name, autoRestore: settings.autoRestore))
        }
        preview = nil
        await reloadCanvas()
    }

    // MARK: Перенос с прежних мониторов

    /// Чьи расстановки предложить подключённым мониторам («Перенести»): у этого набора своих нет, а у прежнего (≥ 2 общих места внешних
    /// мониторов) есть. Только у набора, новому для окон: мониторы ещё не запомнены (`.noProfile`), или слой окон подтвердил набор, у
    /// которого расстановок нет — мониторы уже запомнены, а перенос не удался или ещё идёт (повторить можно), или к прежним мониторам
    /// добавился лишний (телевизор: окна такого набора лежат под своим ключом, и прежние капсулы — серыми, переносом). Пока мониторы в
    /// движении и пока не решено про второй вход монитора — `nil`.
    public var carryOverSource: CarryOverSource? {
        guard !displayState.status.isBusy, undecidedDuplicate == nil, arrangements.isEmpty else { return nil }
        guard displayState.status == .noProfile || windowState.confirmedSetID != nil else { return nil }
        return CarryOver.source(
            connected: canvas.monitors, candidates: windowProfiles, excluding: windowState.confirmedSetID ?? currentWindows?.setID)
    }

    /// «Перенести» можно нажать: есть чьи расстановки переносить и это сейчас доступно.
    public var canCarryOver: Bool { carryOverSource != nil && availability.carryOver }

    /// Почему расстановки прежних мониторов сейчас не перенести (подсказка у «Перенести» и серых капсул); `nil` — можно.
    public var carryOverHint: String? {
        guard !availability.carryOver else { return nil }
        return ActionHints.carryOver(status: status, context: actionContext, missing: missingScreen, duplicate: undecidedDuplicateName)
            ?? "Подождите пару секунд"
    }

    /// «Перенести» (`apply == nil`) или серая капсула (`apply` — нажатая): мониторы ещё не запомнены — запомнить (запомненные не
    /// переписываем) → покой мониторов → подтверждение набора слоем окон → перенос. С капсулы — сразу и включить её: шаги «Вернуть»
    /// (окна перенесены только что, и состояние «окна есть» может ещё не прийти — `windowsKnown`).
    func carryOver(from setID: String, apply: String?) async {
        let source = windowProfiles.first { $0.setID == setID }?.arrangements ?? carryOverSource?.arrangements ?? []
        applyingArrangement = ArrangementApply(id: apply ?? setID, kind: .carryingOver)
        defer { applyingArrangement = nil }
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
        let adopted = await windows.adoptArrangements(from: setID, selecting: apply)
        await reloadProfiles()
        guard adopted.kind == .done else {
            show(ActionMessages.notCarriedOver(adopted))
            await reloadCanvas()
            return
        }
        guard let apply else {
            show(ActionMessages.carriedOver(names: source.map(\.name), count: adopted.count))
            await reloadCanvas()
            return
        }
        let active = activeArrangement?.id
        if let active { applyingArrangement = ArrangementApply(id: active, kind: .carryingOver) }
        let steps = await restoreSteps(windowsKnown: true)
        if let active { arrangementAppliedAt = (active, time.now()) }
        let name = source.first { $0.id == apply }?.name ?? activeArrangement?.name ?? ""
        show(ActionMessages.carriedOverAndApplied(
            name: name, layout: steps.layout, windows: steps.windows, windowsSkipped: steps.skipped, autoRestore: settings.autoRestore))
        preview = nil
        await reloadCanvas()
    }

    /// «Запомнить как новую»: раскладка экранов (она общая для расстановок набора), затем окна — новой расстановкой.
    func saveNewArrangement() async {
        let name = nextArrangementName()
        let layout = await displays.saveCurrentLayout()
        guard layout.isSuccess else {
            show(ActionMessages.text(for: layout, subject: .layout))
            return
        }
        await waitUntilDisplaysCalm()
        let result = await windows.saveNewArrangement(named: name)
        show(ActionMessages.arrangementSaved(result, name: name))
        preview = nil
        await reloadProfiles()
        await reloadCanvas()
    }

    // MARK: Переименование

    /// Самое длинное имя расстановки (столько же пускает слой окон).
    public static let maximumArrangementName = 40

    /// Начать переименование: в строке расстановки появляется поле с нынешним именем.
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
    /// выбранную — итог говорит, какая выбрана теперь.
    public func confirmArrangementDeletion() async {
        guard let id = pendingArrangementDeletion, activity == nil, isAnswerable(since: pendingArrangementDeletionSince) else { return }
        let item = arrangements.first(where: { $0.id == id })
        pendingArrangementDeletion = nil
        activity = .deleting
        defer { activity = nil }
        let result = await windows.deleteArrangement(id)
        await reloadProfiles()
        if result.isSuccess {
            var text = item.map { "Удалила расстановку «\($0.name)»" } ?? "Удалила расстановку"
            if item?.isActive == true {
                if let now = activeArrangement { text += " · теперь «\(now.name)»" }
                preview = nil  // «Что изменится» считалось по удалённой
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

    /// Вопросы расстановок, оставшиеся без своей строки (расстановку удалили, набор экранов сменился), снимаются: иначе, вернувшись,
    /// строка показала бы старый вопрос, и «Удалить» сработало бы сразу — защита от двойного щелчка давно истекла.
    func dropStaleArrangementQuestions(previousSet: String?) {
        let setChanged = previousSet != currentWindows?.setID
        if let id = pendingArrangementDeletion, setChanged || !arrangements.contains(where: { $0.id == id }) {
            pendingArrangementDeletion = nil
        }
        if let id = renamingArrangement, setChanged || !arrangements.contains(where: { $0.id == id }) {
            renamingArrangement = nil
        }
    }

    // MARK: Разрешение экрана

    /// Менять разрешение можно на подтверждённом полном наборе, который стоит как запомнено: новое положение мониторов набора строится
    /// из запомненного, и слой экранов иначе откажет. Иначе список погашен, а почему — подсказкой (`modeUnavailableReason`) и короткой
    /// строкой под списком (`modeUnavailableShortReason`).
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

    /// То же коротко — видимой строкой под погашенным списком, только когда есть что сделать: «Сначала «Запомнить»», «Сначала
    /// «Вернуть»». Ждём монитор, мониторы меняются, программа не следит — это уже говорит заголовок страницы, а строка под каждым
    /// списком повторяла бы его на трёх карточках сразу (полная причина — подсказкой при наведении на список).
    public var modeUnavailableShortReason: String? {
        guard let lock = modeLock else { return nil }
        switch lock {
        case .displaysBusy, .assembling, .waitingForMonitors, .layerDown: return nil
        case .nothingSaved: return "Сначала «Запомнить»"
        case .differs, .notConfirmed: return "Сначала «Вернуть»"
        }
    }

    /// Почему разрешение сейчас не поставить — одно решение для подсказки и для короткой строки.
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
