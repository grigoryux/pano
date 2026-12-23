import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Макет стола — чистые решения: где корпус и экран каждого монитора, где его подпись, где петли тройного и какое окно где нарисовано.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Макет стола: корпуса, подписи, петли")
struct StageLayoutTests {
    private typealias F = MonitorFixtures

    /// Настоящая расстановка владельца: три одинаковые створки 2560×1440 в ряд, ноутбук под средней, не по центру.
    static let owner: [CanvasMonitor] = [
        CanvasMonitor(slot: "левая", name: "TriFold-L", bounds: CGRect(x: -2851, y: -1440, width: 2560, height: 1440), presence: .active),
        CanvasMonitor(slot: "средняя", name: "TriFold-M", bounds: CGRect(x: -291, y: -1440, width: 2560, height: 1440), presence: .active),
        CanvasMonitor(slot: "правая", name: "TriFold-R", bounds: CGRect(x: 2269, y: -1440, width: 2560, height: 1440), presence: .active),
        CanvasMonitor(slot: "ноутбук", name: "Экран ноутбука", bounds: CGRect(x: 0, y: 0, width: 2056, height: 1329), presence: .active, isBuiltIn: true),
    ]

    private func widths(_ monitors: [CanvasMonitor], name: CGFloat = 60, note: CGFloat = 130) -> [SlotID: [CGFloat]] {
        Dictionary(uniqueKeysWithValues: monitors.map { ($0.slot, $0.presence == .active ? [name] : [note, name]) })
    }

    @Test("Внешние мониторы подписаны сверху, ноутбук под ними — снизу: сверху у него чужой монитор")
    func captionSides() throws {
        let size = CGSize(width: 1072, height: StageLayout.height(for: 1072, monitors: Self.owner, captions: widths(Self.owner)))
        let layout = StageLayout(monitors: Self.owner, size: size, captions: widths(Self.owner))
        for slot in ["левая", "средняя", "правая"] as [SlotID] {
            #expect(layout.device(slot)?.caption?.side == .above, "«\(slot)»")
        }
        #expect(layout.device("ноутбук")?.caption?.side == .below)
    }

    @Test("Монитор зажат сверху и снизу — подпись внутри экрана; крайние подписаны снаружи")
    func captionInside() {
        let stack = (0..<3).map { index in
            CanvasMonitor(
                slot: SlotID("\(index)"), name: "M\(index)", bounds: CGRect(x: 0, y: CGFloat(index) * 1080, width: 1920, height: 1080), presence: .active)
        }
        let layout = StageLayout(monitors: stack, size: CGSize(width: 400, height: 700), captions: widths(stack))
        #expect(layout.devices.map { $0.caption?.side } == [.above, .inside, .below])
    }

    @Test("Подпись не лежит ни на чужом мониторе, ни на другой подписи, и всё вместе — внутри макета", arguments: [300.0, 612.0, 1072.0, 1552.0])
    func captionsAreClear(width: Double) throws {
        let sets: [(String, [CanvasMonitor])] = [
            ("владелец", Self.owner), ("полный", F.completeSet.monitors), ("без правой", F.missingRight.monitors),
            ("ждём правую", F.lateRight(waitingFor: 7).monitors), ("второй вход", F.duplicateSet.monitors), ("вытолкнут", F.ghostShifted.monitors),
        ]
        for (name, monitors) in sets {
            let captions = widths(monitors)
            let size = CGSize(width: width, height: StageLayout.height(for: width, monitors: monitors, captions: captions))
            let layout = StageLayout(monitors: monitors, size: size, captions: captions)
            let stage = CGRect(origin: .zero, size: size).insetBy(dx: -0.6, dy: -0.6)
            for device in layout.devices {
                #expect(stage.contains(device.geometry.outer), "\(name) при \(width): «\(device.id)» \(device.geometry.outer) вылез из \(size)")
                let caption = try #require(device.caption)
                #expect(stage.contains(caption.rect), "\(name) при \(width): подпись «\(device.id)» \(caption.rect) вылезла из \(size)")
                for other in layout.devices where other.id != device.id {
                    #expect(!other.geometry.outer.insetBy(dx: 0.5, dy: 0.5).intersects(caption.rect), "\(name) при \(width): подпись «\(device.id)» легла на «\(other.id)»")
                    if let second = other.caption {
                        #expect(!second.rect.insetBy(dx: 0.5, dy: 0.5).intersects(caption.rect), "\(name) при \(width): подписи «\(device.id)» и «\(other.id)» налезают")
                    }
                }
                if caption.side != .inside {
                    #expect(!device.geometry.body.insetBy(dx: 0.5, dy: 0.5).intersects(caption.rect), "\(name): подпись снаружи не лежит на своём мониторе")
                }
            }
        }
    }

