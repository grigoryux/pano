import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MonitorCore
import Testing
import UniformTypeIdentifiers
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Обои для макета: читать можно только то, о чём macOS не спросит владельца; один файл — одно чтение; сменился файл — новые обои; не
// прочиталось — экран ровного цвета, а не ошибка. Настоящих обоев тесты не трогают: «система» и папки — заданные.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Обои: что можно читать")
struct WallpaperAccessTests {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

    @Test("Папки самой macOS, «Изображения» и общая папка — можно", arguments: [
        "/System/Library/Desktop Pictures/Sonoma.heic",
        "/System/Library/CoreServices/DefaultDesktop.heic",
        "/Library/Desktop Pictures/Solid.png",
        "/Users/tester/Library/Application Support/com.apple.mobileAssetDesktop/Pro Black.heic",
        "/Users/tester/Library/Application Support/com.apple.wallpaper/aerials/thumbnails/1.png",
        "/Users/tester/Pictures/Горы/вид.jpg",
        "/Users/Shared/wall.jpg",
    ])
    func allowed(path: String) {
        #expect(WallpaperAccess.isReadable(URL(fileURLWithPath: path), home: home))
    }

    @Test("Папки, о которых macOS спросила бы, чужие папки, медиатека «Фото» и обход через «..» — нельзя", arguments: [
        "/Users/tester/Documents/wall.jpg",
        "/Users/tester/Desktop/wall.jpg",
        "/Users/tester/Downloads/wall.jpg",
        "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/wall.jpg",
        "/Users/tester/Library/Containers/com.example.app/Data/wall.jpg",
        "/Users/tester/Pictures/Photos Library.photoslibrary/originals/1.heic",
        "/Users/tester/Pictures/../Documents/wall.jpg",
        "/Users/other/Pictures/wall.jpg",
        "/Volumes/Диск/wall.jpg",
        "/Users/tester/PicturesX/wall.jpg",
    ])
    func denied(path: String) {
        #expect(!WallpaperAccess.isReadable(URL(fileURLWithPath: path), home: home))
    }

    @Test("Не файл — нельзя")
    func onlyFiles() {
        #expect(!WallpaperAccess.isReadable(URL(string: "https://example.com/System/Library/1.jpg")!, home: home))
    }
}

@MainActor
@Suite("Обои: чтение, память, смена", .timeLimit(.hangGuard))
struct SystemWallpapersTests {
    /// Папка «Изображения» во временном доме.
    private final class Home {
        let url: URL
        var pictures: URL { url.appending(path: "Pictures", directoryHint: .isDirectory) }

        init() throws {
            url = FileManager.default.temporaryDirectory.appending(path: "wallpapers-\(UUID().uuidString)", directoryHint: .isDirectory)
                .resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: url) }

