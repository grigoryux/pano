import AppKit
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorMac

// ═══════════════════════════════════════════════════════════════════════════════
// `--smoke-wallpapers`: обои настоящих мониторов глазами собранной программы — тем же классом, который рисует макет стола. Только
// чтение; картинок программа не сохраняет, а адреса файлов не печатает (в них имя пользователя).
// Код 0 — у каждого монитора обои прочитались либо лежат там, где программа их не трогает (macOS спросила бы доступ к папке: на макете
// такой экран ровного цвета); 1 — читать можно, а не вышло; 75 — экранов нет (нет сессии пользователя).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
enum WallpaperSmoke {
    static func run() -> Int32 {
        let screens = NSScreen.screens.compactMap { screen -> (screen: NSScreen, monitor: CanvasMonitor)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let bounds = CGDisplayBounds(number.uint32Value)
            return (screen, CanvasMonitor(slot: SlotID("экран \(number)"), name: screen.localizedName, bounds: bounds, presence: .active))
        }
        guard !screens.isEmpty else {
            print("экранов не видно: нет сессии пользователя?")
            return SelfChecks.skipped
        }
        print("--smoke-wallpapers: обои настоящих мониторов, только чтение")
        let wallpapers = SystemWallpapers()
        let canvas = MonitorsCanvasModel(monitors: screens.map(\.monitor))
        let started = Date()
        wallpapers.refresh(for: canvas)
        // Первый вопрос об обоях ставит чтение файла в очередь; ждём, пока всё дочитается, но не дольше 20 с.
        while Date().timeIntervalSince(started) < 20 {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
            for monitor in canvas.monitors { _ = wallpapers.wallpaper(for: monitor, dark: true) }
            if wallpapers.isSettled { break }
        }
        let spent = Int(Date().timeIntervalSince(started) * 1000)
        let home = FileManager.default.homeDirectoryForCurrentUser
        var failures = 0
        for item in screens {
            let size = "\(Int(item.monitor.bounds.width))×\(Int(item.monitor.bounds.height))"
            guard let url = NSWorkspace.shared.desktopImageURL(for: item.screen) else {
                print("ok      \(size): macOS обоев не назвала — экран ровного цвета")
                continue
            }
            if let wallpaper = wallpapers.wallpaper(for: item.monitor, dark: true) {
                print("ok      \(size): обои прочитаны, \(wallpaper.image.width)×\(wallpaper.image.height), малая \(wallpaper.thumbnail.width)×\(wallpaper.thumbnail.height)")
            } else if !WallpaperAccess.isReadable(url, home: home) {
                print("ok      \(size): обои лежат в папке, о которой macOS спросила бы, — не читаем, экран ровного цвета")
            } else {
                print("ПРОВАЛ  \(size): читать можно, а обои не прочитались (.\(url.pathExtension))")
                failures += 1
            }
        }
        print("всего \(spent) мс")
        return failures == 0 ? 0 : 1
    }
}
