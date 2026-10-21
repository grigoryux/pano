import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Несколько расстановок окон на один набор экранов (решение владельца 21.10.2026): «Работа», «Монтаж» — разные положения окон
// по рабочим столам для тех же мониторов. Выбранную возвращают «Вернуть» и «Возвращать само», «Запомнить» обновляет выбранную,
// «Запомнить как новую» добавляет ещё одну. Включить другую — одно нажатие: выбрать и сразу поставить окна, как в ней.
// И выбор разрешения экрана: ставится и сразу запоминается в раскладке набора.
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Расстановки подключённого набора

    /// Набор экранов, подключённый сейчас, — ровно один (`ProfileRow.isCurrent`: тот, по которому работает слой окон). «Подходящих»
    /// наборов (все их экраны подключены) бывает несколько: меньший набор на большом.
    public var currentProfile: ProfileRow? { profiles.first(where: \.isCurrent) }

    /// Расстановки подключённого набора по порядку создания; пусто — окна набора не запомнены.
    public var arrangements: [ArrangementInfo] { currentProfile?.windows?.arrangements ?? [] }

    /// Выбранная расстановка подключённого набора.
    public var activeArrangement: ArrangementInfo? { arrangements.first(where: \.isActive) }

    /// Имя выбранной расстановки, когда их больше одной: итоги и состояние называют её («Расстановка «Работа» возвращена»).
    /// Одна — без имени: выбирать не из чего.
    public var activeArrangementNameIfMany: String? { arrangements.count > 1 ? activeArrangement?.name : nil }

    /// «Запомнить как новую»: как «Запомнить», но окна нужны обязательно (без права расстановка была бы пустой).
    public var canSaveNewArrangement: Bool { availability.remember && permission == .granted }

    /// Включить другую расстановку — выбрать её и сразу поставить окна, как в ней. Можно тогда же, когда «Применить окна»: есть доступ
    /// к окнам, набор подтверждён и полон, слой окон не занят (пока он сам возвращает окна после сна, выбор подождёт). Экраны при этом
    /// не двигаются: их раскладка у расстановок общая.
    public var canSwitchArrangement: Bool { availability.applyWindows }

    /// Почему другую расстановку сейчас не включить (подсказка у капсул); `nil` — можно.
    public var switchArrangementHint: String? {
        guard !canSwitchArrangement else { return nil }
        return windowsHint ?? layoutHint ?? "Сейчас окна не поставить — подождите несколько секунд"
    }

    /// Имя новой расстановки: «Расстановка N» — первое свободное (так же считает слой окон).
    func nextArrangementName() -> String {
        let taken = Set(arrangements.map(\.name))
        var number = arrangements.count + 1
        while taken.contains("Расстановка \(number)") { number += 1 }
        return "Расстановка \(number)"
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

    /// Включить расстановку: выбрать её и поставить окна, как в ней (как «Применить окна»: экраны не трогаются — их раскладка у
    /// расстановок общая). Итог называет включённую расстановку.
    func switchArrangement(_ id: String) async {
        guard let name = arrangements.first(where: { $0.id == id })?.name else { return }
        switchingArrangementID = id
        defer { switchingArrangementID = nil }
        let selected = await windows.selectArrangement(id)
        guard selected.isSuccess else {
            show(ActionMessages.text(for: selected, subject: .arrangement))
            await reloadProfiles()
            return
        }
        await reloadProfiles()
        let report = await windows.restoreNow(dryRun: false)
        show(ActionMessages.switched(report, name: name, autoRestore: settings.autoRestore))
        // «Что изменится» считалось по прежней расстановке.
        preview = nil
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
        if name.isEmpty { return "Имя расстановки не может быть пустым" }
        if name.count > maximumArrangementName { return "Имя длиннее \(maximumArrangementName) знаков — сократите его" }
        if list.contains(where: { $0.id != id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) {
            return "Расстановка «\(name)» уже есть — выберите другое имя"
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
            var text = "Расстановка" + (item.map { " «\($0.name)»" } ?? "") + " удалена"
            if item?.isActive == true {
                if let now = activeArrangement { text += " · выбрана «\(now.name)»" }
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
        let setChanged = previousSet != currentProfile?.id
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
        case .displaysBusy, .assembling, .layerDown: return layoutHint ?? "Мониторы ещё меняются — подождите несколько секунд"
        case .waitingForMonitors: return "Подключены не все мониторы набора — подождите, пока подключатся все"
        case .nothingSaved: return "Сначала «Запомнить»: разрешение запоминается вместе с положением этих мониторов"
        case .differs: return "Мониторы стоят не так, как запомнено: сначала «Вернуть» (или «Запомнить», если так и надо)"
        case .notConfirmed: return "Положение мониторов не удалось подтвердить: сначала «Вернуть»"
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