        func picture(_ name: String, width: Int = 64, height: Int = 40, gray: CGFloat = 0.5, folder: String = "Pictures") throws -> URL {
            let directory = url.appending(path: folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: name)
            let context = try #require(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return file
        }
    }

    /// Подставная «система»: что стоит на экранах и сколько раз спросили.
    private final class Screens {
        var found: [SystemWallpapers.Found] = []
        var asked = 0
        var now = ContinuousClock.now
    }

    private let left = CanvasMonitor(slot: "левая", name: "L", bounds: CGRect(x: 0, y: 0, width: 1600, height: 900), presence: .active)
    private let right = CanvasMonitor(slot: "правая", name: "R", bounds: CGRect(x: 1600, y: 0, width: 1600, height: 900), presence: .active)

    private func provider(_ home: Home, _ screens: Screens) -> SystemWallpapers {
        SystemWallpapers(home: home.url, look: { screens.asked += 1; return screens.found }, clock: { screens.now })
    }

    private func found(_ monitor: CanvasMonitor, _ url: URL, _ placement: Wallpaper.Placement = .fill) -> SystemWallpapers.Found {
        .init(bounds: monitor.bounds, url: url, placement: placement, backing: 0x112233)
    }

    /// Как окно: рисует обои, ждёт, пока дочитаются.
    private func settle(_ wallpapers: SystemWallpapers, _ monitors: [CanvasMonitor]) async -> Bool {
        await eventually {
            for monitor in monitors { _ = wallpapers.wallpaper(for: monitor, dark: false) }
            return wallpapers.isSettled
        }
    }

    @Test("Два монитора с одним файлом — одна картинка в памяти; как лежат обои и цвет полей — из ответа системы")
    func sharedPicture() async throws {
        let home = try Home()
        let screens = Screens()
        let file = try home.picture("a.png", width: 640, height: 400)
        screens.found = [found(left, file), found(right, file, .fit)]
        let wallpapers = provider(home, screens)
        #expect(wallpapers.wallpaper(for: left, dark: false) == nil, "ещё не спрашивали — ровный цвет")
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, right]))
        #expect(await settle(wallpapers, [left, right]))
        let first = try #require(wallpapers.wallpaper(for: left, dark: false))
        let second = try #require(wallpapers.wallpaper(for: right, dark: false))
        #expect(first.image === second.image, "файл прочитан один раз")
        #expect(first.placement == .fill && second.placement == .fit && second.backing == 0x112233)
        #expect(first.image.width == 640 && first.thumbnail.width == SystemWallpapers.thumbnailSide, "малая — ужатая копия")
        #expect(first.image(forWidth: 100) === first.thumbnail && first.image(forWidth: 400) === first.image)
    }

    @Test("Файл в папке, о которой macOS спросила бы, не читается: экран ровного цвета, а ссылка из «Изображений» туда — тоже нет")
    func deniedFolder() async throws {
        let home = try Home()
        let screens = Screens()
        let secret = try home.picture("b.png", folder: "Documents")
        let link = home.pictures.appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
        screens.found = [found(left, secret), found(right, link)]
        let wallpapers = provider(home, screens)
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, right]))
        #expect(await settle(wallpapers, [left, right]))
        #expect(wallpapers.wallpaper(for: left, dark: false) == nil && wallpapers.wallpaper(for: right, dark: false) == nil)
    }

    @Test("У ноутбука свои обои: они читаются сразу вместе с остальными, а не при следующем вопросе к системе")
    func everyScreenAtOnce() async throws {
        let home = try Home()
        let screens = Screens()
        screens.found = [found(left, try home.picture("one.png", width: 200)), found(right, try home.picture("two.png", width: 300))]
        let wallpapers = provider(home, screens)
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, right]))
        #expect(await eventually { wallpapers.isSettled })
        _ = wallpapers.wallpaper(for: left, dark: true)
        #expect(await eventually { wallpapers.isSettled })
        #expect(wallpapers.wallpaper(for: left, dark: true)?.image.width == 200 && wallpapers.wallpaper(for: right, dark: true)?.image.width == 300)
        #expect(screens.asked == 1)
    }

    @Test("Не картинка — ровный цвет, и соседу это не мешает; чего на мониторе не видели, того у отключённого и нет")
    func brokenFile() async throws {
        let home = try Home()
        let screens = Screens()
        let broken = home.pictures.appending(path: "c.png")
        try Data("не картинка".utf8).write(to: broken)
        screens.found = [found(left, broken), found(right, try home.picture("d.png"))]
        let wallpapers = provider(home, screens)
        #expect(wallpapers.wallpaper(for: away(right), dark: false) == nil)
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, right]))
        #expect(await settle(wallpapers, [left, right]))
        #expect(wallpapers.wallpaper(for: left, dark: false) == nil && wallpapers.wallpaper(for: right, dark: false) != nil)
        #expect(wallpapers.wallpaper(for: away(left), dark: false) == nil)
    }

    private func away(_ monitor: CanvasMonitor) -> CanvasMonitor {
        var away = monitor
        away.presence = .ghost(waitingSince: nil)
        return away
    }

    /// Тот же монитор с другим разрешением.
    private func resized(_ monitor: CanvasMonitor) -> CanvasMonitor {
        var resized = monitor
        resized.bounds.size = CGSize(width: 1280, height: 720)
        return resized
    }

    @Test("Монитор отключили: на карточках профилей у него те обои, что были на нём, — одной малой картинкой")
    func disconnected() async throws {
        let home = try Home()
        let screens = Screens()
        screens.found = [
            found(left, try home.picture("left.png", width: 900, height: 500)), found(right, try home.picture("right.png", width: 800, height: 450)),
        ]
        let wallpapers = provider(home, screens)
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, right]))
        #expect(await settle(wallpapers, [left, right]))
        #expect(wallpapers.wallpaper(for: right, dark: false)?.image.width == 800)
        screens.found = [screens.found[0]]
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left, away(right)]))
        #expect(await settle(wallpapers, [left]))
        let kept = try #require(wallpapers.wallpaper(for: away(right), dark: false))
        #expect(kept.image.width == SystemWallpapers.thumbnailSide && kept.image === kept.thumbnail, "большая ради отключённого не держится")
        #expect(wallpapers.wallpaper(for: left, dark: false)?.image.width == 900)
    }

    @Test("Разрешение сменилось: пока система не ответила про новый экран — прежние обои; ответила, что читать их нельзя или их нет, — ровный цвет")
    func resizedScreen() async throws {
        let home = try Home()
        let screens = Screens()
        screens.found = [found(left, try home.picture("h.png", width: 200, height: 100))]
        let wallpapers = provider(home, screens)
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [left]))
        #expect(await settle(wallpapers, [left]))
        let resized = resized(left)
        #expect(wallpapers.wallpaper(for: resized, dark: false)?.image.width == 200, "экран не мигает ровным цветом")
        screens.found = [found(resized, try home.picture("secret.png", folder: "Documents"))]
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [resized]))
        #expect(await settle(wallpapers, [resized]))
        #expect(wallpapers.wallpaper(for: resized, dark: false) == nil, "обои сменили на те, что читать нельзя: прежние были бы неправдой")
        screens.found = [.init(bounds: resized.bounds, url: nil, placement: .fill, backing: 0)]
        screens.now += SystemWallpapers.recheckAfter
        wallpapers.refresh(for: MonitorsCanvasModel(monitors: [resized]))
        #expect(await settle(wallpapers, [resized]))
        #expect(wallpapers.wallpaper(for: resized, dark: false) == nil)
    }

    @Test("Система ещё не знает о новом мониторе — вопрос повторяется через 2 с, но не больше трёх раз; узнала — снова раз в 20 с")
    func asksAgainAboutAMissingScreen() async throws {
        let home = try Home()
        let screens = Screens()
        let file = try home.picture("k.png")
        screens.found = [found(left, file)]
        let wallpapers = provider(home, screens)
        let canvas = MonitorsCanvasModel(monitors: [left, right])
        wallpapers.refresh(for: canvas)
        #expect(await settle(wallpapers, [left]))
        wallpapers.refresh(for: canvas)
        #expect(screens.asked == 1, "не сразу")
        for turn in 2...6 {
            screens.now += SystemWallpapers.retryAfter
            wallpapers.refresh(for: canvas)
            #expect(await settle(wallpapers, [left]))
            #expect(screens.asked == min(turn, 1 + SystemWallpapers.maximumRetries))
        }
        // Монитор переставили — вопрос другой, счёт заново; на этот раз система о нём знает.
        let moved = resized(right)
        let other = MonitorsCanvasModel(monitors: [left, moved])
        screens.found = [found(left, file), found(moved, file)]
        wallpapers.refresh(for: other)
        #expect(await settle(wallpapers, [left, moved]))
        let asked = screens.asked
        screens.now += SystemWallpapers.retryAfter
        wallpapers.refresh(for: other)
        #expect(screens.asked == asked && wallpapers.isSettled, "ответила про всех — торопиться некуда")
        #expect(wallpapers.wallpaper(for: moved, dark: false) != nil)
    }

    @Test("Систему спрашивают, только когда ответ мог смениться: те же мониторы и столы — не раньше чем через 20 с; другой монитор или открытый стол — сразу")
    func asksRarely() async throws {
        let home = try Home()
        let screens = Screens()
        screens.found = [found(left, try home.picture("e.png"))]
        let wallpapers = provider(home, screens)
        func canvas(desktop: String) -> MonitorsCanvasModel {
            MonitorsCanvasModel(monitors: [left], desks: DesksSnapshot(source: .exact, screens: [
                ScreenDesktops(slot: "левая", desktops: [DesktopOnScreen(id: desktop, kind: .regular(number: 1), isCurrent: true)]),
            ]))
        }
        wallpapers.refresh(for: canvas(desktop: "1"))
        #expect(await settle(wallpapers, [left]))
        for _ in 0..<5 { wallpapers.refresh(for: canvas(desktop: "1")) }
        #expect(await settle(wallpapers, [left]))
        #expect(screens.asked == 1, "опрос раз в 4 с систему не дёргает")
        wallpapers.refresh(for: canvas(desktop: "2"))
        #expect(await eventually { screens.asked == 2 }, "у каждого стола свои обои")
        screens.now += SystemWallpapers.recheckAfter
        wallpapers.refresh(for: canvas(desktop: "2"))
        #expect(await eventually { screens.asked == 3 }, "обои могли сменить, не трогая столов")
    }

    @Test("Обои сменили — макет показывает новые, а прежняя картинка из памяти уходит")
    func replaced() async throws {
        let home = try Home()
        let screens = Screens()
        screens.found = [found(left, try home.picture("f.png", width: 200, height: 100))]
        let wallpapers = provider(home, screens)
        let canvas = MonitorsCanvasModel(monitors: [left])
        wallpapers.refresh(for: canvas)
        #expect(await settle(wallpapers, [left]))
        #expect(wallpapers.wallpaper(for: left, dark: false)?.image.width == 200)
        screens.found = [found(left, try home.picture("g.png", width: 300, height: 100))]
        screens.now += SystemWallpapers.recheckAfter
        wallpapers.refresh(for: canvas)
        var blinked = false
        #expect(await eventually {
            let shown = wallpapers.wallpaper(for: left, dark: false)
            if shown == nil { blinked = true }
            return shown?.image.width == 300
        })
        #expect(!blinked, "пока новые читаются, стоят прежние")
    }

    @Test("Строка меню — ровный средний цвет верха обоев; у высокой картинки на широком экране верх — это верх её видимой середины")
    func menuBarTone() throws {
        let context = try #require(CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Верхние четыре десятых белые, остальное чёрное (ось Y у Core Graphics вверх).
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 60, width: 100, height: 40))
        let image = try #require(context.makeImage())
        #expect(WallpaperReader.topTone(image, aspect: nil) == 0xFFFFFF, "картинка целиком: наверху белое")
        #expect(WallpaperReader.topTone(image, aspect: 1.6) == 0xFFFFFF, "видны строки с 19-й по 81-ю")
        #expect(WallpaperReader.topTone(image, aspect: 10) == 0x000000, "узкая полоса посередине — уже чёрная")
    }

    @Test("Обои «светлые и тёмные»: какой кадр для какой темы, записано в самом файле; непонятная запись — без выбора")
    func appearanceFrames() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["l": 0, "d": 1], format: .binary, options: 0)
        let text = data.base64EncodedString()
        #expect(WallpaperReader.appearanceFrame(text, dark: true) == 1 && WallpaperReader.appearanceFrame(text, dark: false) == 0)
        #expect(WallpaperReader.appearanceFrame("не base64", dark: true) == nil)
        // Обои по времени суток: светлый и тёмный кадры названы внутри, под «ap».
        let solar: [String: Any] = ["ap": ["l": 2, "d": 5], "si": [["a": 10.5, "z": 120.0, "i": 0]]]
        let long = try PropertyListSerialization.data(fromPropertyList: solar, format: .binary, options: 0).base64EncodedString()
        #expect(WallpaperReader.appearanceFrame(long, dark: true) == 5 && WallpaperReader.appearanceFrame(long, dark: false) == 2)
    }

    @Test("«Заполнить», «Вписать», «Растянуть» — как в «Системных настройках»; без ответа — «Заполнить»")
    func placement() {
        typealias Option = NSWorkspace.DesktopImageOptionKey
        let proportional = NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue)
        #expect(SystemWallpapers.placement([.imageScaling: proportional, .allowClipping: NSNumber(value: true)]) == .fill)
        #expect(SystemWallpapers.placement([.imageScaling: proportional, .allowClipping: NSNumber(value: false)]) == .fit)
        #expect(SystemWallpapers.placement([.imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue)]) == .stretch)
        #expect(SystemWallpapers.placement([:]) == .fill)
        #expect(SystemWallpapers.backing(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)) == 0xFF8000)
    }

    @Test("Обои читаются заранее, один раз после запуска; дальше спрашиваются, только пока стол показан — в панели из строки меню или в окне")
    func modelRefreshesWhileTheDeskIsShown() async {
        final class Counter: WallpaperProviding {
            var refreshed = 0
            var prepared: [Int] = []
            func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper? { nil }
            func refresh(for canvas: MonitorsCanvasModel) { refreshed += 1 }
            func prepare(for canvas: MonitorsCanvasModel) { prepared.append(canvas.monitors.count) }
        }
        let rig = ModelRig()
        let counter = Counter()
        rig.model.wallpapers = counter
        await rig.start()
        #expect(counter.prepared == [4], "мониторы к этому мигу уже известны")
        await rig.model.reloadCanvas()
        #expect(counter.refreshed == 0, "закрыто всё — обои не спрашиваются")
        rig.model.panelAppeared()
        #expect(await eventually { counter.refreshed > 0 && rig.model.backgroundTasks.isEmpty })
        rig.model.panelDisappeared()
        let seen = counter.refreshed
        await rig.model.reloadCanvas()
        #expect(counter.refreshed == seen)
        rig.model.windowAppeared()
        #expect(await eventually { counter.refreshed > seen })
        #expect(counter.prepared == [4])
        rig.model.stop()
    }
}

