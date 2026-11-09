import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Блок «Профили» на странице (решение владельца 09.11.2026): строка состояния выбранного профиля, полоса системного вопроса над ним,
// список «Не вернула N окон» после «Вернуть», «куда встанут окна», пока мышь над «Вернуть», и «Запомненные мониторы» для «Настроек».
// Всё — производное от состояния модели или короткие задачи без собственных решений: решают чистые функции рядом (`ProfileStatusLine`,
// `SystemBanner`, `MissingWindowsPresenter`, `RememberedMonitors`).
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Строка состояния и полоса вопроса

    /// «Включён «Работа» · всё на месте» — что с выбранным профилем; профилей нет — «У этих мониторов пока нет профилей». Окна не на своих
    /// местах считаются, только пока окно открыто (как у строки состояния): тогда слой окон следит за столами, и число свежее.
    public var profileStatus: ProfileStatusLine {
        let returning = activity == .restoringAll || activity == .applyingArrangement
        return ProfileStatusLine.make(
            status: status, profile: activeArrangement?.name,
            misplacedWindows: isWindowVisible ? canvas.desks.misplacedOnOpenDesktops : 0, returning: returning)
    }

    /// Полоса системного вопроса над профилями — одна за раз; нет вопроса — `nil`.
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
