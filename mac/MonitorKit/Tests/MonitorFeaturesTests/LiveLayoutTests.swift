import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Настоящее окно (AppKit: системные списки, ползунки, переключатели), а не листы `ImageRenderer`: листы рисуют копии элементов и
// поломок живой раскладки не показывают. 21.10.2026 у владельца на окне ~1120 pt карточки мониторов налезали друг на друга, а листы
// были ровными: системный список разрешений шириной в самый длинный пункт распирал карточку. Здесь окно поднимается в невидимом
// окне тестов на ширинах от самой узкой до широкой, со столами гуще, чем у владельца, и рамки проверяются по-настоящему.
// С `PANO_RENDER_DIR` окно ещё и снимается в PNG (страница, правые панели, панель из строки меню, обе темы) — смотреть глазами.
// ═══════════════════════════════════════════════════════════════════════════════

/// Столы гуще, чем у владельца (у него на ноутбуке стол с шестью приложениями): на открытом столе каждого монитора восемь
/// приложений, семь — «на всех столах», шесть — «стол неизвестен».
func crowdedDesks() -> DesksSnapshot {
    typealias Apps = MonitorFixtures.Apps
    let all = [Apps.messages, Apps.notes, Apps.mail, Apps.safari, Apps.calendar, Apps.terminal, Apps.preview, Apps.finder, Apps.music, Apps.textEdit]
        .map { AppOnScreen(bundleID: $0) }
    var desks = MonitorFixtures.desks()
    for index in desks.screens.indices {
        if let open = desks.screens[index].desktops.firstIndex(where: \.isCurrent) {
            desks.screens[index].desktops[open].apps = Array(all.prefix(8))
        }
        desks.screens[index].everywhere = Array(all.suffix(7))
        desks.screens[index].unknown = Array(all.prefix(6))
    }
    return desks
}

@MainActor
@Suite("Настоящее окно: карточки мониторов не налезают друг на друга, а их строки не вылезают за край", .serialized, .timeLimit(.minutes(1)))
struct LiveLayoutTests {
    static let slots = ["левая", "средняя", "правая", "ноутбук"]

    // Ширины окна: самая узкая страница (660), около переходов между двумя, тремя и четырьмя колонками, окно владельца (1120), широкие.
    @Test("На всех ширинах окна карточки мониторов стоят рядом, не налезая и не заходя в поля страницы, а ползунок, список разрешений, подпись и строки столов — внутри своей карточки", arguments: [660.0, 718.0, 760.0, 946.0, 980.0, 1120.0, 1320.0, 1600.0])
    func cardsFit(width: Double) async throws {
        let rig = ModelRig()
        rig.windows.desksSnapshot = crowdedDesks()
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: width, height: 1300))
        defer { window.close(); rig.model.stop() }
        await window.settle(800)
        #expect(await eventually { rig.model.modeOptions[MonitorFixtures.left]?.isEmpty == false })
        await window.settle(600)
        var cards: [(String, CGRect)] = []
        for slot in Self.slots {
            let card = try #require(await window.frame("screen.card.\(slot)"), "карточка «\(slot)»")
            cards.append((slot, card))
            #expect(card.width >= 200, "«\(slot)» шириной \(card.width) — сжата")
            let desktops = rig.model.canvas.desktops(for: SlotID(slot))?.desktops ?? []
            #expect(!desktops.isEmpty, "у «\(slot)» есть столы")
            var parts = ["brightness.\(slot)", "resolution.\(slot)", "monitor.link.\(slot)", "desk.extra.\(slot).everywhere", "desk.extra.\(slot).unknown"]
            parts += desktops.prefix(6).map { "desk.row.\(slot).\($0.id)" }
            for part in parts {
                guard let frame = window.frames.frame(part) else {
                    #expect(part.hasPrefix("monitor.link.\(MonitorFixtures.laptop.rawValue)"), "«\(part)» не нарисовался")
                    continue
                }
                #expect(card.insetBy(dx: -1, dy: -1).contains(frame), "«\(part)» \(frame) вылезает из своей карточки \(card) при ширине \(width)")
            }
        }
        let margin = Metrics.pageMargin
        for (index, (slot, card)) in cards.enumerated() {
            #expect(card.minX >= margin - 0.5 && card.maxX <= width - margin + 0.5, "«\(slot)» \(card) заходит в поле страницы при ширине \(width)")
            for (other, otherCard) in cards[(index + 1)...] {
                #expect(!card.insetBy(dx: 1, dy: 1).intersects(otherCard.insetBy(dx: 1, dy: 1)), "«\(slot)» \(card) налезает на «\(other)» \(otherCard)")
                if abs(card.minY - otherCard.minY) < 1, otherCard.minX > card.maxX {
                    #expect(otherCard.minX - card.maxX >= 13, "между «\(slot)» и «\(other)» зазор \(otherCard.minX - card.maxX) вместо 14")
                }
            }
        }
        if width >= 1120 {
            #expect(Set(cards.map { Int($0.1.minY.rounded()) }).count == 1, "в окне владельца и шире все четыре карточки в один ряд: \(cards.map(\.1))")
        }
    }
}

