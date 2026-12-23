import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Картинки для страницы проекта (`docs/images/`): окно и панель из строки меню, светлая и тёмная тема. Репозиторий открытый, поэтому всё на
// них — заготовки: мониторы, профили и окна придуманы, обои рисованные, программы — только те, что есть на каждом Mac. Живые мониторы и
// окна владельца не читаются.
//
// Окно тестов без рамки и не бывает действующим: светофор и скруглённые углы дорисовываются здесь (светофор — на местах, где он стоит у окна с
// полосой инструментов macOS 26), а переключатель и ползунки — двойники (`drawnControls`), иначе они были бы серыми.
// Только с `PANO_DOCS_DIR`; в гейте не идут: `PANO_DOCS_DIR=<корень>/docs/images bash mac/scripts/test.sh --filter DocsPictures`.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Картинки страницы проекта", .serialized, .timeLimit(.hangGuard), .enabled(if: ProcessInfo.processInfo.environment["PANO_DOCS_DIR"] != nil))
struct DocsPictures {
    private typealias F = MonitorFixtures
    private typealias Apps = MonitorFixtures.Apps
    private typealias Desks = MonitorFixtures.Desks

    static var directory: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANO_DOCS_DIR"] ?? NSTemporaryDirectory())
    }

    // MARK: Съёмка

    @Test("Окно: три профиля, всё на месте после возврата", arguments: ["dark", "light"])
    func window(theme: String) async throws {
        let rig = scene()
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: LiveWindowRenders.usual, drawnGlass: true, drawnControls: true)
        LiveWindowRenders().themed(window, theme)
        await window.settle(1200)
        let shot = try #require(window.image())
        try save(shot, "window-\(theme)", radius: 26, dark: theme == "dark", trafficLights: true)
        window.close()
        rig.model.stop()
    }

    @Test("Панель из строки меню: тот же стол", arguments: ["dark", "light"])
    func menu(theme: String) async throws {
        let rig = scene()
        await rig.start()
        rig.model.panelAppeared()
        let panel = MenuPopover(model: rig.model)
            .environment(\.drawnGlass, true)
            .environment(\.drawnControls, true)
        // Высота панели — её собственная: снизу не остаётся пустого места.
        let height = NSHostingView(rootView: panel).fittingSize.height
        let window = HiddenWindow(
            panel.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading), size: NSSize(width: MenuPopover.width, height: height))
        LiveWindowRenders().themed(window, theme)
        await window.settle(1200)
        let shot = try #require(window.image())
        try save(shot, "menu-\(theme)", radius: 22, dark: theme == "dark", trafficLights: false)
        window.close()
        rig.model.panelDisappeared()
        rig.model.stop()
    }

    /// Снимок со скруглёнными углами и тонким краем, у окна — со светофором. За углами прозрачно: картинка ложится и на светлую, и на тёмную
    /// страницу.
    private func save(_ shot: CGImage, _ name: String, radius: CGFloat, dark: Bool, trafficLights: Bool) throws {
        let scale: CGFloat = 2
        let size = CGSize(width: shot.width, height: shot.height)
        let context = try #require(CGContext(
            data: nil, width: shot.width, height: shot.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let outline = RoundedRectangle(cornerRadius: radius * scale, style: .continuous)
        context.addPath(outline.path(in: CGRect(origin: .zero, size: size)).cgPath)
        context.clip()
        context.draw(shot, in: CGRect(origin: .zero, size: size))
        if trafficLights {
            // Место и размер — замер окна с полосой инструментов (24.12.2026): 14 точек, шаг 23, от края и от верха по 19.
            for (index, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
                context.setFillColor(NSColor(Color(hex: UInt32(color))).cgColor)
                context.fillEllipse(in: CGRect(
                    x: (19 + CGFloat(index) * 23) * scale, y: size.height - (19 + 14) * scale, width: 14 * scale, height: 14 * scale))
            }
        }
        let edge = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        context.addPath(RoundedRectangle(cornerRadius: radius * scale - 1, style: .continuous).path(in: edge).cgPath)
        context.setStrokeColor(dark ? CGColor(gray: 1, alpha: 0.18) : CGColor(gray: 0, alpha: 0.14))
        context.setLineWidth(2)
        context.strokePath()
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let image = try #require(context.makeImage())
        #expect(HiddenWindow.write(image, to: Self.directory.appending(path: "\(name).png")), "картинка «\(name)»")
    }

    // MARK: Заготовка

    /// Три одинаковые панели над ноутбуком, три профиля; окна стоят как в «Работе», после сна их вернула PANO.
    private func scene() -> ModelRig {
        let rig = ModelRig(windows: WindowLayerState(
            status: .restored(placed: 9, total: 9, reasons: [], at: F.ago(6 * 3_600 + 20 * 60)),
            counts: WindowCounts(seen: 9, known: 20, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: F.newSetID))
        rig.model.icons = SystemAppIcons()
        rig.model.wallpapers = DemoWallpapers()
        rig.displays.monitors = Self.canvas
        rig.displays.modeOptionsBySlot = F.newTripleModeOptions()
        rig.displays.profileList = [
            DisplayProfileSummary(
                id: F.newSetID,
                screens: Self.canvas.monitors.map { .init(slot: $0.slot, name: $0.name, frame: $0.bounds, isBuiltIn: $0.isBuiltIn) },
                savedAt: F.ago(86_400), isCurrent: true),
        ]
        rig.windows.infoList = [
            WindowProfileInfo(
                setID: F.newSetID, pinnedCount: 9, pinnedAt: F.ago(86_400), pinnedDesktops: 4, arrangements: Self.profiles, isCurrent: true,
                slots: [F.left, F.laptop, F.right, F.middle]),
        ]
        rig.windows.ghostList = Self.work.map {
            WindowGhost(id: "g-\($0.id)", slot: $0.slot, fraction: $0.fraction, state: .inPlace, isPinned: true, bundleID: $0.bundleID, desktopID: $0.desktopID)
        }
        rig.windows.desksSnapshot = Self.desks
        return rig
    }

    private static let canvas: MonitorsCanvasModel = {
        func panel(_ slot: SlotID, _ name: String, x: CGFloat, link: MonitorLink) -> CanvasMonitor {
            CanvasMonitor(slot: slot, name: name, bounds: CGRect(x: x, y: -1440, width: 2560, height: 1440), presence: .active, link: link)
        }
        return MonitorsCanvasModel(monitors: [
            panel(F.left, "TriFold-L", x: -2812, link: .direct),
            panel(F.middle, "TriFold-M", x: -252, link: .direct),
            CanvasMonitor(slot: F.laptop, name: "Экран ноутбука", bounds: F.laptopBounds, presence: .active, isBuiltIn: true, link: .direct),
            panel(F.right, "TriFold-R", x: 2308, link: .displayLink),
        ], displayLink: F.displayLinkOn)
    }()

    private enum Extra {
        static let photos = "com.apple.Photos"
        static let player = "com.apple.QuickTimePlayerX"
        static let reminders = "com.apple.reminders"
        static let maps = "com.apple.Maps"
        static let freeform = "com.apple.freeform"
    }

    private static func window(_ id: String, _ slot: SlotID, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ app: String, _ desk: String) -> ArrangementWindow {
        ArrangementWindow(id: id, slot: slot, fraction: CGRect(x: x, y: y, width: width, height: height), bundleID: app, desktopID: desk)
    }

    /// Окна «Работы» — от задних к передним на каждом мониторе.
    private static let work = [
        window("w1", F.left, 0.05, 0.09, 0.62, 0.82, Apps.mail, Desks.left1),
        window("w2", F.left, 0.58, 0.32, 0.37, 0.58, Apps.calendar, Desks.left1),
        window("w3", F.middle, 0.22, 0.09, 0.60, 0.82, Apps.safari, Desks.middle1),
        window("w4", F.middle, 0.66, 0.36, 0.29, 0.55, Apps.terminal, Desks.middle1),
        window("w5", F.right, 0, 0.03, 0.5, 0.485, Apps.messages, Desks.right1),
        window("w6", F.right, 0.5, 0.03, 0.5, 0.485, Extra.photos, Desks.right1),
        window("w7", F.right, 0, 0.515, 0.5, 0.485, Apps.notes, Desks.right1),
        window("w8", F.right, 0.5, 0.515, 0.5, 0.485, Apps.music, Desks.right1),
        window("w9", F.laptop, 0.13, 0.12, 0.70, 0.76, Apps.finder, Desks.laptop1),
    ]

    private static let evening = [
        window("e1", F.middle, 0.16, 0.12, 0.68, 0.76, Apps.music, Desks.middle3),
        window("e2", F.right, 0.10, 0.12, 0.50, 0.66, Apps.messages, Desks.right2),
        ArrangementWindow(id: "e3", slot: F.laptop, fraction: CGRect(x: 0, y: 0, width: 1, height: 1), bundleID: Apps.safari, isFullScreen: true),
    ]

    private static let editing = [
        window("m1", F.middle, 0.04, 0.08, 0.62, 0.84, Extra.photos, Desks.middle2),
        window("m2", F.middle, 0.68, 0.08, 0.28, 0.46, Extra.player, Desks.middle2),
        window("m3", F.middle, 0.68, 0.58, 0.28, 0.34, Apps.notes, Desks.middle2),
        window("m4", F.right, 0.05, 0.08, 0.58, 0.84, Apps.safari, Desks.right2),
        window("m5", F.right, 0.66, 0.08, 0.29, 0.40, Apps.finder, Desks.right2),
        window("m6", F.right, 0.66, 0.52, 0.29, 0.40, Extra.freeform, Desks.right2),
    ]

    private static let profiles = [
        ArrangementInfo(id: "work", name: "Работа", windows: work, desktops: 4, savedAt: F.ago(86_400), isActive: true),
        ArrangementInfo(id: "evening", name: "Вечер", windows: evening, desktops: 2, savedAt: F.ago(86_400 * 2)),
        ArrangementInfo(id: "editing", name: "Монтаж", windows: editing, desktops: 2, savedAt: F.ago(86_400 * 3)),
    ]

    /// Рабочие столы: открыты первые, на них — окна «Работы»; на остальных — то, что откроют другие профили.
    private static let desks: DesksSnapshot = {
        let others = [
            window("d1", F.left, 0.05, 0.08, 0.44, 0.84, Apps.safari, Desks.left2),
            window("d2", F.left, 0.51, 0.08, 0.44, 0.84, Extra.reminders, Desks.left2),
            window("d3", F.middle, 0.04, 0.08, 0.62, 0.84, Extra.photos, Desks.middle2),
            window("d4", F.middle, 0.68, 0.08, 0.28, 0.46, Extra.player, Desks.middle2),
            window("d5", F.middle, 0.16, 0.12, 0.68, 0.76, Apps.music, Desks.middle3),
            window("d6", F.right, 0.05, 0.08, 0.58, 0.84, Extra.maps, Desks.right2),
            window("d7", F.right, 0.66, 0.08, 0.29, 0.50, Apps.messages, Desks.right2),
            window("d8", F.laptop, 0.18, 0.12, 0.52, 0.72, Apps.notes, Desks.laptop2),
            window("d9", F.laptop, 0, 0, 1, 1, Apps.safari, Desks.laptopFullScreen),
        ]
        let all = work + others
        func desktop(_ id: String, _ kind: DesktopOnScreen.Kind, open: Bool = false) -> DesktopOnScreen {
            DesktopOnScreen(
                id: id, kind: kind, isCurrent: open,
                apps: all.filter { $0.desktopID == id }.compactMap(\.bundleID).map { AppOnScreen(bundleID: $0) })
        }
        let screens = [
            ScreenDesktops(slot: F.left, desktops: [desktop(Desks.left1, .regular(number: 1), open: true), desktop(Desks.left2, .regular(number: 2))]),
            ScreenDesktops(slot: F.middle, desktops: [
                desktop(Desks.middle1, .regular(number: 1), open: true), desktop(Desks.middle2, .regular(number: 2)), desktop(Desks.middle3, .regular(number: 3)),
            ]),
            ScreenDesktops(slot: F.right, desktops: [desktop(Desks.right1, .regular(number: 1), open: true), desktop(Desks.right2, .regular(number: 2))]),
            ScreenDesktops(slot: F.laptop, desktops: [
                desktop(Desks.laptop1, .regular(number: 1), open: true), desktop(Desks.laptop2, .regular(number: 2)), desktop(Desks.laptopFullScreen, .fullScreen),
            ]),
        ]
        let bounds = Dictionary(uniqueKeysWithValues: canvas.monitors.map { ($0.slot, $0.bounds) })
        // Заднее окно монитора — с бо́льшим порядком: 0 у самого переднего.
        let windows = all.enumerated().map { index, item in
            DeskWindow(
                id: "9\(index)", slot: item.slot, frame: F.frame(bounds[item.slot] ?? .zero, item.fraction), desktopID: item.desktopID,
                bundleID: item.bundleID, order: all.count - index)
        }
        return DesksSnapshot(source: .exact, screens: screens, windows: windows)
    }()
}
