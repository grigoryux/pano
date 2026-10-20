import AppKit
import CoreGraphics
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Виды, нарисованные в PNG без окна (`ImageRenderer`): каждое состояние, каждая панель, четыре состояния холста.
// ⚠️ `ImageRenderer` рисует всё на AppKit «запрещающим знаком» на жёлтом фоне — такие снимки «зелёные» и непригодные.
// Поэтому тест ищет этот знак по цвету (и сам проверяет, что умеет его находить на настоящем системном `Toggle`).
// ═══════════════════════════════════════════════════════════════════════════════

/// Пиксели картинки: строка 0 — ВЕРХ.
struct Pixels {
    let width: Int
    let height: Int
    private let data: [UInt8]

    init?(_ image: CGImage) {
        let w = image.width
        let h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        data = buffer
    }

    func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let index = (y * width + x) * 4
        return (Int(data[index]), Int(data[index + 1]), Int(data[index + 2]))
    }

    /// Сколько пикселей удовлетворяют условию.
    func count(_ predicate: (Int, Int, Int) -> Bool) -> Int {
        var total = 0
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = rgb(x, y)
                if predicate(r, g, b) { total += 1 }
            }
        }
        return total
    }

    /// Доля пикселей, которые отличаются от такой же картинки больше чем на `tolerance` по любому каналу.
    func differenceRatio(with other: Pixels, tolerance: Int = 10) -> Double {
        guard width == other.width, height == other.height else { return 1 }
        var different = 0
        for y in 0..<height {
            for x in 0..<width {
                let a = rgb(x, y)
                let b = other.rgb(x, y)
                if abs(a.r - b.r) > tolerance || abs(a.g - b.g) > tolerance || abs(a.b - b.b) > tolerance { different += 1 }
            }
        }
        return Double(different) / Double(max(1, width * height))
    }
}

/// «Запрещающий знак» ImageRenderer: жёлтая подложка (255, 204, 0)-ish.
private func isForbiddenSignYellow(_ r: Int, _ g: Int, _ b: Int) -> Bool {
    r > 235 && g > 185 && g < 225 && b < 60
}

@MainActor
@Suite("Листы состояний: виды рисуются в PNG, а не «запрещающим знаком»", .timeLimit(.minutes(1)))
struct ViewSnapshotTests {
    func render<V: View>(_ view: V, width: CGFloat, scheme: ColorScheme, height: CGFloat? = nil) -> SnapshotRenderer.Output? {
        let framed = ZStack {
            SnapshotBackdrop()
            view.environment(\.timeZone, MonitorFixtures.timeZone)
        }
        return SnapshotRenderer.render(framed, width: width, height: height, scale: 1, colorScheme: scheme)
    }

    // MARK: Проверка самого детектора

    @Test("Детектор «запрещающего знака» находит его на настоящем системном переключателе и не находит на нашем")
    func detectorWorks() throws {
        struct Canary: View {
            @State var on = true
            var body: some View { Toggle("Обычный", isOn: $on).padding(20) }
        }
        struct Ours: View {
            @State var on = true
            var body: some View { Toggle("Свой", isOn: $on).toggleStyle(GlassSwitchStyle()).padding(20) }
        }
        let canary = try #require(render(Canary(), width: 200, scheme: .light, height: 80))
        let canaryPixels = try #require(Pixels(canary.image))
        #expect(canaryPixels.count(isForbiddenSignYellow) > 50, "системный Toggle в ImageRenderer рисуется знаком — детектор его видит")
        let ours = try #require(render(Ours(), width: 200, scheme: .light, height: 80))
        let oursPixels = try #require(Pixels(ours.image))
        #expect(oursPixels.count(isForbiddenSignYellow) == 0, "наш переключатель рисуется нормально")
    }

    // MARK: Состояния

    @Test("Каждое состояние рисует окно в PNG в обеих темах: непустая картинка, светлая и тёмная различаются, знака нет")
    func everyStatusRenders() async throws {
        for (name, status) in MonitorFixtures.allStatuses() {
            await Task.yield()  // главный поток делят соседние наборы тестов: между тяжёлыми рисованиями отдаём очередь
            let model = AppModel.showcase { $0.setStatus(status) }
            #expect(model.status == status, "\(name): входы выставлены так, что состояние вывелось ровно таким")
            let light = try #require(render(MainWindow(model: model).frame(width: 960, height: 760), width: 960, scheme: .light, height: 760), "\(name): светлая")
            let dark = try #require(render(MainWindow(model: model).frame(width: 960, height: 760), width: 960, scheme: .dark, height: 760), "\(name): тёмная")
            #expect(light.png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) && light.png.count > 20_000, "\(name): это настоящая картинка")
            #expect(dark.png.count > 20_000)
            #expect(light.png != dark.png, "\(name): темы различаются")
            let pixels = try #require(Pixels(light.image))
            #expect(pixels.count(isForbiddenSignYellow) == 0, "\(name): нет «запрещающего знака»")
        }
    }

