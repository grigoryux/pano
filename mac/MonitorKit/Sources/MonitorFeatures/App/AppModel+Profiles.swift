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
    public var headline: DeskHeadline { headline(in: .page) }

    /// Та же крупная строка в панели из строки меню.
    public var panelHeadline: DeskHeadline { headline(in: .panel) }

    private func headline(in place: HeadlinePlace) -> DeskHeadline {
        DeskHeadline.make(banner: systemBanner(in: place), offer: carryOverPrompt, line: profileStatus, place: place)
    }

    /// «Всё на месте», «2 окна не на месте» — что с выбранным профилем; профилей нет — «Профилей пока нет». Окна не на своих местах
    /// считаются, только пока стол показан (как у строки состояния): тогда слой окон следит за столами, и число свежее.
    public var profileStatus: ProfileStatusLine {
        ProfileStatusLine.make(
            status: status, profile: activeArrangement?.name, misplacedWindows: shownMisplacedWindows, returning: isReturning,
            autoRestore: settings.autoRestore, now: now, timeZone: timeZone)
    }

    /// Идёт возврат по нажатию: «Вернуть» или карточка профиля.
    private var isReturning: Bool { activity == .restoringAll || activity == .applyingArrangement }

    /// «Запомнить» и «Вернуть» справа наверху страницы. Профилей у этих мониторов нет — кнопок тоже: запоминает карточка «Новый профиль». Но
    /// положение мониторов запомнено и без профилей: стоят не так — «Вернуть» здесь (и остаётся на месте, пока возвращает).
    var showsMainButtons: Bool {
        activeArrangement != nil || profileStatus.main == .restore || activity == .restoringAll
    }

    /// Вопрос системы — один за раз; нет вопроса — `nil`.
    public var systemBanner: SystemBanner? { systemBanner(in: .page) }

    private func systemBanner(in place: HeadlinePlace) -> SystemBanner? {
        // Мониторы по «Вернуть» двигает сама PANO, и слой экранов сперва ждёт тишины: «Мониторы подключаются…» сказало бы неправду — крупно
        // стоит «Возвращаю на места…».
        if isReturning, status == .settling { return nil }
        return SystemBanner.make(
            status, now: now, timeZone: timeZone, autoRestore: settings.autoRestore, missing: missingScreen, setup: displayLinkSetup,
            duplicate: duplicateScreen, appName: appName, place: place)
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

    /// Почему «Новый профиль» сейчас не создать (подпись на его карточке, одной строкой, и подсказка); `nil` — можно. Без доступа к окнам
    /// профиль был бы пустым: подпись называет шаг, а почему он нужен, крупно сказано наверху страницы. Иначе — то же, что мешает
    /// «Запомнить» (второй вход не решён, мониторы меняются, …).
    public var newProfileHint: String? {
        guard !canSaveNewArrangement else { return nil }
        switch permission {
        case .notGranted: return "Сначала выдайте доступ к окнам"
        case .grantedToEarlierBuild: return "Сначала включите доступ заново"
        case .granted, .unknown: return layoutHint ?? "Подождите пару секунд"
        }
    }

    /// Профилей ещё нет, и ничего другого страница не просит: «+» на карточке цветом акцента — следующий шаг. Если наверху своя синяя кнопка
    /// («Взять», «Выдать доступ…», «Вернуть»), «+» спокойный: синий призыв на странице один.
    var newProfileIsNextStep: Bool {
        guard arrangements.isEmpty, newProfileHint == nil else { return false }
        let headline = headline
        return headline.primary == nil && headline.main == nil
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

    /// Сколько мышь должна пробыть над «Вернуть», прежде чем окна макета поедут: пролёт мимо кнопки макет не дёргает.
    static let returnGlideDelay: Duration = .milliseconds(120)
    /// …и прежде чем считать заново, куда они встанут: пролёт мимо кнопки окна не опрашивает.
    static let returnPreviewDelay: Duration = .milliseconds(300)

    /// Окна макета стоят там, куда их вернут, а не там, где они сейчас.
    public var stageShowsReturned: Bool { stageReturn != nil || preview != nil }

    /// Мышь над «Вернуть»: почти сразу окна макета едут на свои места — их знает последний план слоя окон (по нему и рамки), а через короткую
    /// паузу разница положения мониторов и сухой прогон окон (то же, что было «Что изменится») поправляют показанное. Ничего не делает, пока
    /// идёт действие, мониторы или окна в движении, сравнивать не с чем, и когда «куда встанут окна» уже показано.
    public func beginReturnPreview() {
        guard started, returnPreviewTask == nil, preview == nil, activity == nil, availability.previewChanges,
              !windowState.status.isBusy
        else { return }
        // Прежний прогон (мышь ушла и вернулась) ещё идёт у слоя окон — новый ждёт его: иначе слой ответил бы «возврат уже идёт».
        let previous = returnPreviewInFlight
        let task = Task { [weak self] in
            guard let began = await self?.glideOnHover() else { return }
            await previous?.value
            await self?.runReturnPreview(since: began)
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
    /// нет). «Вернуть» уже нажали — окна макета остаются на местах: их держит само действие.
    public func endReturnPreview() {
        returnPreviewTask?.cancel()
        returnPreviewTask = nil
        if stageReturn == .hovering { stageReturn = nil }
        guard previewFromHover else { return }
        previewFromHover = false
        preview = nil
    }

    /// Короткая пауза — и окна макета едут; `nil` — мышь ушла раньше или нажали что-то другое. Иначе — когда мышь навели.
    private func glideOnHover() async -> Date? {
        let began = time.now()
        do { try await time.sleep(Self.returnGlideDelay) } catch { return nil }
        guard !Task.isCancelled, activity == nil else { return nil }
        stageReturn = .hovering
        return began
    }

    /// Остаток паузы, потом прогон; ушла мышь или нажали что-то другое, пока считалось, — результат не показываем.
    private func runReturnPreview(since began: Date) async {
        let left = Self.returnPreviewDelay - .seconds(time.now().timeIntervalSince(began))
        if left > .milliseconds(1) {
            do { try await time.sleep(left) } catch { return }
        }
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

    // MARK: Снимок стола летит в карточку

    /// «Запомнить» сработало: снимок стола летит с макета в карточку этого профиля — видно, что и куда запомнено. Окно закрыто (нажали в
    /// панели из строки меню) — лететь негде.
    /// - Parameter before: окна на картинке карточки до «Запомнить» (новая карточка — пустой стол).
    func flySnapshot(into profileID: String?, before: [ArrangementWindow] = []) {
        guard isWindowVisible, let profileID else { return }
        snapshotCounter += 1
        snapshotFlight = SnapshotFlight(id: snapshotCounter, profileID: profileID, before: before)
    }

    /// Окна на картинке карточки: пока снимок в пути — ещё прежние.
    public func pictureWindows(_ item: ArrangementInfo) -> [ArrangementWindow] {
        guard let flight = snapshotFlight, flight.profileID == item.id, !flight.landed else { return item.windows }
        return flight.before
    }

    /// Снимок лёг на карточку: под ним её картинка становится новой.
    func snapshotLanded(_ id: Int) {
        if snapshotFlight?.id == id { snapshotFlight?.landed = true }
    }

    /// Снимок растворился — или летать не надо («Уменьшить движение»), или негде.
    func snapshotGone(_ id: Int) {
        if snapshotFlight?.id == id { snapshotFlight = nil }
    }
}
