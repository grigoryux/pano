import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Верх страницы и «Профили» (решение владельца 09.11.2026): что крупно сказано наверху — вопрос системы, предложение взять прежние профили
// или что с выбранным; список «Не вернула N окон» после «Вернуть», «куда встанут окна», пока мышь над «Вернуть», нажатие на карточку, её
// меню «···», поле «Новый профиль» и «Запомненные мониторы» для «Настроек». Всё — производное от состояния модели или короткие задачи без
// собственных решений: решают чистые функции рядом (`DeskHeadline`, `ProfileStatusLine`, `SystemBanner`, `MissingWindowsPresenter`,
// `RememberedMonitors`).
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Что крупно сказано наверху

    /// Крупная строка наверху страницы: вопрос системы, предложение или состояние выбранного профиля — всегда одно.
    public var headline: DeskHeadline {
        DeskHeadline.make(banner: systemBanner, offer: carryOverPrompt, line: profileStatus)
    }

    /// «Всё на месте», «2 окна не на месте» — что с выбранным профилем; профилей нет — «Профилей пока нет». Окна не на своих местах
    /// считаются, только пока окно открыто (как у строки состояния): тогда слой окон следит за столами, и число свежее.
    public var profileStatus: ProfileStatusLine {
        let returning = activity == .restoringAll || activity == .applyingArrangement
        return ProfileStatusLine.make(
            status: status, profile: activeArrangement?.name,
            misplacedWindows: isWindowVisible ? canvas.desks.misplacedOnOpenDesktops : 0, returning: returning, now: now, timeZone: timeZone)
    }

    /// Вопрос системы — один за раз; нет вопроса — `nil`.
    public var systemBanner: SystemBanner? {
        SystemBanner.make(
            status, now: now, timeZone: timeZone, autoRestore: settings.autoRestore, missing: missingScreen, setup: displayLinkSetup,
            duplicate: duplicateScreen, appName: appName)
    }

    // MARK: «Не вернула N окон»

    /// Свернуть список «Не вернула N окон» («Скрыть»).
    public func dismissLastMissing() {
        lastMissing = []
    }

    // MARK: Карточка профиля

    /// Нажатие на карточку профиля: открыто меню «···» — закрыть его (нажатие мимо меню); только что закрылось — второй щелчок двойного
    /// по его пункту ничего не включает; иначе — профиль целиком (`.applyArrangement`).
    public func tapProfileCard(_ id: String) {
        if profileMenu != nil {
            closeProfileMenu()
            return
        }
        if profileMenuClosedAt != nil, !isAnswerable(since: profileMenuClosedAt) { return }
        perform(.applyArrangement(id))
    }

    /// «···» на карточке: открыть меню этого профиля (повторное нажатие — закрыть). Поле «Новый профиль» и поле имени закрываются: на
    /// странице что-то одно (и Esc достаётся одному).
    public func toggleProfileMenu(_ id: String) {
        if profileMenu == id {
            closeProfileMenu()
            return
        }
        guard arrangements.contains(where: { $0.id == id }) else { return }
        pendingArrangementDeletion = nil
        newProfileOpen = false
        renamingArrangement = nil
        profileMenu = id
    }

    /// Закрыть меню «···»: недоспрошенное «Удалить профиль?» снимается вместе с ним.
    public func closeProfileMenu() {
        guard let id = profileMenu else { return }
        if pendingArrangementDeletion == id { pendingArrangementDeletion = nil }
        profileMenu = nil
        profileMenuClosedAt = time.now()
    }

    /// «Запомнить сюда, как всё стоит сейчас» из меню.
    public func rememberIntoFromMenu(_ id: String) {
        closeProfileMenu()
        perform(.rememberInto(id))
    }

    /// «Переименовать…» из меню: поле имени — прямо на карточке.
    public func renameFromMenu(_ id: String) {
        closeProfileMenu()
        beginRename(id)
    }

    // MARK: «Новый профиль»

    /// Почему «Новый профиль» сейчас не создать (подпись на его карточке и подсказка); `nil` — можно. Без доступа к окнам профиль был бы
    /// пустым; иначе — то же, что мешает «Запомнить» (второй вход не решён, мониторы меняются, …).
    public var newProfileHint: String? {
        guard !canSaveNewArrangement else { return nil }
        if permission != .granted { return "Нужен доступ к окнам — без него профиль был бы пустым" }
        return layoutHint ?? "Подождите пару секунд"
    }

    /// Нажатие на карточку «Новый профиль»: поле имени прямо в ней. Меню «···» и поле имени другой карточки закрываются.
    public func beginNewProfile() {
        guard canSaveNewArrangement, activity == nil else { return }
        if profileMenu != nil { closeProfileMenu() }
        renamingArrangement = nil
        pendingArrangementDeletion = nil
        newProfileDraft = ""
        newProfileOpen = true
    }

    public func cancelNewProfile() {
        newProfileOpen = false
        newProfileDraft = ""
    }

    /// «Создать» (или Return в поле): имя годится (пустое — по порядку) — создать профиль из того, как всё стоит сейчас; нет — поле
    /// остаётся, а почему — сказано под ним (`newProfileNameProblem`).
    public func commitNewProfile() {
        guard newProfileOpen, newProfileNameProblem(newProfileDraft) == nil else { return }
        let name = newProfileDraft
        newProfileOpen = false
        newProfileDraft = ""
        perform(.createProfile(name: name))
    }

    // MARK: «Запомненные мониторы»

    /// Строки «Запомненных мониторов» в «Настройках»: понятное имя, отличие, подключены ли сейчас или когда запомнены, сколько профилей.
    public var rememberedMonitors: [RememberedMonitorsRow] {
        RememberedMonitors.rows(profiles, now: now, timeZone: timeZone)
    }

    // MARK: Куда встанут окна — пока мышь над «Вернуть»

    /// Сколько мышь должна пробыть над «Вернуть», прежде чем считать, куда встанут окна: пролёт мимо кнопки окна не опрашивает.
    static let returnPreviewDelay: Duration = .milliseconds(300)

    /// Мышь над «Вернуть»: через короткую паузу — разница положения мониторов и сухой прогон окон (то же, что было «Что изменится»), схема
    /// показывает, куда встанут окна. Ничего не делает, пока идёт действие, мониторы или окна в движении, сравнивать не с чем, и когда
    /// «куда встанут окна» уже показано.
    public func beginReturnPreview() {
        guard started, returnPreviewTask == nil, preview == nil, activity == nil, availability.previewChanges,
              !windowState.status.isBusy
        else { return }
        // Прежний прогон (мышь ушла и вернулась) ещё идёт у слоя окон — новый ждёт его: иначе слой ответил бы «возврат уже идёт».
        let previous = returnPreviewInFlight
        let task = Task { [weak self] in
            await previous?.value
            await self?.runReturnPreview()
        }
        returnPreviewTask = task
        returnPreviewInFlight = task
        Task { [weak self] in
            await task.value
            guard let self else { return }
            if self.returnPreviewTask == task { self.returnPreviewTask = nil }
            if self.returnPreviewInFlight == task { self.returnPreviewInFlight = nil }
        }
    }

    /// Мышь ушла с «Вернуть»: ещё не посчитанное не показывается, показанное наведением — убирается (открытое кнопкой «Что изменится» —
    /// нет).
    public func endReturnPreview() {
        returnPreviewTask?.cancel()
        returnPreviewTask = nil
        guard previewFromHover else { return }
        previewFromHover = false
        preview = nil
    }

    /// Пауза, потом прогон; ушла мышь или нажали что-то другое, пока считалось, — результат не показываем.
    private func runReturnPreview() async {
        do { try await time.sleep(Self.returnPreviewDelay) } catch { return }
        guard !Task.isCancelled, activity == nil, availability.previewChanges else { return }
        let fresh = await computePreview()
        guard !Task.isCancelled, activity == nil else { return }
        previewFromHover = true
        preview = fresh
        // Состояния призраков («сдвину», «на месте») обновил этот же прогон.
        await reloadCanvas()
    }

    /// Перед действием по нажатию: ещё не начатый прогон «куда встанут окна» снимается, начатый — дожидается (слой окон держит его до
    /// конца и иначе ответил бы на «Вернуть» «возврат уже идёт»).
    func settleReturnPreview() async {
        returnPreviewTask?.cancel()
        returnPreviewTask = nil
        await returnPreviewInFlight?.value
    }
}