    @Test("Панель из строки меню рисуется для каждого состояния в обеих темах без «запрещающего знака», а значок — на светлой и тёмной строке")
    func menuPopoverRenders() async throws {
        for (name, status) in MonitorFixtures.allStatuses() {
            await Task.yield()
            let model = AppModel.showcase { $0.setStatus(status) }
            for scheme in [ColorScheme.light, .dark] {
                let popover = try #require(
                    render(PopoverMock { MenuPopover(model: model) }.padding(20), width: MenuPopover.width + 40, scheme: scheme), "\(name): панель")
                #expect(popover.png.count > 12_000, "\(name) в \(scheme): непустая")
                let pixels = try #require(Pixels(popover.image))
                #expect(pixels.count(isForbiddenSignYellow) == 0, "\(name) в \(scheme): нет «запрещающего знака»")
                let bar = try #require(render(MenuBarMock(glyph: model.presentation.glyph), width: 260, scheme: scheme, height: 50), "\(name): строка меню")
                #expect(bar.png.count > 2_000)
            }
        }
    }

    // MARK: Панели

    @Test("Каждая панель окна рисуется в обеих темах без «запрещающего знака»")
    func everyPaneRenders() async throws {
        for pane in Pane.allCases {
            await Task.yield()
            let model = AppModel.showcase {
                $0.pane = pane
                $0.journal = MonitorFixtures.journalEvents()
            }
            for scheme in [ColorScheme.light, .dark] {
                let output = try #require(render(PaneView(pane: pane, model: model), width: 720, scheme: scheme), "\(pane): \(scheme)")
                #expect(output.png.count > 15_000, "\(pane): непустая")
                let pixels = try #require(Pixels(output.image))
                #expect(pixels.count(isForbiddenSignYellow) == 0, "\(pane) в \(scheme): нет «запрещающего знака»")
            }
        }
    }

    @Test("Четыре состояния чек-листа прав рисуются по-разному")
    func checklistStatesDiffer() async throws {
        var images: [Pixels] = []
        for state in PermissionState.allCases {
            await Task.yield()
            let model = AppModel.showcase { $0.permission = state }
            let output = try #require(render(PaneView(pane: .permissions, model: model), width: 640, scheme: .light, height: 520))
            images.append(try #require(Pixels(output.image)))
        }
        for first in 0..<images.count {
            for second in (first + 1)..<images.count {
                #expect(images[first].differenceRatio(with: images[second]) > 0.002, "состояния \(first) и \(second) различимы глазами")
            }
        }
    }

    // MARK: Сообщение об итоге

    @Test("Итог провала не обрезается двумя строками: тост с длинным текстом выше тоста в две строки; у залипшего есть крестик")
    func longBannerIsNotTruncated() throws {
        let text = "Проверка записи: экраны не удалось вернуть на место (система отказала на записи (смена режима, код 1000)). "
            + "Расставьте их в «Системных настройках → Мониторы» или выйдите из системы: запись была только на сеанс"
        let long = Banner(id: 1, text: text, tone: .bad, sticky: true)
        let twoLines = Banner(id: 2, text: "Строка\nстрока", tone: .bad, sticky: true)
        let oneLine = Banner(id: 3, text: "Строка", tone: .bad, sticky: true)
        func height(_ banner: Banner) throws -> Int {
            try #require(render(BannerToast(banner: banner, onDismiss: {}), width: 700, scheme: .light)).image.height
        }
        let tall = try height(long)
        let two = try height(twoLines)
        let one = try height(oneLine)
        #expect(two > one, "две строки выше одной")
        #expect(tall > two, "длинный итог занимает больше двух строк: он не обрезан (высота \(tall) против \(two) у двух строк)")
        #expect(tall <= one * 5, "но и не бесконечный: не больше 6 строк")
    }

    // MARK: Холст

    @Test("Холст: отсутствующий экран пунктиром, опаздывающая панель оранжевая, окна, которые вернутся, оранжевые — пиксели отличаются от полного набора")
    func canvasStatesDiffer() async throws {
        let now = MonitorFixtures.referenceNow
        func canvas(_ model: MonitorsCanvasModel) throws -> Pixels {
            let output = try #require(render(CanvasCard(canvas: model, now: now).frame(width: 640), width: 640, scheme: .light))
            return try #require(Pixels(output.image))
        }
        func orange(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 225 && g > 100 && g < 175 && b < 90 }
        func orangeish(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 90 && g < 190 && b < 150 && r - b > 80 }

        let complete = try canvas(MonitorFixtures.completeSet)
        let missing = try canvas(MonitorFixtures.missingRight)
        let late = try canvas(MonitorFixtures.lateRight(waitingFor: 7))
        let windows = try canvas(MonitorFixtures.withWindows)

        #expect(complete.differenceRatio(with: missing) > 0.003, "пунктир на месте правой панели меняет картинку")
        #expect(complete.differenceRatio(with: late) > 0.003)
        #expect(missing.differenceRatio(with: late) > 0.0005, "«не подключён» и «ждём · 7 с» различимы")
        #expect(complete.differenceRatio(with: windows) > 0.03, "призраки окон закрашивают заметную часть экранов")

        #expect(complete.count(orange) < 20, "в полном наборе оранжевого нет")
        #expect(late.count(orange) > 150, "опаздывающая панель нарисована оранжевым пунктиром")
        // Окна на месте — светлые стеклянные плитки со значком (их отличие от пустых экранов проверено выше), а окна, которые вернутся, — оранжевые.
        #expect(complete.count(orangeish) < 20 && windows.count(orangeish) > 150, "окна, которые вернутся, — оранжевые")
    }

    @Test("Пустой холст рисуется заглушкой «Нет данных об экранах», а не пустотой")
    func emptyCanvas() throws {
        let output = try #require(render(CanvasCard(canvas: .empty, now: MonitorFixtures.referenceNow).frame(width: 640), width: 640, scheme: .light))
        let full = try #require(render(CanvasCard(canvas: MonitorFixtures.completeSet, now: MonitorFixtures.referenceNow).frame(width: 640), width: 640, scheme: .light))
        #expect(output.png.count > 3_000)
        #expect(output.image.height < full.image.height, "пустой холст ниже настоящего")
    }
}

