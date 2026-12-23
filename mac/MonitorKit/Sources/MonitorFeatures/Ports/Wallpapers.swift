import AppKit
import ImageIO
import MonitorCore
import Observation

// ═══════════════════════════════════════════════════════════════════════════════
// Обои мониторов для макета стола: на макете — те же обои, что стоят у владельца, поэтому монитор узнаётся с первого взгляда.
//
// Только чтение и только открытый вызов (`NSWorkspace.desktopImageURL`): что на экране на самом деле (запись экрана), программа не
// видит и не просит. Файл читается, лишь если лежит там, куда обои кладёт сама macOS, или в «Изображениях» (`WallpaperAccess`): чтение
// из «Документов», «Загрузок», со стола или из iCloud вызвало бы запрос доступа к папке. Нельзя или не вышло — экран ровного цвета.
// Адрес файла никуда не пишется: в журнал и в файлы программы он не попадает.
//
// Большие обои (6016×6016) раскрываются 0,4 с, поэтому — не на главном потоке, один раз на файл (кэш по адресу и дате файла), сразу
// уменьшенными: крупнее, чем нужно макету, картинку в памяти не держим. Пока обои другого стола читаются, а система отвечает про переехавший
// монитор, на макете стоят прежние: экран не мигает ровным цветом. У отключённого монитора на карточках профилей — те, что были на нём.
// ═══════════════════════════════════════════════════════════════════════════════

/// Обои одного монитора, готовые к рисованию.
public struct Wallpaper: Equatable {
    /// Как обои лежат на экране (выбор владельца в «Системных настройках → Обои»).
    public enum Placement: Sendable, Equatable {
        /// На весь экран, лишнее обрезано.
        case fill
        /// Целиком, по краям — поля.
        case fit
        /// Растянуты по экрану.
        case stretch
    }

    /// Для макета во всю ширину окна.
    public var image: CGImage
    /// Для картинки профиля и малого макета: большая, ужатая в 20 раз на лету, рябила бы.
    public var thumbnail: CGImage
    public var placement: Placement
    /// Цвет полей у `.fit` (0xRRGGBB).
    public var backing: UInt32
    /// Средний цвет верхнего края экрана (0xRRGGBB): строка меню — ровная полоска, а не клочки обоев над окнами.
    public var bar: UInt32?

    public init(image: CGImage, thumbnail: CGImage? = nil, placement: Placement = .fill, backing: UInt32 = 0x000000, bar: UInt32? = nil) {
        self.image = image
        self.thumbnail = thumbnail ?? image
        self.placement = placement
        self.backing = backing
        self.bar = bar
    }

    /// Какую картинку брать для экрана такой ширины (в точках макета).
    public func image(forWidth width: CGFloat) -> CGImage {
        width * 2 <= CGFloat(thumbnail.width) ? thumbnail : image
    }

    /// Одна малая картинка: отключённый монитор виден только на карточках профилей, держать ради него большую незачем.
    var small: Wallpaper { Wallpaper(image: thumbnail, thumbnail: thumbnail, placement: placement, backing: backing, bar: bar) }

    public static func == (lhs: Wallpaper, rhs: Wallpaper) -> Bool {
        lhs.image === rhs.image && lhs.placement == rhs.placement && lhs.backing == rhs.backing && lhs.bar == rhs.bar
    }
}

@MainActor
public protocol WallpaperProviding: AnyObject {
    /// Обои монитора (у отключённого — те, что стояли на нём последними); `nil` — ещё не прочитаны, прочитать нельзя или их нет: экран
    /// рисуется ровным цветом.
    func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper?

    /// Мониторы или открытые столы могли смениться: посмотреть, какие обои стоят. Звать можно часто — лишнего не спрашивает и не читает.
    func refresh(for canvas: MonitorsCanvasModel)

    /// Прочитать обои заранее, пока стол нигде не показан: первое же открытие окна или панели — сразу с ними.
    func prepare(for canvas: MonitorsCanvasModel)
}

