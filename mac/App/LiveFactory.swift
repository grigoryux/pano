import AppKit
import MonitorCore
import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Сборка настоящей программы: одна модель на всё приложение. Слои экранов и окон пока не подключены — на их месте
// заглушки «слой не подключён» (они честно сообщают об этом, ничего не делают и живого поведения не изобретают);
// настоящие службы подключает тот, кто собирает программу из слоёв, заменой трёх строк ниже.
//
// Настоящее здесь уже сейчас: журнал (читается из `events.jsonl`), настройки окна (`settings.json`), вход при загрузке
// (SMAppService), «Перезапустить» при подмене копии. Три «выхода к владельцу» ставятся здесь:
//   • выйти на передний план — `OwnerAction.bringForward` (единственный `activate` в программе; зовётся только из
//     нажатий владельца и при повторном запуске программы);
//   • выйти из программы;
//   • перезапуск.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
enum LiveFactory {
    private static var cached: AppModel?

    /// Показываемое имя программы («Monitor», у отладочной сборки — «Monitor (dev)»): одна переменная в `project.yml`.
    static var displayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Monitor"
    }

    /// «0.1.0 (12)» из Info.plist работающей копии.
    static var versionText: String? {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty else { return nil }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    /// Единственная модель программы: создаётся при первом обращении и сразу запускается (значок в строке меню
    /// должен жить и тогда, когда окно ни разу не открывали).
    static func model() -> AppModel {
        if let cached { return cached }
        let paths = MonitorPaths.live()
        let copy = InstalledCopy.current()
        let model = AppModel(
            // ↓ Сюда подключаются настоящие службы слоёв экранов и окон и проверка права (адаптеры к портам).
            displays: NotConnectedDisplays(),
            windows: NotConnectedWindows(),
            permissions: NotConnectedPermissions(),
            // ↑
            loginItem: LiveLoginItem(),
            journal: FileEventJournal(url: paths.eventsFile),
            settings: JSONSettingsStore(url: paths.settingsFile),
            installedCheck: { copy?.update() }
        )
        model.versionText = versionText
        model.activateApp = { OwnerAction.bringForward() }
        model.quitHandler = { NSApplication.shared.terminate(nil) }
        model.relauncher = { relaunch() }
        model.start()
        cached = model
        return model
    }

    /// Помощник ждёт выхода этой копии и открывает программу с того же места; потом — обычный выход.
    /// Помощник не запустился — программа остаётся открытой.
    static func relaunch() -> Bool {
        do throws(RelaunchError) {
            try Relaunch.start(bundle: Bundle.main.bundlePath)
        } catch {
            return false
        }
        NSApplication.shared.terminate(nil)
        return true
    }
}