    @Test("Подпись не влезает целиком — короткий вариант: на узком мониторе остаётся имя без примечания")
    func shorterVariant() throws {
        let monitors = F.missingRight.monitors
        let captions = widths(monitors, name: 50, note: 130)
        let wide = StageLayout(monitors: monitors, size: CGSize(width: 1072, height: 600), captions: captions)
        #expect(wide.device(F.right)?.caption?.variant == 0)
        let narrow = StageLayout(monitors: monitors, size: CGSize(width: 300, height: 200), captions: captions)
        #expect(narrow.device(F.right)?.caption?.variant == 1)
    }

    @Test("Высоты меньше нужной — мониторы ужимаются, а не обрезаются; больше — макет стоит по середине")
    func fitsHeight() {
        let captions = widths(Self.owner)
        let low = StageLayout(monitors: Self.owner, size: CGSize(width: 1072, height: 240), captions: captions)
        let area = CGRect(x: 0, y: 0, width: 1072, height: 240).insetBy(dx: -0.6, dy: -0.6)
        #expect(low.devices.allSatisfy { area.contains($0.geometry.outer) && area.contains($0.caption?.rect ?? .zero) })
        let ideal = StageLayout.height(for: 1072, monitors: Self.owner, captions: captions)
        let high = StageLayout(monitors: Self.owner, size: CGSize(width: 1072, height: ideal + 100), captions: captions)
        let top = high.devices.compactMap { $0.caption?.rect.minY }.min() ?? 0
        let bottom = ideal + 100 - (high.devices.compactMap { $0.caption?.rect.maxY }.max() ?? 0)
        #expect(abs(top - bottom) < 1.5 && top > 40, "сверху \(top), снизу \(bottom)")
    }

    @Test("Экран — внутри корпуса, вырез — у верхнего края экрана ноутбука, основание — под крышкой и шире неё; вырез только у высоких экранов")
    func deviceGeometry() throws {
        let layout = StageLayout(monitors: Self.owner, size: CGSize(width: 1072, height: 460))
        for device in layout.devices {
            let geometry = device.geometry
            #expect(geometry.body.contains(geometry.screen) && geometry.bezel >= 1 && geometry.bezel <= 5)
            #expect((geometry.base != nil) == device.monitor.isBuiltIn && (geometry.notch != nil) == device.monitor.isBuiltIn)
        }
        let laptop = try #require(layout.device("ноутбук")).geometry
        let base = try #require(laptop.base)
        #expect(base.minX < laptop.body.minX && base.maxX > laptop.body.maxX && abs(base.minY - laptop.body.maxY) < 0.01)
        let notch = try #require(laptop.notch)
        #expect(laptop.screen.contains(notch) && abs(notch.midX - laptop.screen.midX) < 0.01 && notch.minY == laptop.screen.minY)
        #expect(!DeviceGeometry.hasNotch(CGRect(x: 0, y: 0, width: 1728, height: 1080), isBuiltIn: true), "разрешение без полосы у выреза")
        #expect(!DeviceGeometry.hasNotch(CGRect(x: 0, y: 0, width: 1512, height: 982), isBuiltIn: false), "внешний монитор выреза не имеет")
    }