public extension WallpaperProviding {
    func prepare(for canvas: MonitorsCanvasModel) { refresh(for: canvas) }
}

/// Обоев нет (тесты и состояния без системы): экраны ровного цвета.
@MainActor
public final class NoWallpapers: WallpaperProviding {
    public static let shared = NoWallpapers()
    public init() {}
    public func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper? { nil }
    public func refresh(for canvas: MonitorsCanvasModel) {}
}

// MARK: - Что можно читать

/// Откуда обои можно читать, не вызывая запроса macOS «программа хочет получить доступ к папке».
public enum WallpaperAccess {
    /// - Parameter home: домашняя папка владельца.
    public static func isReadable(_ url: URL, home: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        let root = home.standardizedFileURL.path
        // Медиатека «Фото» лежит в «Изображениях», но её macOS бережёт отдельно.
        if path.lowercased().contains(".photoslibrary") { return false }
        let allowed = [
            "/System/Library/",
            "/Library/",
            "/Users/Shared/",
            root + "/Library/Application Support/com.apple.mobileAssetDesktop/",
            root + "/Library/Application Support/com.apple.wallpaper/",
            root + "/Library/Desktop Pictures/",
            root + "/Pictures/",
        ]
        return allowed.contains { path.hasPrefix($0) }
    }
}

// MARK: - Настоящие обои

/// Обои из системы. Экран монитора находится по границам (они у макета те же, что у системы: `CGDisplayBounds`).
///
/// Спросить у macOS, какие обои стоят, — это 40–200 мс на четыре экрана (замер 24.12.2026), поэтому и вопрос, и чтение файла идут не на
/// главном потоке, а сам вопрос задаётся, только когда ответ мог смениться: другие мониторы, другой открытый стол (у каждого стола свои
/// обои) или прошло `recheckAfter`.
@MainActor
@Observable
public final class SystemWallpapers: WallpaperProviding {
    /// Что ответила система про один экран.
    struct Found: Sendable, Equatable {
        var bounds: CGRect
        /// `nil` — обоев система не назвала.
        var url: URL?
        var placement: Wallpaper.Placement
        var backing: UInt32
    }

    /// Обои экрана, которые можно читать.
    struct Setting: Sendable, Equatable {
        var bounds: CGRect
        var url: URL
        var modified: Date?
        var placement: Wallpaper.Placement
        var backing: UInt32
    }

    /// Файл с датой: сменилась дата — это уже другие обои.
    private struct File: Hashable, Sendable {
        var url: URL
        var modified: Date?
    }

    private struct Key: Hashable, Sendable {
        var file: File
        var dark: Bool

        init(_ setting: Setting, dark: Bool) {
            file = File(url: setting.url, modified: setting.modified)
            self.dark = dark
        }
    }

    /// Прочитанные картинки; без картинки — файл не прочитался, второй раз не пробуем (пока не сменилась его дата).
    private struct Picture {
        var image: CGImage?
        var thumbnail: CGImage?
    }

    /// Верхний край обоев у экрана таких пропорций: квадратные обои широкий экран показывает серединой.
    private struct BarKey: Hashable {
        var picture: Key
        var placement: Int
        var aspect: Int
    }

    /// О чём спрашивали систему: подключённые экраны и открытые столы.
    private struct Question: Equatable {
        var screens: [CGRect]
        var desktops: [String]
    }

    /// Сторона картинки в памяти: макет в самом широком окне показывает монитор не крупнее ~600 точек (1200 пикселей).
    nonisolated static let imageSide = 1400
    nonisolated static let thumbnailSide = 360
    /// Обои сменили, не трогая ни мониторов, ни столов: увидим не позже чем через столько.
    nonisolated static let recheckAfter: Duration = .seconds(20)
    /// Система ещё не знает о каком-то из мониторов (`NSScreen` отстаёт от них): спросить снова — скоро, но не без конца.
    nonisolated static let retryAfter: Duration = .seconds(2)
    nonisolated static let maximumRetries = 3

