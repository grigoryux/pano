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
@Suite("Настоящее окно: карточки мониторов не налезают друг на друга, а их строки не вылезают за край", .serialized, .timeLimit(.hangGuard))
struct LiveLayoutTests {
    static let slots = ["левая", "средняя", "правая", "ноутбук"]

    // Ширины окна: самая узкая страница (660), около переходов между двумя, тремя и четырьмя колонками, окно владельца (1120), широкие.
    @Test("На всех ширинах окна модули мониторов стоят рядом, не налезая и не заходя в поля страницы, а ползунок, список разрешений, подпись и картинки столов — внутри своего модуля", arguments: [660.0, 718.0, 760.0, 946.0, 980.0, 1120.0, 1320.0, 1600.0])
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
                    #expect(otherCard.minX - card.maxX >= 11, "между «\(slot)» и «\(other)» зазор \(otherCard.minX - card.maxX) вместо 12")
                }
            }
        }
        if width >= 1120 {
            #expect(Set(cards.map { Int($0.1.minY.rounded()) }).count == 1, "в окне владельца и шире все четыре модуля в один ряд: \(cards.map(\.1))")
        }
        // Ползунки модулей одного ряда — на одной линии, сколько бы столов ни было выше; картинки столов — одной высоты, и подписи под ними
        // тоже на одной линии, хотя экран ноутбука других пропорций.
        func firstDesk(_ slot: String) throws -> CGRect {
            let desktop = try #require(rig.model.canvas.desktops(for: SlotID(slot))?.desktops.first)
            return try #require(window.frames.frame("desk.row.\(slot).\(desktop.id)"))
        }
        for (slot, card) in cards {
            let line = try #require(window.frames.frame("brightness.\(slot)")).midY
            let desk = try firstDesk(slot)
            for (other, otherCard) in cards where abs(otherCard.minY - card.minY) < 1 {
                let otherLine = try #require(window.frames.frame("brightness.\(other)")).midY
                #expect(abs(line - otherLine) < 1, "ползунки «\(slot)» и «\(other)» на разной высоте: \(line) и \(otherLine)")
                let otherDesk = try firstDesk(other)
                #expect(abs(desk.minY - otherDesk.minY) < 0.6 && abs(desk.maxY - otherDesk.maxY) < 0.6,
                        "столы «\(slot)» \(desk) и «\(other)» \(otherDesk) при ширине \(width)")
            }
        }
    }

    // MARK: Маленькие карточки

    /// Модель запущена, когда мониторов на холсте не четыре (`ModelRig.start` ждёт ровно четыре).
    static func start(_ rig: ModelRig, monitors count: Int) async {
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == count && !rig.model.profiles.isEmpty }
    }

    /// Полные модули — не уже 240 и не налезают; маленькие — после всех полных, не выше `quietHeight` и заметно ниже соседа в том же
    /// ряду, той же ширины, не налезают; все — в полях страницы.
    func checkSections(
        _ window: HiddenWindow, width: Double, live: [String], quiet: [String], quietHeight: CGFloat = 100,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (live: [String: CGRect], quiet: [String: CGRect]) {
        var full: [String: CGRect] = [:]
        var small: [String: CGRect] = [:]
        // Своим именем и типом: присвоенная сразу в словарь, карточка, которой нет, проверку бы не роняла.
        for slot in live {
            let card: CGRect = try #require(await window.frame("screen.card.\(slot)"), "карточка «\(slot)»", sourceLocation: sourceLocation)
            full[slot] = card
        }
        for slot in quiet {
            let card: CGRect = try #require(await window.frame("screen.card.\(slot)"), "карточка «\(slot)»", sourceLocation: sourceLocation)
            small[slot] = card
        }
        let margin = Metrics.pageMargin
        for (slot, card) in full {
            #expect(card.width >= 239.5, "«\(slot)» шириной \(card.width) — сжат при ширине \(width)", sourceLocation: sourceLocation)
        }
        for (slot, card) in small {
            #expect(card.height <= quietHeight, "маленький «\(slot)» высотой \(card.height) при ширине \(width)", sourceLocation: sourceLocation)
            for (name, neighbour) in full {
                let sameRow = abs(neighbour.minY - card.minY) < 1
                #expect(neighbour.maxY <= card.minY + 1 || (sameRow && neighbour.maxX <= card.minX + 1),
                        "маленький «\(slot)» \(card) не после «\(name)» \(neighbour) при ширине \(width)", sourceLocation: sourceLocation)
                if sameRow {
                    #expect(card.height < neighbour.height - 20, "маленький «\(slot)» вытянут до соседа: \(card.height) и \(neighbour.height)",
                            sourceLocation: sourceLocation)
                }
            }
            if let reference = full.values.first {
                #expect(abs(card.width - reference.width) < 1, "«\(slot)» шириной \(card.width), полные — \(reference.width)", sourceLocation: sourceLocation)
            }
        }
        let all = (full.map { ($0.key, $0.value) } + small.map { ($0.key, $0.value) }).sorted { $0.0 < $1.0 }
        for (index, (slot, card)) in all.enumerated() {
            #expect(card.minX >= margin - 0.5 && card.maxX <= width - margin + 0.5, "«\(slot)» \(card) заходит в поле страницы при ширине \(width)",
                    sourceLocation: sourceLocation)
            for (other, otherCard) in all[(index + 1)...] {
                #expect(!card.insetBy(dx: 1, dy: 1).intersects(otherCard.insetBy(dx: 1, dy: 1)), "«\(slot)» \(card) налезает на «\(other)» \(otherCard)",
                        sourceLocation: sourceLocation)
            }
        }
        return (full, small)
    }

    @Test("Мониторов нет на месте: подключённые — полными модулями, неподключённые и второй вход — маленькими после них, в полях страницы; строки маленьких — внутри своего модуля", arguments: [660.0, 718.0, 760.0, 946.0, 980.0, 1120.0, 1320.0, 1600.0])
    func absentCardsCompact(width: Double) async throws {
        // Три монитора не подключены, DisplayLink Manager выключен: самая высокая маленькая карточка — с подсказкой о нём.
        do {
            let canvas = MonitorFixtures.missingThree(displayLinkOff: true)
            let rig = ModelRig(display: DisplayLayerState(status: .incomplete(have: 1, want: 4), hasProfile: true, setIsComplete: false))
            rig.displays.monitors = canvas
            rig.windows.ghostList = canvas.ghosts
            rig.windows.desksSnapshot = canvas.desks
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: 1600))
            await window.settle(800)
            let cards = try await checkSections(window, width: width, live: ["ноутбук"], quiet: ["левая", "средняя", "правая"])
            for (slot, card) in cards.quiet {
                let line = try #require(await window.frame("screen.waiting.\(slot)"), "у «\(slot)» — сколько окон ждёт")
                #expect(card.insetBy(dx: -1, dy: -1).contains(line), "«\(slot)»: строка окон \(line) вылезает из карточки \(card)")
                #expect(window.frames.frame("brightness.\(slot)") == nil && window.frames.frame("resolution.\(slot)") == nil, "у «\(slot)» нет яркости и разрешения")
            }
            let hint = try #require(await window.frame("monitor.displayLinkOff.правая"), "у правой — «Выключен DisplayLink Manager»")
            let right = try #require(cards.quiet["правая"])
            #expect(right.insetBy(dx: -1, dy: -1).contains(hint), "подсказка \(hint) вылезает из карточки \(right)")
            #expect(hint.height < 20, "подсказка в одну строку: \(hint)")
            #expect(window.frames.frame("monitor.displayLinkOff.левая") == nil, "левая — напрямую: подсказки нет")
            window.close(); rig.model.stop()
        }
        // Новый тройной с непроверенным вторым входом: состояние спрашивает «Спрятать?» — у маленькой карточки второго входа кнопок нет.
        do {
            let rig = ModelRig(display: MonitorFixtures.replacedSetDisplay, windows: MonitorFixtures.replacedSetWindowState)
            rig.displays.monitors = MonitorFixtures.duplicateSet
            await Self.start(rig, monitors: 5)
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: 1600))
            await window.settle(800)
            let duplicate = MonitorFixtures.middleDuplicate.rawValue
            _ = try await checkSections(window, width: width, live: Self.slots, quiet: [duplicate])
            #expect(await window.frame("duplicate.note.\(duplicate)") != nil, "«Окна на нём не видны»")
            #expect(window.frames.frame("duplicate.hide.\(duplicate)") == nil, "«Спрятать» — только в строке состояния: призыв один")
            #expect(window.frames.frame("brightness.\(duplicate)") == nil && window.frames.frame("resolution.\(duplicate)") == nil)
            // Подпись не обрезана: шириной ровно в свой текст («…через Display…» на 760 было браком).
            let caption = try #require(await window.frame("monitor.link.\(duplicate)"))
            let whole = NSHostingView(rootView: Text("второй вход").font(.system(size: 11)).lineLimit(1)).fittingSize.width
            #expect(abs(whole - caption.width) < 1.5, "подпись второго входа обрезана: \(caption.width) против \(whole) при ширине \(width)")
            window.close(); rig.model.stop()
        }
        // Состояние говорит о другом (DisplayLink Manager выключен): у второго входа свои «Спрятать» и «Это другой монитор» — внутри
        // карточки, и она всё равно маленькая.
        do {
            var canvas = MonitorFixtures.duplicateSet
            canvas.displayLink = MonitorFixtures.displayLinkOff
            let rig = ModelRig(display: MonitorFixtures.replacedSetDisplay, windows: MonitorFixtures.replacedSetWindowState)
            rig.displays.monitors = canvas
            await Self.start(rig, monitors: 5)
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: 1600))
            await window.settle(800)
            let duplicate = MonitorFixtures.middleDuplicate.rawValue
            let cards = try await checkSections(window, width: width, live: Self.slots, quiet: [duplicate], quietHeight: 150)
            let card = try #require(cards.quiet[duplicate])
            for part in ["duplicate.note", "duplicate.hide", "duplicate.keep"] {
                let frame = try #require(await window.frame("\(part).\(duplicate)"), "«\(part)» нарисована")
                #expect(card.insetBy(dx: -1, dy: -1).contains(frame), "«\(part)» \(frame) вылезает из карточки \(card) при ширине \(width)")
            }
            window.close(); rig.model.stop()
        }
    }
}