    @Test("Ноутбук вплотную к монитору сбоку: основание не заходит на соседа")
    func baseStopsAtNeighbour() throws {
        let monitors = [
            CanvasMonitor(slot: "ноутбук", name: "Экран ноутбука", bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), presence: .active, isBuiltIn: true),
            CanvasMonitor(slot: "внешний", name: "Studio", bounds: CGRect(x: 1512, y: -300, width: 2560, height: 1440), presence: .active),
        ]
        let layout = StageLayout(monitors: monitors, size: CGSize(width: 900, height: 420))
        let base = try #require(layout.device("ноутбук")?.geometry.base)
        let other = try #require(layout.device("внешний")).geometry.body
        #expect(!base.intersects(other), "основание \(base) зашло на соседа \(other)")
        #expect(base.minX < layout.devices[0].geometry.body.minX, "со свободной стороны — выступает")
    }

    @Test("Петли: по две на стык соседних створок тройного монитора; у обычных мониторов и у отодвинутой створки их нет")
    func hinges() {
        #expect(StageLayout(monitors: Self.owner, size: CGSize(width: 1072, height: 460)).hinges.count == 4)
        var apart = Self.owner
        apart[2].bounds = apart[2].bounds.offsetBy(dx: 900, dy: 0)
        #expect(StageLayout(monitors: apart, size: CGSize(width: 1072, height: 460)).hinges.count == 2)
        var missing = Self.owner
        missing[1].presence = .ghost(waitingSince: nil)
        #expect(StageLayout(monitors: missing, size: CGSize(width: 1072, height: 460)).hinges.isEmpty, "средней нет — петель нет")
        let plain = (0..<2).map {
            CanvasMonitor(slot: SlotID("\($0)"), name: "DELL", bounds: CGRect(x: CGFloat($0) * 1920, y: 0, width: 1920, height: 1080), presence: .active)
        }
        #expect(StageLayout(monitors: plain, size: CGSize(width: 600, height: 300)).hinges.isEmpty)
    }
}

@Suite("Подпись монитора на макете")
struct StageCaptionTests {
    private typealias F = MonitorFixtures

    @Test("Подключённый — имя; показан другой стол — «стол 2» рядом; не подключён, ждём, не узнан, выключен — словом, требующее внимания — оранжевым")
    func words() {
        let now = F.referenceNow
        var monitor = CanvasMonitor(slot: "правая", name: "TriFold-R", bounds: CGRect(x: 0, y: 0, width: 100, height: 60), presence: .active)
        #expect(StageCaption.variants(for: monitor, now: now) == [StageCaption(name: "TriFold-R")])
        let desk = DesktopOnScreen(id: "d2", kind: .regular(number: 2), isCurrent: false)
        #expect(StageCaption.variants(for: monitor, now: now, viewed: desk).first == StageCaption(name: "TriFold-R", note: "стол 2", tone: .accent))
        monitor.presence = .ghost(waitingSince: nil)
        #expect(StageCaption.variants(for: monitor, now: now).first == StageCaption(name: "TriFold-R", note: "не подключён", tone: .quiet))
        #expect(StageCaption.variants(for: monitor, now: now, unrecognized: true).first?.note == "не узнан")
        #expect(StageCaption.variants(for: monitor, now: now, unrecognized: true).first?.tone == .orange)
        monitor.presence = .ghost(waitingSince: now.addingTimeInterval(-7))
        #expect(StageCaption.variants(for: monitor, now: now).first == StageCaption(name: "TriFold-R", note: "ждём · 7 с", tone: .orange))
        monitor.presence = .inactive
        #expect(StageCaption.variants(for: monitor, now: now).first?.note == "выключен")
    }

    @Test("Второй вход: коротко остаётся «второй вход», а не имя — имя у него то же, что у оригинала")
    func duplicate() {
        let monitor = CanvasMonitor(
            slot: "средняя 2", name: "TriFold-M", bounds: CGRect(x: 0, y: 0, width: 100, height: 60), presence: .active, duplicateOf: "средняя")
        let variants = StageCaption.variants(for: monitor, now: F.referenceNow)
        #expect(variants.map(\.note) == ["второй вход", "второй вход", "второй"] && variants.dropFirst().allSatisfy { $0.name == nil })
        #expect(variants.allSatisfy { $0.tone == .orange })
    }

    @Test("Малый макет в меню подписывает только монитор, с которым что-то не так")
    func compact() {
        let now = F.referenceNow
        #expect(F.completeSet.monitors.allSatisfy { StageCaption.variants(for: $0, now: now, compact: true).isEmpty })
        let late = F.lateRight(waitingFor: 7).monitors.flatMap { StageCaption.variants(for: $0, now: now, compact: true) }
        #expect(late == [StageCaption(note: "ждём · 7 с", tone: .orange)])
    }

    @Test("Мера ширины не меньше, чем рисует вид: подпись не получает многоточия")
    @MainActor
    func width() {
        let short = StageCaption(name: "TriFold-R").width
        let long = StageCaption(name: "TriFold-R", note: "ждём · 7 с", tone: .orange).width
        #expect(short > 50 && short < 70, "\(short)")
        #expect(long > short + 50 && long < short + 80, "\(long)")
    }
}

@Suite("Окна на макете")
struct StageWindowsTests {
    private typealias F = MonitorFixtures

