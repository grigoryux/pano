import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Подключение мониторов в окне: какой монитор подключён через DisplayLink (картинку сжимает и передаёт по USB программа DisplayLink
// Manager), почему такой монитор после сна приходит позже, и что делать, если программа выключена — «Запустить DisplayLink Manager».
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    /// Кого не хватает в наборе — для «Ждём TriFold-R», «Подключено N из M мониторов» и «„Вернуть“ заработает, когда подключится …».
    /// DisplayLink Manager выключен — тот монитор, что был подключён через DisplayLink (а если таких в этом запуске не видели, но адаптер
    /// подключён и пропал ровно один, — он); иначе по имени, только когда пропал ровно один монитор.
    public var missingScreen: StatusPresenter.MissingScreen? {
        let absent = canvas.monitors.filter(\.isGhost)
        guard !absent.isEmpty else { return nil }
        let viaDisplayLink = absent.filter { $0.link == .displayLink }
        if let driver = canvas.displayLink, driver.isOff,
           let target = viaDisplayLink.first ?? (driver.adapterConnected && absent.count == 1 ? absent.first : nil) {
            return StatusPresenter.MissingScreen(name: target.name, viaDisplayLink: true, displayLinkOff: true)
        }
        guard absent.count == 1, let only = absent.first else { return nil }
        // Пропал ровно один, а вместо него давно подключён безымянный внешний — это он, только не узнанный (запасной паспорт по кабелю).
        return StatusPresenter.MissingScreen(
            name: only.name, viaDisplayLink: only.link == .displayLink, displayLinkOff: false,
            unrecognized: namelessMonitorSettled && !only.isBuiltIn)
    }

    // MARK: Монитор не узнан

    /// Сколько безымянный внешний монитор должен простоять, прежде чем назвать пропавший монитор набора «не узнан»: имя монитора `NSScreen`
    /// присылает чуть позже самого монитора (слой перечитывает набор раз в 0,5–5 с), и при обычном подключении «Выньте и снова вставьте
    /// кабель» мигало бы зря.
    static let namelessMonitorGrace: TimeInterval = 6

    /// Место пропавшего монитора, который на деле подключён, но не узнан: плитка и карточка говорят «не узнан», а не «не подключён».
    public var unrecognizedSlot: SlotID? {
        guard missingScreen?.unrecognized == true else { return nil }
        return canvas.monitors.first(where: \.isGhost)?.slot
    }

    /// Безымянный внешний монитор стоит дольше `namelessMonitorGrace` (по часам модели — как и «Ждём TriFold-R · 7 с»).
    var namelessMonitorSettled: Bool {
        guard let since = namelessMonitorSince else { return false }
        return now.timeIntervalSince(since) >= Self.namelessMonitorGrace
    }

    /// После каждого чтения холста: появился безымянный внешний — отсчёт с первого раза и один тик часов по его истечении (в «Подключено
    /// 3 из 4» секундного тика нет, и сообщение само не сменилось бы); пропал — отсчёт сброшен.
    func updateNamelessMonitor() {
        guard canvas.monitors.contains(where: { $0.presence == .active && $0.nameless }) else {
            namelessMonitorSince = nil
            namelessMonitorTimer?.cancel()
            namelessMonitorTimer = nil
            return
        }
        guard namelessMonitorSince == nil else { return }
        namelessMonitorSince = time.now()
        // Остановленная модель задач не заводит (иначе таймер пережил бы `stop()`).
        guard started else { return }
        namelessMonitorTimer = Task { [weak self] in
            guard let sleep = self?.time.sleep else { return }
            do { try await sleep(.seconds(Self.namelessMonitorGrace)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.refreshClock()
        }
    }

    // MARK: Второй вход монитора

    /// Второй вход монитора, о котором владелец ещё не решил (плитка холста с `duplicateOf`): «Спрятать» или «Это другой монитор» —
    /// команды `.hideDuplicate(slot)` / `.notDuplicate(slot)` с её местом. Пока он есть, «Запомнить» и «Перенести» выключены.
    public var undecidedDuplicate: CanvasMonitor? { canvas.monitors.first(where: \.isUndecidedDuplicate) }

    /// Чей это второй вход — имя оригинала («TriFold-M»): «TriFold-M подключён дважды», «Сначала решите про второй вход TriFold-M».
    public var undecidedDuplicateName: String? {
        guard let duplicate = undecidedDuplicate else { return nil }
        return duplicate.duplicateOf.flatMap { canvas.monitor(for: $0)?.name } ?? duplicate.name
    }

    /// Мониторы, чей второй вход спрятан по решению владельца (видеоповтор): в «Настройках» — «Показать» (`.showDuplicate(slot)` с их местом).
    public var hiddenDuplicateOriginals: [CanvasMonitor] { canvas.monitors.filter(\.hiddenDuplicate) }

    /// «Спрятать»: второй вход становится видеоповтором оригинала насовсем (до 20 с); дальше после сна PANO прячет его сама.
    func hideDuplicate(_ slot: SlotID) async {
        let result = await displays.hideDuplicate(slot)
        show(ActionMessages.duplicateHidden(result))
        if result.isSuccess { preview = nil }
        await reloadCanvas()
        await reloadProfiles()
    }

    /// «Это другой монитор»: решение запоминается, экраны не меняются.
    func notDuplicate(_ slot: SlotID) async {
        let result = await displays.notDuplicate(slot)
        show(ActionMessages.duplicateDistinct(result))
        await reloadCanvas()
        await reloadProfiles()
    }

    /// «Показать»: снять видеоповтор со спрятанного второго входа монитора `originalSlot` и больше его не прятать.
    func showDuplicate(_ originalSlot: SlotID) async {
        let result = await displays.showDuplicate(originalSlot)
        show(ActionMessages.duplicateShown(result))
        if result.isSuccess { preview = nil }
        await reloadCanvas()
        await reloadProfiles()
    }

    // MARK: Настройка DisplayLink

    /// Сколько ждать монитор через DisplayLink, прежде чем подсказать разрешение на запись экрана: после сна он приходит за 11–12 с.
    static let displayLinkPictureGrace: TimeInterval = 30

    /// Шаг настройки монитора через DisplayLink — только когда его адаптер подключён: не установлен (или установщик уже открыт), не
    /// запущен, не показывает картинку. Остальным людям (без DisplayLink) — ничего.
    public var displayLinkSetup: DisplayLinkSetup? {
        guard let link = canvas.displayLink, link.adapterConnected else { return nil }
        if !link.installed { return displayLinkInstallerOpened ? .installerOpened : .notInstalled }
        if !link.running { return .off }
        return displayLinkNoPicture ? .noPicture : nil
    }

    /// После каждого чтения холста: запущенный DisplayLink Manager и подключённый адаптер, а монитора через DisplayLink нет (и нет внешнего
    /// с неизвестным подключением — им мог бы быть он) — отсчёт; дольше `displayLinkPictureGrace` — подсказка про запись экрана. Монитор
    /// уже показывался в этом запуске — разрешение есть, подсказки не будет.
    func updateDisplayLinkPicture() {
        let active = canvas.monitors.filter { $0.presence == .active }
        if active.contains(where: { $0.link == .displayLink }) { displayLinkPictureSeen = true }
        let waiting = !displayLinkPictureSeen
            && canvas.displayLink.map { $0.adapterConnected && $0.installed && $0.running } == true
            && !active.contains { !$0.isBuiltIn && $0.link == .unknown }
        guard waiting else {
            displayLinkNoPictureSince = nil
            if displayLinkNoPicture { displayLinkNoPicture = false }
            return
        }
        let since = displayLinkNoPictureSince ?? time.now()
        displayLinkNoPictureSince = since
        let late = time.now().timeIntervalSince(since) >= Self.displayLinkPictureGrace
        if late != displayLinkNoPicture { displayLinkNoPicture = late }
    }

    /// Подпись кнопки (и тихой ссылки) под состоянием, пока её действие идёт: «Скачиваю… 40 %», «Прячу…», «Запоминаю…», «Переношу…».
    public func callToActionTitle(_ action: StatusCallToAction) -> String {
        switch action.command {
        case .installDisplayLink where activity == .installingDisplayLink:
            return displayLinkDownload.map { "Скачиваю… \(Int(($0 * 100).rounded())) %" } ?? Activity.installingDisplayLink.title
        case .hideDuplicate where activity == .hidingDuplicate:
            return Activity.hidingDuplicate.title
        case .notDuplicate where activity == .decidingDuplicate:
            return Activity.decidingDuplicate.title
        case .carryOverArrangements where activity == .carryingOver:
            return Activity.carryingOver.title
        default:
            return action.title
        }
    }

    /// «Установить»: официальный установщик DisplayLink Manager скачивается с сайта производителя (сколько скачано — на кнопке), его подпись
    /// проверяется, и он открывается: дальше человек проходит шаги установщика macOS. Скачать не вышло — открывается страница загрузок.
    func installDisplayLink() async {
        displayLinkDownload = 0
        defer { displayLinkDownload = nil }
        let result = await displays.installDisplayLink { [weak self] fraction in
            Task { @MainActor in
                guard let self, self.activity == .installingDisplayLink else { return }
                self.displayLinkDownload = fraction
            }
        }
        if result.kind == .done { displayLinkInstallerOpened = true }
        show(ActionMessages.displayLinkInstall(result))
        await reloadCanvas()
    }

    /// «Открыть настройки» записи экрана: там DisplayLink Manager разрешают показывать картинку.
    func openScreenRecordingSettings() {
        openSystemSettings(SystemSettingsLinks.screenRecording)
    }

    /// «Строка меню» в «Системных настройках»: там значок DisplayLink Manager можно убрать — сам он продолжит работать.
    func openMenuBarSettings() {
        openSystemSettings(SystemSettingsLinks.menuBar)
    }

    /// «Запустить DisplayLink Manager» (без захвата фокуса) и перечитать холст. Монитор появится сам, когда программа поднимется, — его
    /// приход слой экранов увидит как обычное подключение.
    func startDisplayLink() async {
        let result = await displays.startDisplayLink()
        show(ActionMessages.displayLinkStarted(result))
        await reloadCanvas()
    }
}