@MainActor
@Suite("Рисованная панорама для листов и картинок проекта")
struct DemoWallpapersTests {
    @Test("У каждого монитора своя часть одной панорамы, у ноутбука — картина целиком; отключили правую — у остальных обои те же, а у неё прежние")
    func parts() throws {
        let canvas = MonitorFixtures.missingRight
        let wallpapers = DemoWallpapers()
        wallpapers.refresh(for: MonitorFixtures.completeSet)
        let whole = MonitorFixtures.completeSet.monitors.map { wallpapers.wallpaper(for: $0, dark: true)?.image }
        wallpapers.refresh(for: canvas)
        let images = canvas.monitors.map { wallpapers.wallpaper(for: $0, dark: true)?.image }
        #expect(images.compactMap { $0 }.count == 4 && zip(images, whole).allSatisfy { $0 === $1 })
        let left = try #require(canvas.monitor(for: MonitorFixtures.left))
        #expect(wallpapers.wallpaper(for: left, dark: true)?.image === wallpapers.wallpaper(for: left, dark: true)?.image, "второй раз не рисуется")
        #expect(wallpapers.wallpaper(for: left, dark: true) != wallpapers.wallpaper(for: left, dark: false), "день и ночь — разные")
    }
}

@Suite("Цвет окна по значку программы")
struct IconTintTests {
    /// Значок 8×8 из точек: сколько каких.
    private func pixels(_ parts: [(count: Int, rgba: [UInt8])]) -> [UInt8] {
        parts.flatMap { part in (0..<part.count).flatMap { _ in part.rgba } }
    }