    private func layout(_ canvas: MonitorsCanvasModel, width: CGFloat = 1072) -> StageLayout {
        StageLayout(monitors: canvas.monitors, size: CGSize(width: width, height: StageLayout.height(for: width, monitors: canvas.monitors)))
    }

    private func windows(_ canvas: MonitorsCanvasModel, _ layout: StageLayout, returning: Bool = false) -> [StageWindow] {
        StageWindows.make(
            canvas: canvas, devices: layout.devices, desktop: { canvas.desktops(for: $0)?.current?.id }, returning: returning)
    }

    @Test("Окна открытых столов — внутри экранов своих мониторов, номера не повторяются, переднее у каждого монитора — одно и последнее")
    func windowsStayInside() throws {
        let canvas = F.withWindows
        let layout = layout(canvas)
        let shown = windows(canvas, layout)
        #expect(shown.count >= 9)
        #expect(Set(shown.map(\.id)).count == shown.count, "номера не повторяются")
        for window in shown {
            let screen = try #require(layout.device(window.slot)).geometry.screen
            #expect(screen.insetBy(dx: -0.01, dy: -0.01).contains(window.rect), "\(window.id)")
        }
        for device in layout.devices {
            let own = shown.filter { $0.slot == device.id }
            guard !own.isEmpty else { continue }
            #expect(own.filter(\.isFront).count == 1 && own.last?.isFront == true, "«\(device.id)»")
        }
    }

    @Test("Мышь над «Вернуть»: те же самые окна (номера те же), сдвинутые стоят на своих записанных местах, остальные не шелохнулись")
    func returningMovesTheSameWindows() throws {
        let canvas = F.withWindows
        let layout = layout(canvas)
        let before = windows(canvas, layout)
        let after = windows(canvas, layout, returning: true)
        #expect(Set(before.map(\.id)) == Set(after.map(\.id)), "окна едут, а не пропадают и появляются")
        let misplaced = before.filter(\.isMisplaced)
        #expect(!misplaced.isEmpty)
        for window in before {
            let moved = try #require(after.first { $0.id == window.id })
            if window.isMisplaced {
                let source = try #require(canvas.desks.windows.first { $0.id == window.id })
                let ghost = try #require(canvas.ghosts.first { $0.id == source.misplacedGhostID })
                let device = try #require(layout.device(ghost.slot))
                let place = try #require(canvas.globalFrame(of: ghost))
                let target = device.geometry.rect(place, in: device.monitor.bounds).intersection(device.geometry.screen)
                #expect(abs(moved.rect.minX - target.minX) < 0.01 && abs(moved.rect.minY - target.minY) < 0.01, "\(window.id): \(moved.rect) против \(target)")
                #expect(moved.rect != window.rect, "\(window.id) сдвинулось")
            } else {
                #expect(moved.rect == window.rect, "\(window.id) стоит на месте — не двигается")
            }
        }
    }