    private var settings: [Setting] = []
    /// Экраны, о которых система ответила, — в том числе что обоев нет или что читать их нельзя.
    private var answeredScreens: [CGRect] = []
    private var pictures: [Key: Picture] = [:]
    /// Что макет показывал на каждом месте последним.
    @ObservationIgnored private var last: [SlotID: Wallpaper] = [:]
    /// Темы, в которых обои рисовали: светлый и тёмный кадр — разные картинки одного файла.
    @ObservationIgnored private var themes: Set<Bool> = []
    @ObservationIgnored private var loading: Set<Key> = []
    /// Посчитанные цвета строки меню.
    @ObservationIgnored private var bars: [BarKey: UInt32] = [:]
    @ObservationIgnored private var asked: (question: Question, at: ContinuousClock.Instant, retries: Int)?
    /// Номер последнего вопроса и последнего записанного ответа.
    @ObservationIgnored private var asking = 0
    @ObservationIgnored private var answered = 0
    @ObservationIgnored private let home: URL
    /// Что стоит на экранах (в программе отвечает система, в тестах — заданное).
    @ObservationIgnored private let look: @MainActor () async -> [Found]
    @ObservationIgnored private let clock: @MainActor () -> ContinuousClock.Instant

    public convenience init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser, look: Self.askSystem)
    }

    init(
        home: URL, look: @escaping @MainActor () async -> [Found],
        clock: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.home = home
        self.look = look
        self.clock = clock
    }

    public func wallpaper(for monitor: CanvasMonitor, dark: Bool) -> Wallpaper? {
        // Тема новая: её кадры нужны всем экранам сразу, а не только тому, который нарисовался первым.
        if themes.insert(dark).inserted {
            for setting in settings { load(setting, dark: dark) }
        }
        guard monitor.presence == .active else { return last[monitor.slot] }
        guard let setting = settings.first(where: { Self.same($0.bounds, monitor.bounds) }) else {
            // Обоев нет или читать их нельзя — ровный цвет; про этот экран система ещё не ответила (сменилось разрешение, монитор переехал) —
            // прежние.
            if isAnswered(monitor.bounds) { last[monitor.slot] = nil }
            return last[monitor.slot]
        }
        // Пока читается кадр другой темы, лучше прежний, чем пустой экран; читается сам файл — лучше прежние обои.
        let key = pictures[Key(setting, dark: dark)] == nil ? Key(setting, dark: !dark) : Key(setting, dark: dark)
        guard let picture = pictures[key] else { return last[monitor.slot] }
        guard let image = picture.image else {
            last[monitor.slot] = nil
            return nil
        }
        let aspect = monitor.bounds.width / max(monitor.bounds.height, 1)
        let bar = BarKey(picture: key, placement: setting.placement == .fill ? 0 : 1, aspect: Int((aspect * 100).rounded()))
        if bars[bar] == nil {
            bars[bar] = WallpaperReader.topTone(picture.thumbnail ?? image, aspect: setting.placement == .fill ? aspect : nil)
        }
        let wallpaper = Wallpaper(
            image: image, thumbnail: picture.thumbnail, placement: setting.placement, backing: setting.backing, bar: bars[bar])
        last[monitor.slot] = wallpaper
        return wallpaper
    }

    private func isAnswered(_ screen: CGRect) -> Bool {
        answeredScreens.contains { Self.same($0, screen) }
    }

    public func refresh(for canvas: MonitorsCanvasModel) {
        let live = canvas.monitors.filter { $0.presence == .active }
        let away = Set(last.keys).subtracting(live.map(\.slot))
        for slot in away { last[slot] = last[slot]?.small }
        let question = Question(
            screens: live.map(\.bounds), desktops: live.map { canvas.desktops(for: $0.slot)?.current?.id ?? "" })
        var retries = 0
        if let asked, asked.question == question {
            let missed = answered == asking && !question.screens.allSatisfy(isAnswered) && asked.retries < Self.maximumRetries
            if clock() - asked.at < (missed ? Self.retryAfter : Self.recheckAfter) { return }
            retries = asked.retries + (missed ? 1 : 0)
        }
        asked = (question, clock(), retries)
        asking += 1
        let turn = asking
        Task { [weak self, look, home] in
            let found = await look()
            let settings = await WallpaperReader.readable(found, home: home)
            // Пока система отвечала, мониторы могли смениться ещё раз: записывается только последний ответ.
            guard let self, self.asking == turn else { return }
            self.accept(settings, about: found.map(\.bounds))
        }
    }

    public func prepare(for canvas: MonitorsCanvasModel) {
        themes.insert(NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        refresh(for: canvas)
    }

    /// Спросили, получили ответ и всё дочитали (этого ждут самопроверка сборки и тесты).
    public var isSettled: Bool { asked != nil && answered == asking && loading.isEmpty }

    private func accept(_ fresh: [Setting], about screens: [CGRect]) {
        answered = asking
        if screens != answeredScreens { answeredScreens = screens }
        if fresh != settings { settings = fresh }
        for setting in fresh {
            for dark in themes { load(setting, dark: dark) }
        }
        // Картинки, которых больше нет ни на одном экране, в памяти не держим.
        let alive = Set(fresh.map { File(url: $0.url, modified: $0.modified) })
        for key in pictures.keys where !alive.contains(key.file) { pictures[key] = nil }
        for key in bars.keys where !alive.contains(key.picture.file) { bars[key] = nil }
    }

    private func load(_ setting: Setting, dark: Bool) {
        let key = Key(setting, dark: dark)
        guard pictures[key] == nil, loading.insert(key).inserted else { return }
        Task { [weak self] in
            let result = await WallpaperReader.read(setting.url, dark: dark, side: Self.imageSide, thumbnail: Self.thumbnailSide)
            guard let self else { return }
            self.loading.remove(key)
            self.pictures[key] = Picture(image: result?.image, thumbnail: result?.thumbnail)
        }
    }

    /// Границы экрана у макета и у системы — одни и те же целые числа; полточки — запас на округление.
    nonisolated static func same(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) < 0.5 && abs(first.minY - second.minY) < 0.5
            && abs(first.width - second.width) < 0.5 && abs(first.height - second.height) < 0.5
    }

    // MARK: Вопрос к системе

    /// `NSScreen` принадлежит главному потоку, а вопрос об обоях долгий: в фон уходит только сам экран, и там у него ничего не меняют.
    private struct ScreenBox: @unchecked Sendable {
        var bounds: CGRect
        var screen: NSScreen
    }

    private static func askSystem() async -> [Found] {
        let boxes = NSScreen.screens.compactMap { screen -> ScreenBox? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return ScreenBox(bounds: CGDisplayBounds(number.uint32Value), screen: screen)
        }
        return await ask(boxes)
    }

    @concurrent
    private static func ask(_ boxes: [ScreenBox]) async -> [Found] {
        let workspace = NSWorkspace.shared
        return boxes.map { box in
            let options = workspace.desktopImageOptions(for: box.screen) ?? [:]
            return Found(
                bounds: box.bounds, url: workspace.desktopImageURL(for: box.screen), placement: placement(options),
                backing: backing(options[.fillColor] as? NSColor))
        }
    }

    /// «Заполнить», «Вписать», «Растянуть». «По центру» и «Замостить» на макете — как «Заполнить»: разница видна только на самом экране.
    nonisolated static func placement(_ options: [NSWorkspace.DesktopImageOptionKey: Any]) -> Wallpaper.Placement {
        let scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) }
        let clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        switch scaling {
        case .scaleAxesIndependently: return .stretch
        case .scaleProportionallyUpOrDown where !clips: return .fit
        default: return .fill
        }
    }

    nonisolated static func backing(_ color: NSColor?) -> UInt32 {
        guard let color = color?.usingColorSpace(.sRGB) else { return 0x000000 }
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(color.redComponent) << 16 | byte(color.greenComponent) << 8 | byte(color.blueComponent)
    }
}