    @Test("Синий значок с белым рисунком — синий; красный по обе стороны нуля круга — красный, а не голубой")
    func mainColour() throws {
        let blue = try #require(IconTint.dominant(pixels([(40, [30, 110, 240, 255]), (24, [255, 255, 255, 255])])))
        #expect(abs(blue.hue - 0.603) < 0.03 && blue.saturation > 0.7, "\(blue)")
        let red = try #require(IconTint.dominant(pixels([(30, [235, 40, 60, 255]), (30, [235, 60, 40, 255])])))
        #expect(red.hue > 0.96 || red.hue < 0.04, "\(red)")
    }

    @Test("Пёстрый значок цвета не даёт: брать один из четырёх — угадывать; второй цвет вполсилы главному не мешает")
    func manyColours() {
        let red: [UInt8] = [234, 67, 53, 255], yellow: [UInt8] = [251, 188, 5, 255]
        let green: [UInt8] = [52, 168, 83, 255], blue: [UInt8] = [66, 133, 244, 255]
        #expect(IconTint.dominant(pixels([(16, red), (16, yellow), (16, green), (16, blue)])) == nil)
        #expect(IconTint.dominant(pixels([(48, blue), (8, red), (8, [255, 255, 255, 255])])) != nil, "компас: синий с красной стрелкой")
    }

