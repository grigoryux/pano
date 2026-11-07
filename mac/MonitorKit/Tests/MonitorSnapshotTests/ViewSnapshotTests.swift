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

    /// Сколько пикселей отличается от ровного фона (есть ли рисунок вообще): стекло на листе пропадает целиком, и жёлтого знака
    /// при этом нет — детектор знака такой брак не видит.
    private func ink<V: View>(_ view: V, scheme: ColorScheme = .light) throws -> (yellow: Int, ink: Int) {
        let framed = ZStack {
            (scheme == .dark ? Color(white: 0.2) : Color(white: 0.9))
            view
        }
        let output = try #require(SnapshotRenderer.render(framed, width: 240, height: 90, scale: 1, colorScheme: scheme))
        let pixels = try #require(Pixels(output.image))
        let background = pixels.rgb(1, 1)
        let drawn = pixels.count { r, g, b in abs(r - background.r) > 12 || abs(g - background.g) > 12 || abs(b - background.b) > 12 }
        return (pixels.count(isForbiddenSignYellow), drawn)
    }

    @Test("Детектор «запрещающего знака» видит системные переключатель, ползунок и кнопку без рамки; наши двойники рисуются как есть")
    func detectorWorks() throws {
        struct Canary: View {
            @State var on = true
            var body: some View { Toggle("Обычный", isOn: $on).padding(20) }
        }
        struct SwitchCanary: View {
            @State var on = true
            var body: some View { Toggle("x", isOn: $on).toggleStyle(.switch).labelsHidden() }
        }
        struct SliderCanary: View {
            @State var value = 60.0
            var body: some View { Slider(value: $value, in: 0...100).frame(width: 180) }
        }
        struct OurSwitch: View {
            @State var on = true
            var body: some View { Toggle("Свой", isOn: $on).labelsHidden().toggleStyle(PanoSwitchStyle()) }
        }
        struct OurSlider: View {
            @State var value = 60.0
            var body: some View {
                PanoSlider(value: $value, in: 0...100, step: 5, showsSuns: true, accessibilityLabel: "Яркость").frame(width: 200)
            }
        }
        #expect(try ink(Canary()).yellow > 50, "системный Toggle в ImageRenderer рисуется знаком — детектор его видит")
        #expect(try ink(SwitchCanary()).yellow > 50, "системный переключатель — тоже знак: на листе нужен двойник")
        #expect(try ink(SliderCanary()).yellow > 50, "системный ползунок — тоже знак")
        #expect(try ink(Button("Весь журнал") {}.buttonStyle(.borderless)).yellow > 50, "кнопка без рамки — знак: вместо неё свой тихий стиль")
        for scheme in [ColorScheme.light, .dark] {
            let ours = try ink(OurSwitch(), scheme: scheme)
            #expect(ours.yellow == 0 && ours.ink > 100, "наш переключатель рисуется (\(scheme)): \(ours)")
            let slider = try ink(OurSlider(), scheme: scheme)
            #expect(slider.yellow == 0 && slider.ink > 300, "наш ползунок рисуется (\(scheme)): \(slider)")
            let bordered = try ink(Button("Запомнить") {}.buttonStyle(.bordered).controlSize(.large), scheme: scheme)
            #expect(bordered.yellow == 0 && bordered.ink > 500, "системная кнопка с рамкой рисуется как есть (\(scheme)): \(bordered)")
            let prominent = try ink(Button("Вернуть") {}.buttonStyle(.borderedProminent).controlSize(.large), scheme: scheme)
            #expect(prominent.yellow == 0 && prominent.ink > 500, "и заметная тоже (\(scheme)): \(prominent)")
            let quiet = try ink(Button("Весь журнал") {}.buttonStyle(QuietLinkButtonStyle()), scheme: scheme)
            #expect(quiet.yellow == 0 && quiet.ink > 50, "наш тихий стиль рисуется (\(scheme)): \(quiet)")
        }
        // Замер 20.10: стекло на листе рисуется ненадёжно (в светлой теме пропадало целиком, вместе с надписью). Поэтому стекла на
        // страницах нет, а у плавающего сообщения на листе — плотный двойник (`FloatingGlass`).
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
            let model = AppModel.showcase { $0.pane = pane }
            for scheme in [ColorScheme.light, .dark] {
                let output = try #require(render(PaneView(pane: pane, model: model), width: 720, scheme: scheme), "\(pane): \(scheme)")
                #expect(output.png.count > 10_000, "\(pane): непустая (тексты стали короче — пустой лист весит в разы меньше)")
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

    // MARK: Шапка

    @Test("«Нужен доступ» в шапке: оранжевые значок и текст на подложке кнопки (а не белое на оранжевом) — контраст не ниже 4,5:1 в обеих темах")
    func accessButtonContrast() throws {
        func luminance(_ color: (r: Int, g: Int, b: Int)) -> Double {
            func channel(_ value: Int) -> Double {
                let x = Double(value) / 255
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
        }
        for scheme in [ColorScheme.light, .dark] {
            let model = AppModel.showcase { $0.permission = .notGranted }
            let view = ZStack(alignment: .leading) {
                StaticWindowGlass(amount: WindowGlassRule.standard)
                ToolbarAccessButton(model: model, chrome: .drawn)
                    .fixedSize()
                    .padding(.leading, 20)
            }
            let output = try #require(SnapshotRenderer.render(view, width: 240, height: 60, scale: 2, colorScheme: scheme))
            let pixels = try #require(Pixels(output.image))
            // Подложка кнопки — в её левом поле до значка, посередине по высоте.
            let background = pixels.rgb(2 * 26, 2 * 30)
            // Цвет надписи — самый «оранжевый» пиксель (края букв смешаны с подложкой и бледнее).
            var text = background
            var best = Int.min
            for y in 0..<pixels.height {
                for x in 0..<pixels.width {
                    let color = pixels.rgb(x, y)
                    if color.r - color.b > best {
                        best = color.r - color.b
                        text = color
                    }
                }
            }
            #expect(best > 120, "\(scheme): надпись оранжевая: \(text)")
            let (first, second) = (luminance(text), luminance(background))
            let ratio = (max(first, second) + 0.05) / (min(first, second) + 0.05)
            #expect(ratio >= 4.5, "\(scheme): контраст \(ratio) — текст \(text), подложка \(background)")
        }
    }

    @Test("Шапка с капсулами расстановок на 1100 и 660 pt рисуется в обеих темах без «запрещающего знака» — в тех состояниях, что на листе: шесть, прежние мониторы, второй вход не решён, «занято», пусто, полоса свёрнута")
    func headerStatesRender() async throws {
        let busy = AppModel.showcase {
            $0.newMonitors(.carried)
            $0.activity = .applyingArrangement
            $0.applyingArrangement = ArrangementApply(id: MonitorFixtures.carriedArrangements()[1].id, kind: .switching)
        }
        let crowded = AppModel.showcase {
            $0.permission = .notGranted
            $0.installedUpdate = InstalledUpdate(version: "0.1.0 (75)")
        }
        let cases: [(String, AppModel)] = [
            ("обычный день", AppModel.showcase { _ in }),
            ("шесть расстановок", AppModel.showcase { $0.manyArrangements() }),
            ("прежние мониторы", AppModel.showcase { $0.newMonitors(.carry) }),
            ("второй вход не решён", AppModel.showcase { $0.newMonitors(.duplicate) }),
            ("занято", busy),
            ("пусто", AppModel.showcase { $0.noArrangements() }),
            ("нужен доступ и новая сборка", crowded),
        ]
        // Лист показывает то, что написано в подписях его ячеек.
        let undecided = try #require(cases[3].1.arrangementStrip)
        #expect(undecided.source == .predecessor(setID: MonitorFixtures.oldSetID) && !undecided.enabled)
        #expect(undecided.hint == "Сначала решите про второй вход TriFold-M", "\(undecided.hint as Any)")
        let applying = try #require(busy.arrangementStrip)
        #expect(applying.chips.map(\.name) == ["Первая", "Вторая"] && !applying.enabled)
        let marks = applying.chips.map { ArrangementChipLook.make(chip: $0, strip: applying, applying: busy.applyingArrangement, activity: busy.activity).mark }
        #expect(marks == [.check, .busy], "«…» — на «Вторая», «✓» — на «Первая»: \(marks)")
        #expect(cases[5].1.arrangementStrip == nil, "пусто: в шапке только «+ Новая расстановка»")
        let narrow = crowded.toolbarSpec
        #expect(ArrangementStripFit.layout(strip: narrow.arrangements, windowWidth: 660, pageWidth: 660, spec: narrow).collapsed,
                "660 pt с «Нужен доступ» и «Перезапустить»: полоса свёрнута")

        for (name, model) in cases {
            for width in [1100.0, 660.0] {
                await Task.yield()
                for scheme in [ColorScheme.light, .dark] {
                    let row = WindowHeaderRow(model: model)
                        .frame(width: width)
                        .background(StaticWindowGlass(amount: model.settings.windowGlass))
                    let output = try #require(render(row, width: width, scheme: scheme, height: WindowHeaderRow.height), "\(name), \(width)")
                    #expect(output.png.count > 3_000, "\(name), \(width) в \(scheme): непустая")
                    let pixels = try #require(Pixels(output.image))
                    #expect(pixels.count(isForbiddenSignYellow) == 0, "\(name), \(width) в \(scheme): нет «запрещающего знака»")
                }
            }
        }
    }

    // MARK: Новые мониторы

    @Test("Новый тройной монитор по шагам (второй вход → перенести → перенесено): окно рисуется в обеих темах без «запрещающего знака», шаги различимы глазами, а заголовок и капсулы — те, что обещает лист")
    func newMonitorStepsRender() async throws {
        var light: [AppModel.Showcase.NewMonitorsStep: Pixels] = [:]
        for step in AppModel.Showcase.NewMonitorsStep.allCases {
            await Task.yield()
            let model = AppModel.showcase { $0.newMonitors(step) }
            switch step {
            case .duplicate:
                #expect(model.presentation.title == "TriFold-M подключён дважды" && model.presentation.callToAction?.title == "Спрятать")
                #expect(model.arrangementStrip?.enabled == false, "капсулы прежних погашены до решения")
            case .carry:
                #expect(model.presentation.title == "Новые мониторы" && model.presentation.callToAction?.title == "Перенести")
                #expect(model.arrangementStrip?.source == .predecessor(setID: MonitorFixtures.oldSetID) && model.arrangementStrip?.enabled == true)
            case .carried:
                #expect(model.presentation.title == "Всё на месте", "\(model.presentation.title)")
                #expect(model.arrangementStrip?.source == .current && model.arrangementStrip?.chips.map(\.name) == ["Первая", "Вторая"])
                #expect(model.activeArrangement?.name == "Первая" && model.arrangementStrip?.offersNew == true)
            }
            var themes: [Data] = []
            for scheme in [ColorScheme.light, .dark] {
                let output = try #require(
                    render(MainWindow(model: model).frame(width: 960, height: 760), width: 960, scheme: scheme, height: 760), "\(step) в \(scheme)")
                #expect(output.png.count > 20_000, "\(step) в \(scheme): непустая")
                let pixels = try #require(Pixels(output.image))
                #expect(pixels.count(isForbiddenSignYellow) == 0, "\(step) в \(scheme): нет «запрещающего знака»")
                themes.append(output.png)
                if scheme == .light { light[step] = pixels }
            }
            #expect(themes[0] != themes[1], "\(step): темы различаются")
        }
        let steps = AppModel.Showcase.NewMonitorsStep.allCases
        for (index, first) in steps.enumerated() {
            for second in steps[(index + 1)...] {
                let a = try #require(light[first])
                let b = try #require(light[second])
                #expect(a.differenceRatio(with: b) > 0.002, "шаги «\(first)» и «\(second)» различимы глазами: \(a.differenceRatio(with: b))")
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

    @Test("Стол: отсутствующий экран пунктиром, опаздывающая панель оранжевая, окна стола видны, не на своих местах — в оранжевой рамке")
    func canvasStatesDiffer() async throws {
        let now = MonitorFixtures.referenceNow
        func canvas(_ model: MonitorsCanvasModel, ghosts: Bool = false) throws -> Pixels {
            let output = try #require(render(CanvasCard(canvas: model, now: now, showsGhosts: ghosts).frame(width: 640), width: 640, scheme: .light))
            return try #require(Pixels(output.image))
        }
        func orange(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 225 && g > 100 && g < 175 && b < 90 }
        func orangeish(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 90 && g < 190 && b < 150 && r - b > 80 }

        let complete = try canvas(MonitorFixtures.completeSet)
        let missing = try canvas(MonitorFixtures.missingRight)
        let late = try canvas(MonitorFixtures.lateRight(waitingFor: 7))
        let windows = try canvas(MonitorFixtures.withWindows)
        var tidy = MonitorFixtures.withWindows
        tidy.desks.windows = tidy.desks.windows.map { var window = $0; window.misplacedGhostID = nil; return window }
        let inPlace = try canvas(tidy)

        #expect(complete.differenceRatio(with: missing) > 0.003, "пунктир на месте правой панели меняет картинку")
        #expect(complete.differenceRatio(with: late) > 0.003)
        #expect(missing.differenceRatio(with: late) > 0.0005, "«не подключён» и «ждём · 7 с» различимы")
        #expect(complete.differenceRatio(with: windows) > 0.03, "окна открытых столов закрашивают заметную часть экранов")

        #expect(complete.count(orange) < 20, "в полном наборе оранжевого нет")
        #expect(late.count(orange) > 150, "опаздывающая панель нарисована оранжевым пунктиром")
        #expect(inPlace.count(orangeish) < 20, "все окна на местах — оранжевого нет")
        #expect(windows.count(orangeish) > 150, "окна не на своих местах — в оранжевой рамке")
    }

    @Test("Второй вход монитора — сплошная оранжевая рамка и «второй вход» на плитке (и в легенде); без него оранжевого нет")
    func duplicateTileIsOrange() throws {
        let now = MonitorFixtures.referenceNow
        func orange(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 225 && g > 100 && g < 175 && b < 90 }
        func canvas(_ model: MonitorsCanvasModel) throws -> Pixels {
            let output = try #require(render(CanvasCard(canvas: model, now: now).frame(width: 640), width: 640, scheme: .light))
            return try #require(Pixels(output.image))
        }
        let duplicate = try canvas(MonitorFixtures.duplicateSet)
        #expect(duplicate.count(orange) > 150, "второй вход нарисован оранжевым: \(duplicate.count(orange))")
        #expect(duplicate.count(isForbiddenSignYellow) == 0)
        #expect(try canvas(MonitorFixtures.replacedSet).count(orange) < 20, "второй вход спрятан — оранжевого нет")
    }

    @Test("Пунктир отсутствующего, легший под настоящую плитку, её не перекрашивает: настоящая сверху, её цвет на месте; торчащая часть пунктира видна")
    func ghostsUnderLiveTiles() throws {
        let now = MonitorFixtures.referenceNow
        // Собрано в обход моста (мост такое место вытолкнул бы): ожидаемый монитор лёг на правую нижнюю четверть подключённого.
        let live = CGRect(x: 0, y: 0, width: 2000, height: 1200)
        let model = MonitorsCanvasModel(monitors: [
            CanvasMonitor(slot: "левая", name: "TriFold-L", bounds: live, presence: .active, link: .direct),
            CanvasMonitor(slot: "средняя", name: "TriFold-M", bounds: live.offsetBy(dx: 1000, dy: 600), presence: .ghost(waitingSince: now.addingTimeInterval(-7))),
        ])
        let size = CGSize(width: 600, height: CanvasTransform.height(for: 600, bounds: model.bounds, padding: 0))
        let output = try #require(render(
            MonitorsCanvas(canvas: model, now: now, padding: 0).frame(width: size.width, height: size.height),
            width: size.width, scheme: .light, height: size.height))
        let pixels = try #require(Pixels(output.image))
        let transform = CanvasTransform(bounds: model.bounds, fitting: size, padding: 0)
        func orange(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 90 && g < 190 && b < 150 && r - b > 80 }
        func orangeCount(in rect: CGRect) -> Int {
            var total = 0
            for y in Int(rect.minY.rounded(.up))..<min(pixels.height, Int(rect.maxY)) {
                for x in Int(rect.minX.rounded(.up))..<min(pixels.width, Int(rect.maxX)) {
                    let (r, g, b) = pixels.rgb(x, y)
                    if orange(r, g, b) { total += 1 }
                }
            }
            return total
        }
        let tile = transform.canvasRect(live)
        let ghost = transform.canvasRect(model.monitors[1].bounds)
        let shared = tile.intersection(ghost).insetBy(dx: 3, dy: 3)
        #expect(orangeCount(in: shared) == 0, "под настоящей плиткой пунктира и подписи «ждём» не видно: \(orangeCount(in: shared))")
        // Цвет плитки в общей части — как в свободной от пунктира части той же плитки.
        let inside = pixels.rgb(Int(shared.midX), Int(shared.midY))
        let free = pixels.rgb(Int(tile.minX + tile.width * 0.25), Int(tile.minY + tile.height * 0.75))
        #expect(abs(inside.r - free.r) <= 2 && abs(inside.g - free.g) <= 2 && abs(inside.b - free.b) <= 2, "\(inside) против \(free)")
        let outside = CGRect(x: tile.maxX, y: ghost.minY, width: ghost.maxX - tile.maxX, height: ghost.height)
        #expect(orangeCount(in: outside) > 50, "торчащая часть пунктира нарисована: \(orangeCount(in: outside))")
    }

    @Test("Места окон (пунктир, куда встанут) — только в «Что изменится»: без него стол с местами и без них одинаков")
    func ghostsOnlyInPreview() async throws {
        let now = MonitorFixtures.referenceNow
        func canvas(_ model: MonitorsCanvasModel, ghosts: Bool) throws -> Pixels {
            let output = try #require(render(CanvasCard(canvas: model, now: now, showsGhosts: ghosts).frame(width: 640), width: 640, scheme: .light))
            return try #require(Pixels(output.image))
        }
        var withoutGhosts = MonitorFixtures.withWindows
        withoutGhosts.ghosts = []
        let calm = try canvas(MonitorFixtures.withWindows, ghosts: false)
        let calmNoGhosts = try canvas(withoutGhosts, ghosts: false)
        let preview = try canvas(MonitorFixtures.withWindows, ghosts: true)
        #expect(calm.differenceRatio(with: calmNoGhosts) < 0.001, "без «Что изменится» сохранённых мест на столе не видно")
        #expect(preview.differenceRatio(with: calm) > 0.002, "в «Что изменится» видно, куда встанут окна")
    }

    @Test("Плитки экранов ровные: в пустом углу плитки цвет одинаковый — без градиента и бликов")
    func tilesAreFlat() async throws {
        let output = try #require(render(
            MonitorsCanvas(canvas: MonitorFixtures.completeSet, now: MonitorFixtures.referenceNow, padding: 0).frame(width: 600, height: 300),
            width: 600, scheme: .light, height: 300))
        let pixels = try #require(Pixels(output.image))
        // Средняя панель — над встроенным, внизу слева от середины: её угол без подписей и точек.
        let samples = [(220, 70), (300, 90), (240, 110)].map { pixels.rgb($0.0, $0.1) }
        for sample in samples.dropFirst() {
            #expect(abs(sample.r - samples[0].r) <= 2 && abs(sample.g - samples[0].g) <= 2 && abs(sample.b - samples[0].b) <= 2,
                    "плитка ровная: \(samples)")
        }
    }

    @Test("Логотип «pano»: пропорции файла 2790:861, «дырки» букв прозрачные, в светлой теме тёмный, в тёмной — светлый")
    func logoRenders() throws {
        func logo(_ scheme: ColorScheme) throws -> Pixels {
            let output = try #require(SnapshotRenderer.render(
                PanoLogo().fill(.primary).frame(width: 279, height: 86.1).background(scheme == .dark ? Color.black : Color.white),
                width: 279, height: 86.1, scale: 2, colorScheme: scheme))
            #expect(output.image.width == 558, "ширина в точках сохранилась")
            return try #require(Pixels(output.image))
        }
        let light = try logo(.light)
        let dark = try logo(.dark)
        // «o»: центр буквы (2471, 318 из 2790×861) — дырка, кольцо (2471, 60) — буква.
        let hole = (x: Int(2471.0 / 2790 * 558), y: Int(318.0 / 861 * 172))
        let ring = (x: Int(2471.0 / 2790 * 558), y: Int(40.0 / 861 * 172))
        #expect(light.rgb(hole.x, hole.y).r > 230, "дырка «o» в светлой теме — фон")
        #expect(light.rgb(ring.x, ring.y).r < 40, "кольцо «o» в светлой теме — тёмное")
        #expect(dark.rgb(hole.x, hole.y).r < 30, "дырка «o» в тёмной теме — фон")
        #expect(dark.rgb(ring.x, ring.y).r > 215, "кольцо «o» в тёмной теме — светлое")
        // Выносной элемент «p» (ножка, 58, 750) — буква; справа от него под «a» (1022, 750) — пусто.
        #expect(light.rgb(Int(58.0 / 2790 * 558), Int(750.0 / 861 * 172)).r < 40, "ножка «p» нарисована")
        #expect(light.rgb(Int(1022.0 / 2790 * 558), Int(750.0 / 861 * 172)).r > 230, "под «a» ничего нет")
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

    @Test("Значки всех состояний (и двух состояний от мониторов: второй вход, перенос расстановок) рисуются непустыми; одинаковые значки берутся из кэша")
    func everyGlyphRenders() async throws {
        let glyphs = MonitorFixtures.allStatuses().map { item in
            (item.name, StatusPresenter.present(item.status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone).glyph)
        } + MonitorFixtures.monitorOffers().map { ($0.name, $0.presentation.glyph) }
        #expect(glyphs.count == MonitorFixtures.allStatuses().count + 2)
        for (name, glyph) in glyphs {
            await Task.yield()
            let image = MenuBarGlyphRenderer.image(for: glyph)
            let rep = try #require(image.representations.first as? NSBitmapImageRep, "\(name)")
            #expect(alpha(image, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)) > 60, "\(name): не пустой")
            #expect(MenuBarGlyphRenderer.image(for: glyph) === image, "\(name): из кэша")
        }
    }
}