    @Test("Наведение на «Вернуть» не меняет, что поверх чего: порядок наложения общий для всех мониторов; трогаются окна по одному, слева направо")
    func stackingAndTurns() throws {
        let canvas = MonitorsCanvasModel(monitors: F.monitors(), ghosts: F.windowGhosts(), desks: DeskScenes.heaped())
        let layout = layout(canvas)
        let before = windows(canvas, layout)
        let after = windows(canvas, layout, returning: true)
        #expect(before.map(\.id) == after.map(\.id), "иначе окно выскакивало бы вперёд ещё до отлёта")
        let moving = after.filter(\.isMisplaced).sorted { $0.moveOrder < $1.moveOrder }
        #expect(moving.map(\.moveOrder) == Array(0..<8), "у каждого своя очередь")
        let columns = try moving.map { try #require(layout.device($0.slot)).geometry.body.minX }
        #expect(columns == columns.sorted(), "сначала левая панель, потом средняя и правая")
        #expect(after.filter { !$0.isMisplaced }.allSatisfy { $0.moveOrder == 0 })
        #expect(Set(before.map(\.slot)) == [F.laptop] && Set(after.map(\.slot)).count == 4)
    }

    @Test("Едет само окно, а не макет: место окна меняется от «Вернуть» и не меняется, когда растёт окно программы")
    func placeFollowsTheWindowOnly() throws {
        let canvas = F.withWindows
        let narrow = windows(canvas, layout(canvas, width: 612))
        let wide = windows(canvas, layout(canvas, width: 1552))
        #expect(narrow.map(\.place) == wide.map(\.place) && narrow.map(\.rect) != wide.map(\.rect))
        let returned = windows(canvas, layout(canvas, width: 612), returning: true)
        for window in narrow {
            let moved = try #require(returned.first { $0.id == window.id })
            #expect((moved.place != window.place) == window.isMisplaced, "\(window.id)")
        }
    }

    @Test("Угол окна в углу экрана скруглён, как экран, — на рамку монитора он не вылезает; в стороне от угла экран ничего не требует")
    func cornersFollowTheScreen() throws {
        let device = try #require(layout(F.withWindows).device(F.middle))
        let screen = device.geometry.screen
        let radius = device.geometry.screenRadius
        #expect(radius > 2)
        #expect(device.geometry.corners(of: screen) == CornerRadii().atLeast(radius), "развёрнутое окно повторяет экран")
        let half = CGRect(x: screen.minX, y: screen.minY, width: screen.width / 2, height: screen.height)
        #expect(device.geometry.corners(of: half) == CornerRadii(topLeading: radius, topTrailing: 0, bottomLeading: radius, bottomTrailing: 0))
        #expect(device.geometry.corners(of: screen.insetBy(dx: radius + 0.1, dy: radius + 0.1)) == CornerRadii())
        let near = device.geometry.corners(of: screen.insetBy(dx: 1, dy: 1))
        #expect(abs(near.topLeading - (radius - 1)) < 0.001 && abs(near.bottomTrailing - (radius - 1)) < 0.001, "в точке от края — вокруг того же центра")
        let laptop = try #require(layout(F.withWindows).device(F.laptop)).geometry
        #expect(laptop.corners(of: laptop.screen).bottomLeading == laptop.screenBottomRadius, "низ крышки почти прямой")
    }

    @Test("Окно возвращается на другой монитор: на макете оно встаёт на тот монитор, а не вылезает из прежнего")
    func returningToAnotherMonitor() throws {
        var canvas = F.withWindows
        let source = try #require(canvas.desks.windows.first { $0.isMisplaced })
        let id = source.id
        let ghostIndex = try #require(canvas.ghosts.firstIndex { $0.id == source.misplacedGhostID })
        let target: SlotID = source.slot == F.left ? F.middle : F.left
        canvas.ghosts[ghostIndex].slot = target
        canvas.ghosts[ghostIndex].desktopID = nil
        let layout = layout(canvas)
        let moved = try #require(windows(canvas, layout, returning: true).first { $0.id == id })
        let screen = try #require(layout.device(target)).geometry.screen
        #expect(moved.slot == target)
        #expect(screen.insetBy(dx: -0.01, dy: -0.01).contains(moved.rect))
    }

    @Test("Окно во весь экран — без строки заголовка, и под вырезом камеры тоже; развёрнутое под строкой меню — обычное")
    func fullScreen() throws {
        let bounds = CGRect(x: 0, y: 0, width: 2056, height: 1329)
        let belowMenuBar = CGRect(x: 0, y: 39, width: 2056, height: 1290)
        #expect(StageWindows.covers(bounds, bounds) && !StageWindows.covers(belowMenuBar, bounds))
        let laptop = CanvasMonitor(slot: "ноутбук", name: "Экран ноутбука", bounds: bounds, presence: .active, isBuiltIn: true)
        for (kind, bare) in [(DesktopOnScreen.Kind.fullScreen, true), (.regular(number: 1), false)] {
            let canvas = MonitorsCanvasModel(monitors: [laptop], desks: DesksSnapshot(
                source: .exact,
                screens: [ScreenDesktops(slot: "ноутбук", desktops: [DesktopOnScreen(id: "d", kind: kind, isCurrent: true)])],
                windows: [DeskWindow(id: "w", slot: "ноутбук", frame: belowMenuBar, desktopID: "d")]))
            let window = try #require(windows(canvas, layout(canvas)).first)
            #expect(window.isFullScreen == bare, "\(kind)")
        }
    }

    @Test("Значок — не крупнее предела и не вылезает из окна", arguments: [300.0, 1072.0, 1552.0])
    func icons(width: Double) {
        let canvas = F.withWindows
        let layout = layout(canvas, width: width)
        for window in windows(canvas, layout) {
            guard let icon = window.icon else { continue }
            #expect(icon.size <= StageWindows.IconSize.stage.cap && icon.size >= StageWindows.IconSize.stage.minimum)
            #expect(window.rect.contains(CGRect(x: icon.center.x - icon.size / 2, y: icon.center.y - icon.size / 2, width: icon.size, height: icon.size)))
        }
    }
}