    @Test("Чёрно-белый, прозрачный и почти бесцветный значок цвета не даёт: окно нейтральное")
    func neutral() {
        #expect(IconTint.dominant(pixels([(40, [20, 20, 20, 255]), (24, [250, 250, 250, 255])])) == nil)
        #expect(IconTint.dominant(pixels([(64, [0, 0, 0, 0])])) == nil)
        #expect(IconTint.dominant(pixels([(62, [240, 240, 240, 255]), (2, [240, 40, 40, 255])])) == nil, "красная точка — ещё не цвет значка")
        #expect(IconTint.dominant([]) == nil)
    }
}

@Suite("Цвета окон на макете")
struct WindowTonesTests {
    /// Оттенки всех долек круга, сочные.
    private let tints = (0..<24).map { IconTint(hue: Double($0) / 24, saturation: 0.9) }

    @Test("Цвет по восприятию: туда и обратно — тот же цвет; чёрный, белый и серый — без оттенка")
    func roundTrip() {
        for (red, green, blue) in [(0.2, 0.4, 0.8), (0.9, 0.3, 0.1), (0.1, 0.7, 0.3), (0.95, 0.85, 0.2)] {
            let back = PerceivedColor(red: red, green: green, blue: blue).rgb
            #expect(abs(back.red - red) < 0.002 && abs(back.green - green) < 0.002 && abs(back.blue - blue) < 0.002, "\(back)")
        }
        #expect(PerceivedColor(red: 0.5, green: 0.5, blue: 0.5).chroma < 0.001)
        #expect(PerceivedColor(red: 1, green: 1, blue: 1).lightness > 0.999 && PerceivedColor(red: 0, green: 0, blue: 0).lightness < 0.001)
    }