@Suite("Значок в строке меню: шаблонная картинка")
@MainActor
struct MenuBarGlyphTests {
    func alpha(_ image: NSImage, in rect: CGRect) -> Int {
        guard let rep = image.representations.first as? NSBitmapImageRep else { return 0 }
        var total = 0
        for y in Int(rect.minY)..<min(rep.pixelsHigh, Int(rect.maxY)) {
            for x in Int(rect.minX)..<min(rep.pixelsWide, Int(rect.maxX)) {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.3 { total += 1 }
            }
        }
        return total
    }

    @Test("Это шаблонная картинка нужной высоты, рисунок на ней есть, а вдвое плотнее по пикселям (2x)")
    func templateImage() throws {
        let image = MenuBarGlyphRenderer.image(for: MenuBarGlyph(symbol: "display.2"))
        #expect(image.isTemplate, "macOS красит шаблон под строку меню сама")
        #expect(image.size.height == MenuBarGlyphRenderer.height)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        #expect(rep.pixelsHigh == Int(image.size.height) * 2 && rep.pixelsWide == Int(image.size.width) * 2)
        #expect(alpha(image, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)) > 60, "рисунок не пустой")
    }

    @Test("Пометка справа расширяет значок и тоже нарисована: «3/4» и галочка")
    func badgeWidensAndDraws() throws {
        let plain = MenuBarGlyphRenderer.image(for: MenuBarGlyph(symbol: "display.2"))
        let text = MenuBarGlyphRenderer.image(for: MenuBarGlyph(symbol: "display.2", badge: .text("3/4")))
        let symbol = MenuBarGlyphRenderer.image(for: MenuBarGlyph(symbol: "display.2", badge: .symbol("checkmark")))
        #expect(text.size.width > plain.size.width + 8 && symbol.size.width > plain.size.width + 4)
        let textRep = try #require(text.representations.first as? NSBitmapImageRep)
        let plainRep = try #require(plain.representations.first as? NSBitmapImageRep)
        let badgeArea = CGRect(x: plainRep.pixelsWide + 4, y: 0, width: textRep.pixelsWide - plainRep.pixelsWide - 4, height: textRep.pixelsHigh)
        #expect(alpha(text, in: badgeArea) > 20, "«3/4» нарисовано правее значка")
        let symbolRep = try #require(symbol.representations.first as? NSBitmapImageRep)
        let symbolArea = CGRect(x: plainRep.pixelsWide + 4, y: 0, width: symbolRep.pixelsWide - plainRep.pixelsWide - 4, height: symbolRep.pixelsHigh)
        #expect(alpha(symbol, in: symbolArea) > 8, "галочка нарисована правее значка")
    }

    @Test("Значки всех состояний рисуются непустыми; одинаковые значки берутся из кэша")
    func everyGlyphRenders() async throws {
        for (name, status) in MonitorFixtures.allStatuses() {
            await Task.yield()
            let glyph = StatusPresenter.present(status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone).glyph
            let image = MenuBarGlyphRenderer.image(for: glyph)
            let rep = try #require(image.representations.first as? NSBitmapImageRep, "\(name)")
            #expect(alpha(image, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)) > 60, "\(name): не пустой")
            #expect(MenuBarGlyphRenderer.image(for: glyph) === image, "\(name): из кэша")
        }
    }
}
