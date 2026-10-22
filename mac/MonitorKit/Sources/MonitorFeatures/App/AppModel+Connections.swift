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
        return StatusPresenter.MissingScreen(name: only.name, viaDisplayLink: only.link == .displayLink, displayLinkOff: false)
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

    /// Подпись кнопки под состоянием: пока скачивается установщик — «Скачиваю… 40 %».
    public func callToActionTitle(_ action: StatusCallToAction) -> String {
        guard action.command == .installDisplayLink, activity == .installingDisplayLink else { return action.title }
        return displayLinkDownload.map { "Скачиваю… \(Int(($0 * 100).rounded())) %" } ?? Activity.installingDisplayLink.title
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