    @Test("Окна всех программ одинаково светлые: ни одно не выбивается пятном; тело почти серое, цвет — в строке заголовка", arguments: [true, false])
    func evenLightness(dark: Bool) {
        func spread(_ shade: PerceivedColor) -> Double {
            max(shade.rgb.red, shade.rgb.green, shade.rgb.blue) - min(shade.rgb.red, shade.rgb.green, shade.rgb.blue)
        }
        for tint in tints {
            let body = WindowTones.bodyShade(tint, dark: dark)
            let title = WindowTones.titleShade(tint, dark: dark)
            for shade in [body, title] {
                // Цвет помещается в экранные краски: обрезанный по краю был бы другой светлоты.
                let seen = PerceivedColor(red: shade.rgb.red, green: shade.rgb.green, blue: shade.rgb.blue)
                #expect(abs(seen.lightness - shade.lightness) < 0.02, "оттенок \(tint.hue): \(seen.lightness) вместо \(shade.lightness)")
            }
            #expect(spread(body) < 0.04, "тело серое, \(tint.hue): \(body.rgb)")
            #expect(spread(title) > 0.12, "строка заголовка цветная, \(tint.hue): \(title.rgb)")
            #expect(abs(body.lightness - title.lightness) > 0.09, "и отличается от тела")
        }
        let titles = tints.map { WindowTones.titleShade($0, dark: dark).lightness }
        #expect(titles.max()! - titles.min()! < 0.09, "тёплые — чуть светлее, не пятном")
    }

    @Test("Тёплый оттенок — от красного до янтарного; зелёные, синие и лиловые — холодные; переход плавный, и через ноль круга")
    func warmth() {
        #expect([10.0, 30, 50, 72, 90].allSatisfy { WindowTones.warmth($0) == 1 })
        #expect([125.0, 150, 230, 260, 300, 335].allSatisfy { WindowTones.warmth($0) == 0 })
        #expect(WindowTones.warmth(355) > 0 && WindowTones.warmth(355) < 1 && WindowTones.warmth(105) > 0 && WindowTones.warmth(105) < 1)
    }

    @Test("Жёлтый значок даёт янтарное, а не оливковое окно; бледный — бледное; без цвета — нейтральное")
    func flatteringHues() {
        let yellow = WindowTones.shade(IconTint(hue: 0.14, saturation: 0.9), lightness: 0.42, chroma: 0.075).rgb
        #expect(yellow.red > yellow.green * 1.2, "красного заметно больше, чем зелёного: \(yellow)")
        let pastel = WindowTones.shade(IconTint(hue: 0.6, saturation: 0.15), lightness: 0.42, chroma: 0.075)
        let vivid = WindowTones.shade(IconTint(hue: 0.6, saturation: 0.9), lightness: 0.42, chroma: 0.075)
        #expect(pastel.chroma < vivid.chroma * 0.4 && WindowTones.shade(nil, lightness: 0.42, chroma: 0.075).chroma < 0.01)
    }
}
