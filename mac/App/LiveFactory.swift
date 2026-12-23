import AppKit
import MonitorCore
import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Одна сборка на всё приложение: службы экранов и окон, модель окна и меню (`LiveRuntime`). Создаётся при первом обращении
// (значок в строке меню должен жить и тогда, когда окно ни разу не открывали); слежение за экранами включается отдельно —
// из `applicationDidFinishLaunching` (`runtime().start()`).
//
// Три «выхода к владельцу» ставятся здесь:
//   • выйти на передний план — `OwnerAction.bringForward` (единственный `activate` в программе; зовётся только из
//     нажатий владельца и при повторном запуске программы);
//   • выйти из программы;
//   • перезапуск.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
enum LiveFactory {
    private static var cached: LiveRuntime?

    /// Показываемое имя программы («PANO», у отладочной сборки — «PANO (dev)»): одна переменная в `project.yml`.
    static var displayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "PANO"
    }

    /// «0.1.0 (12)» из Info.plist работающей копии.
    static var versionText: String? {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String, !short.isEmpty else { return nil }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    /// Единственная сборка программы: создаётся при первом обращении, модель сразу запускается.
    static func runtime() -> LiveRuntime {
        if let cached { return cached }
        let runtime = LiveRuntime(installed: InstalledCopy.current())
        let model = runtime.model
        model.versionText = versionText
        model.appName = displayName
        model.icons = SystemAppIcons()
        model.wallpapers = SystemWallpapers()
        model.activateApp = { OwnerAction.bringForward() }
        model.quitHandler = { NSApplication.shared.terminate(nil) }
        model.relauncher = { relaunch() }
        // Разделы «Системных настроек» (запись экрана для DisplayLink Manager, строка меню) — только по нажатию владельца.
        model.openSystemSettings = { NSWorkspace.shared.open($0) }
        model.start()
        cached = runtime
        return runtime
    }

    static func model() -> AppModel {
        runtime().model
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