/// Снимки настоящего окна в PNG — смотреть глазами: страница обычным размером окна (1120×980) и на других ширинах, состояния, правая
/// панель, панель из строки меню, обе темы. Только с `PANO_RENDER_DIR` (папка для снимков); в гейте не идут.
@MainActor
@Suite("Снимки настоящего окна", .serialized, .timeLimit(.hangGuard(minutes: 3)), .enabled(if: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] != nil))
struct LiveWindowRenders {
    private typealias F = MonitorFixtures

    static var directory: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] ?? NSTemporaryDirectory())
    }

    /// Окно обычного размера, как открывается у владельца (`MonitorApp.swift`).
    static let usual = NSSize(width: 1120, height: 980)

    // MARK: Снимок

    func shoot(_ window: HiddenWindow, _ name: String) {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        #expect(window.snapshot(to: Self.directory.appending(path: "\(name).png")), "снимок «\(name)»")
    }

    func themed(_ window: HiddenWindow, _ theme: String) {
        window.window.appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
    }

    /// Страница: поднять, привести в нужное состояние, снять.
    func page(_ rig: ModelRig, _ name: String, size: NSSize = usual, theme: String = "dark", prepare: (ModelRig) async -> Void = { _ in }) async {
        rig.model.windowAppeared()
        let window = stage(rig, size: size, drawnGlass: true)
        themed(window, theme)
        await window.settle(500)
        await prepare(rig)
        await window.settle(700)
        shoot(window, name)
        window.close()
    }

    /// Панель из строки меню того же состояния.
    func popover(_ rig: ModelRig, _ name: String, theme: String = "dark") async {
        let panel = HiddenWindow(
            MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.drawnGlass, true),
            size: NSSize(width: MenuPopover.width, height: 760))
        themed(panel, theme)
        // Открытая панель — живая: окна открытых столов и число окон не на месте на ней свежие.
        rig.model.panelAppeared()
        await panel.settle(900)
        shoot(panel, name)
        panel.close()
        rig.model.panelDisappeared()
    }

    // MARK: Заготовки

    /// Снимки — для глаз: значки и имена программ — настоящие, из системы, обои — рисованные (в гейте эти снимки не идут).
    func dress(_ rig: ModelRig) {
        rig.model.icons = SystemAppIcons()
        rig.model.wallpapers = DemoWallpapers()
    }

    /// Обычный день: три профиля, всё на месте.
    func dayRig(status: WindowStatus = .idle, canUndo: Bool = false, misplaced: Bool = false) -> ModelRig {
        let rig = ModelRig(windows: WindowLayerState(
            status: status, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: canUndo, confirmedSetID: F.oldSetID))
        dress(rig)
        rig.windows.infoList = F.stageWindowProfiles()
        var desks = F.desks()
        if !misplaced {
            for index in desks.windows.indices { desks.windows[index].misplacedGhostID = nil }
        }
        rig.windows.desksSnapshot = desks
        return rig
    }

    func crowdedRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(permission: permission)
        dress(rig)
        rig.windows.desksSnapshot = crowdedDesks()
        return rig
    }

    /// Новый тройной монитор на шаге владельца — те же заготовки, что у листов `window-new-*`, но в подставных слоях: густые столы
    /// владельца на новых панелях без рамок «не на месте» (для нового набора ничего не запомнено, после переноса окна стоят как в
    /// расстановке), разрешения новых панелей (у прежних списков стояло бы «2048×1280» у панели 2560×1440).
    func newMonitorsRig(_ step: AppModel.Showcase.NewMonitorsStep) -> ModelRig {
        let carried = step == .carried
        let rig = ModelRig(
            display: carried ? DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true) : F.replacedSetDisplay,
            windows: carried ? F.carriedSetWindowState : F.replacedSetWindowState)
        dress(rig)
        let canvas = step == .duplicate ? F.duplicateSet : F.replacedSet
        rig.displays.monitors = canvas
        rig.displays.profileList = carried ? F.carriedSetProfiles() : F.replacedSetProfiles()
        rig.displays.modeOptionsBySlot = F.newTripleModeOptions()
        rig.windows.infoList = carried ? F.carriedSetWindowProfiles() : F.replacedSetWindowProfiles()
        var desks = F.desks(crowdedDesks(), movedTo: canvas)
        desks.windows = desks.windows.map { window in
            var copy = window
            copy.misplacedGhostID = nil
            return copy
        }
        rig.windows.desksSnapshot = desks
        return rig
    }

    // MARK: Страница

    @Test("Обычный день: три профиля, всё на месте — в окне обычного размера, самом узком, узком и широком", arguments: [
        (1120.0, 980.0, "dark"), (1120.0, 980.0, "light"), (660.0, 900.0, "dark"), (760.0, 900.0, "light"), (946.0, 980.0, "dark"),
        (1320.0, 980.0, "light"), (1600.0, 1100.0, "dark"),
    ])
    func day(width: Double, height: Double, theme: String) async {
        let rig = dayRig()
        await rig.start()
        await page(rig, "day-\(Int(width))-\(theme)", size: NSSize(width: width, height: height), theme: theme)
        rig.model.stop()
    }

    @Test("Два окна не на месте; мышь над «Вернуть» — окна стоят там, куда их вернут", arguments: ["dark", "light"])
    func misplaced(theme: String) async {
        let rig = dayRig(misplaced: true)
        await rig.start()
        await page(rig, "misplaced-\(theme)", theme: theme)
        await page(rig, "hover-return-\(theme)", theme: theme) { rig in
            rig.model.perform(.previewChanges)
            await rig.model.waitForActions()
        }
        rig.model.stop()
    }

    @Test("Густые столы: восемь программ на открытом столе, «на всех столах», «стол неизвестен»; нет доступа к окнам", arguments: ["dark", "light"])
    func crowded(theme: String) async {
        let rig = crowdedRig()
        await rig.start()
        await page(rig, "crowded-\(theme)", theme: theme)
        rig.model.stop()
        let blocked = crowdedRig(permission: .notGranted)
        await blocked.start()
        await page(blocked, "no-permission-\(theme)", theme: theme)
        blocked.model.stop()
    }

    // MARK: Профили

    @Test("Профили: вернула всё с «Отменить», «Не вернула 5 окон», меню «···», имя, новый профиль, профилей нет", arguments: [
        (1120.0, "dark"), (1120.0, "light"), (760.0, "dark"),
    ])
    func profiles(width: Double, theme: String) async {
        let suffix = "\(Int(width))-\(theme)"
        let size = NSSize(width: width, height: width < 1000 ? 1500 : 980)
        do {
            let rig = dayRig(status: .restored(placed: 9, total: 9, reasons: [], at: F.ago(420)), canUndo: true)
            await rig.start()
            await page(rig, "undo-\(suffix)", size: size, theme: theme)
            await page(rig, "menu-open-\(suffix)", size: size, theme: theme) { rig in rig.model.toggleProfileMenu("arr-evening") }
            rig.model.closeProfileMenu()
            await page(rig, "rename-\(suffix)", size: size, theme: theme) { rig in
                rig.model.beginRename("arr-evening")
                rig.model.arrangementDraft = "Кино"
            }
            rig.model.cancelRename()
            await page(rig, "new-profile-\(suffix)", size: size, theme: theme) { rig in
                rig.model.beginNewProfile()
                rig.model.newProfileDraft = "Созвоны"
            }
            rig.model.stop()
        }
        do {
            let rig = dayRig(canUndo: true)
            let reasons = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)]
            rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 9, moved: 4, reasons: reasons, missing: F.fiveMissing())
            await rig.start()
            await page(rig, "missing-\(suffix)", size: size, theme: theme) { rig in
                await rig.model.run(.restore)
                // Так отвечает настоящий слой окон после такого возврата: «вернула 4 окна из 9» (подставной сам состояние не меняет).
                rig.windows.emit(WindowLayerState(
                    status: .restored(placed: 4, total: 9, reasons: reasons, at: rig.time.now),
                    counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: F.oldSetID))
            }
            rig.model.stop()
        }
        do {
            let rig = dayRig()
            var infos = F.windowProfiles()
            infos[0].arrangements = []
            rig.windows.infoList = infos
            await rig.start()
            await page(rig, "no-profiles-\(suffix)", size: size, theme: theme)
            rig.model.stop()
        }
    }

    // MARK: Мониторы не на месте

    @Test("Мониторов нет на месте: трёх, ждём правую (DisplayLink Manager выключен), средняя не узнана", arguments: [
        (1120.0, "dark"), (1120.0, "light"), (760.0, "dark"),
    ])
    func absent(width: Double, theme: String) async {
        let suffix = "\(Int(width))-\(theme)"
        let size = NSSize(width: width, height: 980)
        let states: [(String, MonitorsCanvasModel, DisplayStatus)] = [
            ("missing-three", F.missingThree(displayLinkOff: true), .incomplete(have: 1, want: 4)),
            ("waiting", F.lateRight(), .assembling(have: 3, want: 4, since: F.ago(7))),
            ("displaylink-off", F.rightWithDisplayLinkOff(), .assembling(have: 3, want: 4, since: F.ago(7))),
        ]
        for (name, canvas, status) in states {
            let rig = ModelRig(display: DisplayLayerState(status: status, hasProfile: true, setIsComplete: false))
            dress(rig)
            rig.displays.monitors = canvas
            rig.windows.ghostList = canvas.ghosts
            rig.windows.desksSnapshot = canvas.desks.screens.isEmpty ? F.desks() : canvas.desks
            await rig.start()
            await page(rig, "\(name)-\(suffix)", size: size, theme: theme)
            if width == 1120 { await popover(rig, "menu-\(name)-\(theme)", theme: theme) }
            rig.model.stop()
        }
    }

    @Test("Новый тройной монитор по шагам: второй вход не решён, взять прежние профили, взяты", arguments: [
        (1120.0, "dark"), (1120.0, "light"), (760.0, "dark"),
    ])
    func newMonitors(width: Double, theme: String) async {
        for step in AppModel.Showcase.NewMonitorsStep.allCases {
            let rig = newMonitorsRig(step)
            await LiveLayoutTests.start(rig, monitors: rig.displays.monitors.monitors.count)
            await page(rig, "new-\(step.rawValue)-\(Int(width))-\(theme)", size: NSSize(width: width, height: 980), theme: theme)
            if width == 1120 { await popover(rig, "menu-new-\(step.rawValue)-\(theme)", theme: theme) }
            rig.model.stop()
        }
    }

    @Test("Настройка DisplayLink на новом Mac: «Нужен DisplayLink Manager» и «Монитор через DisplayLink не включился» — на странице и в панели")
    func displayLinkSetup() async {
        for (name, installed) in [("setup-not-installed", false), ("setup-no-picture", true)] {
            let rig = ModelRig(display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
            dress(rig)
            var canvas = F.completeSet
            for index in canvas.monitors.indices where canvas.monitors[index].slot == F.right {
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
            await page(rig, name)
            await popover(rig, "menu-\(name)")
            rig.model.stop()
        }
    }

    // MARK: «Настройки» и панель из строки меню

    /// Страница рядом с открытыми «Настройками». Саму боковую колонку снимок слоёв не берёт (системная колонка), поэтому её
    /// содержимое снимается отдельно — тем же видом в своём окне, на наименьшей и обычной ширине панели; доступ выдан и не выдан.
    @Test("«Настройки»: страница рядом с ними и содержимое панели на её наименьшей и обычной ширине", arguments: [PermissionState.granted, .notGranted], ["dark", "light"])
    func inspector(permission: PermissionState, theme: String) async {
        let rig = crowdedRig(permission: permission)
        await rig.start()
        let name = permission == .granted ? "settings" : "settings-no-access"
        if theme == "dark" { await page(rig, "page-\(name)", theme: theme) { rig in rig.model.togglePane(.settings) } }
        for width in [InspectorPanel.minWidth, InspectorPanel.idealWidth] {
            let panel = HiddenWindow(
                InspectorPanel(model: rig.model).environment(\.drawnGlass, true), size: NSSize(width: width, height: 1500))
            themed(panel, theme)
            await panel.settle(700)
            shoot(panel, "\(name)-\(Int(width))-\(theme)")
            panel.close()
        }
        rig.model.stop()
    }

    @Test("Панель из строки меню: обычный день, окна не на месте, вернула с «Отменить»", arguments: ["dark", "light"])
    func menu(theme: String) async {
        let rigs = [
            ("day", dayRig()), ("misplaced", dayRig(misplaced: true)),
            ("undo", dayRig(status: .restored(placed: 9, total: 9, reasons: [], at: F.ago(420)), canUndo: true)),
        ]
        for (name, rig) in rigs {
            await rig.start()
            await popover(rig, "menu-\(name)-\(theme)", theme: theme)
            rig.model.stop()
        }
    }
}