/// Чтение файла обоев: нужный кадр, сразу уменьшенный.
enum WallpaperReader {
    struct Result: @unchecked Sendable {
        /// `CGImage` неизменяем: читать его с любого потока безопасно.
        let image: CGImage
        let thumbnail: CGImage
    }

    /// Какие из обоев можно читать — и когда файл менялся. Недоступный файл не трогаем вовсе, даже его дату; ссылка из разрешённой папки
    /// могла вести в запрещённую — проверяется и то, куда она ведёт.
    @concurrent
    static func readable(_ found: [SystemWallpapers.Found], home: URL) async -> [SystemWallpapers.Setting] {
        found.compactMap { item in
            guard let address = item.url, WallpaperAccess.isReadable(address, home: home) else { return nil }
            let url = address.resolvingSymlinksInPath()
            guard WallpaperAccess.isReadable(url, home: home.resolvingSymlinksInPath()) else { return nil }
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return .init(bounds: item.bounds, url: url, modified: modified, placement: item.placement, backing: item.backing)
        }
    }

    @concurrent
    static func read(_ url: URL, dark: Bool, side: Int, thumbnail: Int) async -> Result? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let frame = min(max(frameIndex(source, dark: dark), 0), count - 1)
        guard let image = scaled(source, frame: frame, side: side) else { return nil }
        return Result(image: image, thumbnail: shrink(image, side: thumbnail) ?? image)
    }

    private static func scaled(_ source: CGImageSource, frame: Int, side: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, frame, options as CFDictionary)
    }

    /// Мелкая копия готовой картинки — со сглаживанием.
    static func shrink(_ image: CGImage, side: Int) -> CGImage? {
        let largest = max(image.width, image.height)
        guard largest > side, side > 0 else { return image }
        let scale = CGFloat(side) / CGFloat(largest)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Средний цвет верхней полосы обоев (0xRRGGBB) — той, что окажется под строкой меню.
    /// - Parameter aspect: пропорции экрана, если обои обрезаны по нему («Заполнить»): у высокой картинки видна её середина.
    static func topTone(_ image: CGImage, aspect: CGFloat?) -> UInt32? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0 else { return nil }
        let shown = aspect.map { min(height, width / max($0, 0.01)) } ?? height
        let strip = CGRect(x: 0, y: ((height - shown) / 2).rounded(), width: width, height: max(1, (shown * 0.03).rounded()))
        guard let part = image.cropping(to: strip), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: part.width * part.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            return true
        }
        guard drawn else { return nil }
        let count = part.width * part.height
        func mean(_ channel: Int) -> UInt32 {
            UInt32(stride(from: channel, to: count * 4, by: 4).reduce(0) { $0 + Int(pixels[$1]) } / count)
        }
        return mean(0) << 16 | mean(1) << 8 | mean(2)
    }

    /// Обои «светлые и тёмные» — один файл из двух кадров; какой для какой темы, записано в самом файле (`apr`). Меняются по времени суток
    /// (`h24`, `solar`) — кадров больше, но светлый и тёмный названы и там: на макете по теме, а не по часам. Обычный файл — первый кадр.
    private static func frameIndex(_ source: CGImageSource, dark: Bool) -> Int {
        guard CGImageSourceGetCount(source) > 1, let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return 0 }
        for name in ["apr", "h24", "solar"] {
            guard let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:\(name)" as CFString),
                  let value = CGImageMetadataTagCopyValue(tag) as? String, let frame = appearanceFrame(value, dark: dark) else { continue }
            return frame
        }
        return 0
    }

    /// Номер кадра из записи `apple_desktop`: список свойств в base64, `l` — светлый, `d` — тёмный; у обоев по времени суток они внутри `ap`.
    static func appearanceFrame(_ base64: String, dark: Bool) -> Int? {
        guard let data = Data(base64Encoded: base64),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let frames = list["ap"] as? [String: Any] ?? list
        return (frames[dark ? "d" : "l"] as? NSNumber)?.intValue
    }
}