/// Снимки настоящего окна в PNG — смотреть глазами: страница на разных ширинах, правые панели, панель из строки меню, состояния,
/// обе темы. Только с `PANO_RENDER_DIR` (папка для снимков); в гейте не идут.
@MainActor
@Suite("Снимки настоящего окна", .serialized, .timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] != nil))
struct LiveWindowRenders {
    static var directory: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] ?? NSTemporaryDirectory())
    }

    func shoot(_ window: HiddenWindow, _ name: String) {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        #expect(window.snapshot(to: Self.directory.appending(path: "\(name).png")), "снимок «\(name)»")
    }

    func themed(_ window: HiddenWindow, _ theme: String) {
        window.window.appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
    }

    func crowdedRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(permission: permission)
        rig.windows.desksSnapshot = crowdedDesks()
        return rig
    }

    @Test("Страница: самые узкие карточки, окно владельца, широкое окно; светлая тема", arguments: [
        (718.0, "dark"), (946.0, "dark"), (1120.0, "dark"), (1120.0, "light"), (1600.0, "dark"),
    ])
    func page(width: Double, theme: String) async {
        let rig = crowdedRig()
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: width, height: 1300))
        defer { window.close(); rig.model.stop() }
        themed(window, theme)
        await window.settle(800)
        _ = await eventually { rig.model.modeOptions[MonitorFixtures.left]?.isEmpty == false }
        await window.settle(600)
        shoot(window, "page-\(Int(width))-\(theme)")
    }

    /// Страница рядом с открытой правой панелью. Саму боковую колонку снимок слоёв не берёт (системная колонка), поэтому её
    /// содержимое снимается отдельно — тем же видом в своём окне, на наименьшей и обычной ширине панели.
    @Test("Правая панель: страница рядом с ней и содержимое панели на её наименьшей и обычной ширине", arguments: [Pane.profiles, .settings, .permissions], ["dark", "light"])
    func inspector(pane: Pane, theme: String) async {
        let rig = crowdedRig(permission: pane == .permissions ? .notGranted : .granted)
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 1300))
        defer { window.close(); rig.model.stop() }
        themed(window, theme)
        await window.settle(600)
        rig.model.togglePane(pane)
        await window.settle(900)
        if theme == "dark" { shoot(window, "inspector-page-\(pane.rawValue)") }
        for width in [InspectorPanel.minWidth, InspectorPanel.idealWidth] {
            let panel = HiddenWindow(InspectorPanel(model: rig.model), size: NSSize(width: width, height: 1300))
            themed(panel, theme)
            await panel.settle(900)
            shoot(panel, "inspector-\(pane.rawValue)-\(Int(width))-\(theme)")
            panel.close()
        }
    }

    @Test("Панель из строки меню", arguments: ["dark", "light"])
    func popover(theme: String) async {
        let rig = crowdedRig()
        await rig.start()
        let window = HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 900))
        defer { window.close(); rig.model.stop() }
        themed(window, theme)
        await window.settle(900)
        shoot(window, "menu-\(theme)")
    }

    @Test("Отмена возврата — словом «Отменить» в строке «Вернула …» на странице и в панели из строки меню, а не второй кнопкой у «Вернуть»")
    func undoIcon() async {
        let undoable = WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: MonitorFixtures.referenceNow), counts: WindowCounts(seen: 9, known: 29, saved: 9),
            hasProfile: true, canUndo: true)
        let rig = ModelRig(windows: undoable)
        var desks = MonitorFixtures.desks()
        for index in desks.windows.indices { desks.windows[index].misplacedGhostID = nil }  // все на местах: «Вернула …», а не «2 окна сдвинуты»
        rig.windows.desksSnapshot = desks
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 700))
        await window.settle(900)
        shoot(window, "state-undo")
        window.close()
        let popover = HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: NSSize(width: MenuPopover.width, height: 700))
        themed(popover, "dark")
        await popover.settle(900)
        shoot(popover, "menu-undo-dark")
        popover.close()
        rig.model.stop()
    }

    @Test("Настройка DisplayLink на новом Mac: «Нужен DisplayLink Manager» и «Монитор через DisplayLink не включился» — на странице и в панели")
    func displayLinkSetup() async {
        for (name, installed) in [("setup-not-installed", false), ("setup-no-picture", true)] {
            let rig = ModelRig(display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
            var canvas = MonitorFixtures.completeSet
            for index in canvas.monitors.indices where canvas.monitors[index].slot == MonitorFixtures.right {
                canvas.monitors[index].presence = .ghost(waitingSince: nil)
            }
            canvas.displayLink = DisplayLinkState(installed: installed, running: installed, adapterConnected: true)
            rig.displays.monitors = canvas
            await rig.start()
            rig.model.windowAppeared()
            if installed {
                await rig.time.advance(40)
                await rig.model.reloadCanvas()
            }
            let window = stage(rig, size: NSSize(width: 1120, height: 560))
            await window.settle(900)
            shoot(window, "state-\(name)")
            window.close()
            let popover = HiddenWindow(
                MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
                size: NSSize(width: MenuPopover.width, height: 520))
            themed(popover, "dark")
            await popover.settle(900)
            shoot(popover, "menu-\(name)")
            popover.close()
            rig.model.stop()
        }
    }

    @Test("Состояния: ждём монитор через DisplayLink при выключенном DisplayLink Manager, нет права, «Что изменится», итог действия")
    func states() async {
        do {
            let rig = ModelRig(display: DisplayLayerState(
                status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false))
            rig.displays.monitors = MonitorFixtures.rightWithDisplayLinkOff()
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: 1120, height: 1300))
            await window.settle(1000)
            shoot(window, "state-displaylink-off")
            window.close(); rig.model.stop()
        }
        do {
            let rig = crowdedRig(permission: .notGranted)
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: 1120, height: 1300))
            await window.settle(1000)
            shoot(window, "state-no-permission")
            window.close(); rig.model.stop()
        }
        do {
            let rig = crowdedRig()
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: 1120, height: 1300))
            await window.settle(600)
            rig.model.perform(.previewChanges)
            await rig.model.waitForActions()
            await window.settle(900)
            shoot(window, "state-preview")
            await rig.model.run(.startDisplayLink)
            await window.settle(900)
            shoot(window, "state-banner")
            window.close(); rig.model.stop()
        }
    }
}
