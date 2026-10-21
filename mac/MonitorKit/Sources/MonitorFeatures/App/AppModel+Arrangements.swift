import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Несколько расстановок окон на один набор экранов (решение владельца 21.10.2026): «Работа», «Монтаж» — разные положения окон
// по рабочим столам для тех же мониторов. Выбранную возвращают «Вернуть» и «Возвращать само», «Запомнить» обновляет выбранную,
// «Запомнить как новую» добавляет ещё одну. Включить другую — одно нажатие: выбрать и сразу вернуть окна, как в ней.
// И выбор разрешения экрана: ставится и сразу запоминается в раскладке набора.
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Расстановки подключённого набора

    /// Набор экранов, подключённый сейчас (его строка в списке профилей).
    public var currentProfile: ProfileRow? { profiles.first(where: \.isCurrent) }

    /// Расстановки подключённого набора по порядку создания; пусто — окна набора не запомнены.
    public var arrangements: [ArrangementInfo] { currentProfile?.windows?.arrangements ?? [] }

    /// Выбранная расстановка подключённого набора.
    public var activeArrangement: ArrangementInfo? { arrangements.first(where: \.isActive) }

    /// «Запомнить как новую»: как «Запомнить», но окна нужны обязательно (без права расстановка была бы пустой).
    public var canSaveNewArrangement: Bool { availability.remember && permission == .granted }

    /// Включить другую расстановку: слой окон работает и набор подтверждён (так же, как для «Вернуть»).
    public var canSwitchArrangement: Bool { availability.restore || availability.applyWindows }

    /// Имя новой расстановки: «Расстановка N» — первое свободное.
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

    /// Включить расстановку: выбрать её и вернуть окна, как в ней (тот же путь, что у «Вернуть»).
    func switchArrangement(_ id: String) async {
        let name = arrangements.first(where: { $0.id == id })?.name
        let selected = await windows.selectArrangement(id)
        guard selected.isSuccess else {
            show(ActionMessages.text(for: selected, subject: .arrangement))
            await reloadProfiles()
            return
        }
        await reloadProfiles()
        await restoreAll()
        if let banner, let name {
            // Итог «Вернуть» — с именем включённой расстановки: видно, что именно встало.
            show(("«\(name)»: " + banner.text.lowercasedFirstLetter, banner.tone))
        }
    }

    // MARK: Переименование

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

    /// Сохранить новое имя (пустое — отказ без обращения к службе; то же имя — просто закрыть поле).
    public func commitRename() {
        guard let id = renamingArrangement else { return }
        let name = arrangementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            show(("Имя расстановки не может быть пустым", .attention))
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

    /// Подтверждённое удаление; раньше `confirmationDelay` после вопроса «да» не принимается (двойной щелчок по корзине).
    public func confirmArrangementDeletion() async {
        guard let id = pendingArrangementDeletion, activity == nil, isAnswerable(since: pendingArrangementDeletionSince) else { return }
        let name = arrangements.first(where: { $0.id == id })?.name
        pendingArrangementDeletion = nil
        activity = .deleting
        defer { activity = nil }
        let result = await windows.deleteArrangement(id)
        show(result.isSuccess
             ? ("Расстановка" + (name.map { " «\($0)»" } ?? "") + " удалена", .neutral)
             : ActionMessages.text(for: result, subject: .arrangement))
        await reloadProfiles()
        await reloadCanvas()
    }

    public func confirmArrangementDeletionTapped() {
        spawn { await $0.confirmArrangementDeletion() }
    }

    // MARK: Разрешение экрана

    /// Менять разрешение можно, когда слой экранов не занят и набор подтверждён (как «Запомнить» раскладку).
    public var canSetMode: Bool { availability.saveLayout }

    /// Перечитать разрешения подключённых экранов.
    func reloadModeOptions() async {
        var options: [SlotID: [DisplayModeOption]] = [:]
        for monitor in canvas.monitors where monitor.presence == .active {
            let list = await displays.modeOptions(for: monitor.slot)
            if !list.isEmpty { options[monitor.slot] = list }
        }
        guard !Task.isCancelled else { return }
        if options != modeOptions { modeOptions = options }
    }

    func setMode(_ optionID: String, for slot: SlotID) async {
        let option = modeOptions[slot]?.first(where: { $0.id == optionID })
        guard option?.isCurrent != true else { return }
        let name = canvas.monitor(for: slot)?.name ?? slot.rawValue
        let result = await displays.setMode(optionID, for: slot)
        show(ActionMessages.modeSet(result, screen: name, option: option))
        await reloadCanvas()
        await reloadModeOptions()
        await reloadProfiles()
    }
}

extension String {
    /// «Расстановка возвращена» → «расстановка возвращена» (для склейки после имени).
    var lowercasedFirstLetter: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
