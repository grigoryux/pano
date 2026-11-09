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

    // MARK: Маленькие карточки

    /// Модель запущена, когда мониторов на холсте не четыре (`ModelRig.start` ждёт ровно четыре).
    static func start(_ rig: ModelRig, monitors count: Int) async {
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == count && !rig.model.profiles.isEmpty }
    }

    /// Полные карточки — не уже 200 и не налезают; маленькие — не выше `quietHeight`, с новой строки под всеми полными, той же ширины, не
    /// налезают; все — в полях страницы.
    func checkSections(
        _ window: HiddenWindow, width: Double, live: [String], quiet: [String], quietHeight: CGFloat = 120,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (live: [String: CGRect], quiet: [String: CGRect]) {
        var full: [String: CGRect] = [:]
        var small: [String: CGRect] = [:]
        for slot in live { full[slot] = try #require(await window.frame("screen.card.\(slot)"), "карточка «\(slot)»", sourceLocation: sourceLocation) }
        for slot in quiet { small[slot] = try #require(await window.frame("screen.card.\(slot)"), "карточка «\(slot)»", sourceLocation: sourceLocation) }
        let margin = Metrics.pageMargin
        let bottom = full.values.map(\.maxY).max() ?? 0
        for (slot, card) in full {
            #expect(card.width >= 200, "«\(slot)» шириной \(card.width) — сжата при ширине \(width)", sourceLocation: sourceLocation)
        }
        for (slot, card) in small {
            #expect(card.height <= quietHeight, "маленькая «\(slot)» высотой \(card.height) при ширине \(width)", sourceLocation: sourceLocation)
            #expect(card.minY >= bottom + 13, "маленькая «\(slot)» \(card) не под полными (низ \(bottom)) при ширине \(width)", sourceLocation: sourceLocation)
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

    @Test("Мониторов нет на месте: подключённые — полными карточками, неподключённые и второй вход — маленькими, с новой строки под ними, в полях страницы; строки маленьких — внутри своей карточки", arguments: [660.0, 718.0, 760.0, 946.0, 980.0, 1120.0, 1320.0, 1600.0])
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
            // Подпись не обрезана: шириной ровно в один из вариантов целиком («…через Display…» на 760 было браком).
            let caption = try #require(await window.frame("monitor.link.\(duplicate)"))
            let whole = ["второй вход · через DisplayLink", "второй вход"].map {
                NSHostingView(rootView: Text($0).font(.system(size: 11)).lineLimit(1)).fittingSize.width
            }
            #expect(whole.contains { abs($0 - caption.width) < 1.5 }, "подпись второго входа обрезана: \(caption.width) против \(whole) при ширине \(width)")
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

    /// Снимки — для глаз: значки и имена программ — настоящие, из системы (в гейте эти снимки не идут).
    func crowdedRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(permission: permission)
        rig.model.icons = SystemAppIcons()
        rig.windows.desksSnapshot = crowdedDesks()
        rig.model.icons = SystemAppIcons()
        return rig
    }

    /// Новый тройной монитор на шаге владельца — те же заготовки, что у листов `window-new-*`, но в подставных слоях: густые столы
    /// владельца на новых панелях без рамок «не на месте» (для нового набора ничего не запомнено, после переноса окна стоят как в
    /// расстановке), разрешения новых панелей (у прежних списков стояло бы «2048×1280» у панели 2560×1440).
    func newMonitorsRig(_ step: AppModel.Showcase.NewMonitorsStep) -> ModelRig {
        let carried = step == .carried
        let rig = ModelRig(
            display: carried ? DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true) : MonitorFixtures.replacedSetDisplay,
            windows: carried ? MonitorFixtures.carriedSetWindowState : MonitorFixtures.replacedSetWindowState)
        rig.model.icons = SystemAppIcons()
        let canvas = step == .duplicate ? MonitorFixtures.duplicateSet : MonitorFixtures.replacedSet
        rig.displays.monitors = canvas
        rig.displays.profileList = carried ? MonitorFixtures.carriedSetProfiles() : MonitorFixtures.replacedSetProfiles()
        rig.displays.modeOptionsBySlot = MonitorFixtures.newTripleModeOptions()
        rig.windows.infoList = carried ? MonitorFixtures.carriedSetWindowProfiles() : MonitorFixtures.replacedSetWindowProfiles()
        var desks = MonitorFixtures.desks(crowdedDesks(), movedTo: canvas)
        desks.windows = desks.windows.map { window in
            var copy = window
            copy.misplacedGhostID = nil
            return copy
        }
        rig.windows.desksSnapshot = desks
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

    /// Страница рядом с открытыми «Настройками». Саму боковую колонку снимок слоёв не берёт (системная колонка), поэтому её
    /// содержимое снимается отдельно — тем же видом в своём окне, на наименьшей и обычной ширине панели; доступ выдан и не выдан.
    @Test("«Настройки»: страница рядом с ними и содержимое панели на её наименьшей и обычной ширине", arguments: [PermissionState.granted, .notGranted], ["dark", "light"])
    func inspector(permission: PermissionState, theme: String) async {
        let rig = crowdedRig(permission: permission)
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 1300))
        defer { window.close(); rig.model.stop() }
        themed(window, theme)
        await window.settle(600)
        rig.model.togglePane(.settings)
        await window.settle(900)
        let name = permission == .granted ? "settings" : "settings-no-access"
        if theme == "dark" { shoot(window, "inspector-page-\(name)") }
        for width in [InspectorPanel.minWidth, InspectorPanel.idealWidth] {
            let panel = HiddenWindow(InspectorPanel(model: rig.model), size: NSSize(width: width, height: 1500))
            themed(panel, theme)
            await panel.settle(900)
            shoot(panel, "inspector-\(name)-\(Int(width))-\(theme)")
            panel.close()
        }
    }

    /// Блок «Профили» (09.11.2026) на настоящем окне со значками приложений из системы: обычный день (три профиля), после «Вернуть» — «Не
    /// вернула 5 окон» (и отдельно — с открытым меню «···»), новые мониторы (полоса «подключён дважды» над пустым блоком; затем
    /// предложение взять профили прежних и поле «Новый профиль»), «Настройки» справа (и их содержимое отдельным окном).
    @Test("Профили: обычный день, «Не вернула 5 окон» и меню «···», новые мониторы, «Настройки»", arguments: [
        (1120.0, "light"), (1120.0, "dark"), (760.0, "light"), (760.0, "dark"),
    ])
    func profileStates(width: Double, theme: String) async {
        let suffix = "\(Int(width))-\(theme)"
        let height = width < 1000 ? 2300.0 : 1800.0
        func threeProfiles(canUndo: Bool = false) -> ModelRig {
            let rig = ModelRig(windows: WindowLayerState(
                status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: canUndo,
                confirmedSetID: MonitorFixtures.oldSetID))
            rig.model.icons = SystemAppIcons()
            rig.windows.infoList = MonitorFixtures.threeProfileWindowProfiles()
            var desks = MonitorFixtures.desks()
            for index in desks.windows.indices { desks.windows[index].misplacedGhostID = nil }
            rig.windows.desksSnapshot = desks
            return rig
        }
        func shot(_ rig: ModelRig, _ name: String, prepare: (ModelRig) async -> Void = { _ in }) async {
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: height))
            themed(window, theme)
            await window.settle(800)
            await prepare(rig)
            await window.settle(900)
            shoot(window, "r2-\(name)-\(suffix)")
            window.close()
        }
        do {
            let rig = threeProfiles()
            await rig.start()
            await shot(rig, "normal")
            rig.model.stop()
        }
        do {
            let rig = threeProfiles(canUndo: true)
            rig.windows.restoreReport = WindowRestoreReport(
                dryRun: false, planned: 9, moved: 4,
                reasons: [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)],
                missing: MonitorFixtures.fiveMissing())
            await rig.start()
            await shot(rig, "missing") { rig in
                await rig.model.run(.restore)
                // Так отвечает настоящий слой окон после такого возврата: «вернула 4 окна из 9» (подставной сам состояние не меняет).
                rig.windows.emit(WindowLayerState(
                    status: .restored(
                        placed: 4, total: 9, reasons: [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)],
                        at: rig.time.now),
                    counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: MonitorFixtures.oldSetID))
            }
            await shot(rig, "menu") { rig in rig.model.toggleProfileMenu("arr-evening") }
            rig.model.stop()
        }
        for step in [AppModel.Showcase.NewMonitorsStep.duplicate, .carry] {
            let rig = newMonitorsRig(step)
            rig.model.icons = SystemAppIcons()
            await LiveLayoutTests.start(rig, monitors: rig.displays.monitors.monitors.count)
            await shot(rig, "new-\(step.rawValue)") { rig in
                if step == .carry {
                    rig.model.beginNewProfile()
                    rig.model.newProfileDraft = "Работа"
                }
            }
            rig.model.stop()
        }
        do {
            let rig = threeProfiles()
            await rig.start()
            await shot(rig, "settings") { rig in rig.model.togglePane(.settings) }
            let panel = HiddenWindow(InspectorPanel(model: rig.model), size: NSSize(width: InspectorPanel.idealWidth, height: 1500))
            themed(panel, theme)
            await panel.settle(900)
            shoot(panel, "r2-settings-panel-\(suffix)")
            panel.close()
            rig.model.stop()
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
        rig.model.icons = SystemAppIcons()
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
            rig.model.icons = SystemAppIcons()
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

    @Test("Мониторы не на месте: три монитора отсутствуют, новый тройной по шагам (второй вход не решён, перенести расстановки, перенесено), пунктир вытолкнут из-под плитки", arguments: [
        (1120.0, "dark"), (760.0, "dark"), (1120.0, "light"),
    ])
    func monitorStates(width: Double, theme: String) async {
        let suffix = "\(Int(width))" + (theme == "dark" ? "" : "-\(theme)")
        let height = width < 1000 ? 1700.0 : 1300.0
        /// Панель из строки меню того же состояния (малый холст: подписи — места) — один раз, в тёмной теме.
        func popover(_ rig: ModelRig, _ name: String) async {
            guard width == 1120, theme == "dark" else { return }
            let panel = HiddenWindow(
                MenuPopover(model: rig.model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
                size: NSSize(width: MenuPopover.width, height: 700))
            themed(panel, theme)
            await panel.settle(900)
            shoot(panel, "menu-\(name)")
            panel.close()
        }
        do {
            let canvas = MonitorFixtures.missingThree(displayLinkOff: true)
            let rig = ModelRig(display: DisplayLayerState(status: .incomplete(have: 1, want: 4), hasProfile: true, setIsComplete: false))
            rig.model.icons = SystemAppIcons()
            rig.displays.monitors = canvas
            rig.windows.ghostList = canvas.ghosts
            rig.windows.desksSnapshot = canvas.desks
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: height))
            themed(window, theme)
            await window.settle(1000)
            shoot(window, "state-missing-three-\(suffix)")
            window.close()
            await popover(rig, "missing-three")
            rig.model.stop()
        }
        // Новый тройной монитор по шагам владельца: второй вход не решён → перенести расстановки → перенесено.
        for step in AppModel.Showcase.NewMonitorsStep.allCases {
            let rig = newMonitorsRig(step)
            rig.model.icons = SystemAppIcons()
            await LiveLayoutTests.start(rig, monitors: rig.displays.monitors.monitors.count)
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: height))
            themed(window, theme)
            await window.settle(1000)
            let name = "new-\(step.rawValue)"
            shoot(window, "state-\(name)-\(suffix)")
            window.close()
            await popover(rig, name)
            rig.model.stop()
        }
        do {
            let canvas = MonitorFixtures.ghostShifted
            let rig = ModelRig(display: DisplayLayerState(
                status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false))
            rig.model.icons = SystemAppIcons()
            rig.displays.monitors = canvas
            rig.windows.ghostList = canvas.ghosts
            rig.windows.desksSnapshot = canvas.desks
            await rig.start()
            rig.model.windowAppeared()
            let window = stage(rig, size: NSSize(width: width, height: height))
            themed(window, theme)
            await window.settle(1000)
            shoot(window, "state-ghost-shifted-\(suffix)")
            window.close()
            await popover(rig, "ghost-shifted")
            rig.model.stop()
        }
    }

    @Test("Состояния: ждём монитор через DisplayLink при выключенном DisplayLink Manager, нет права, «Что изменится», итог действия")
    func states() async {
        do {
            let rig = ModelRig(display: DisplayLayerState(
                status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false))
            rig.model.icons = SystemAppIcons()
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
