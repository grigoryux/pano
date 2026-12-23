import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Страница целиком — раскладка: в окне обычного размера всё на одном экране, свободная высота достаётся макету, модули мониторов стоят
// ровными рядами. Проверяется настоящее окно (невидимое): листы таких поломок не показывают.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Страница: всё на одном экране, макет берёт свободную высоту", .serialized, .timeLimit(.hangGuard))
struct DeskPageTests {
    private typealias F = MonitorFixtures

    /// Окно, как открывается у владельца (`MonitorApp.swift`).
    private static let usual = NSSize(width: 1120, height: 980)

    /// Четыре монитора, три профиля.
    private func fullRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(
            permission: permission,
            windows: WindowLayerState(
                status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false, confirmedSetID: F.oldSetID))
        rig.windows.infoList = F.threeProfileWindowProfiles()
        return rig
    }

    /// Окно со страницей, когда всё встало.
    private func open(_ rig: ModelRig, _ size: NSSize) async -> HiddenWindow {
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: size)
        await window.settle(700)
        return window
    }

    private func modules(_ window: HiddenWindow) async throws -> [CGRect] {
        var frames: [CGRect] = []
        for slot in LiveLayoutTests.slots { frames.append(try #require(await window.frame("screen.card.\(slot)"), "модуль «\(slot)»")) }
        return frames
    }

    @Test("Обычное окно 1120×980, четыре монитора и три профиля: прокрутки нет — состояние, профили, макет и модули видны целиком и не налезают друг на друга")
    func noScrollInTheUsualWindow() async throws {
        let rig = fullRig()
        let window = await open(rig, Self.usual)
        defer { window.close(); rig.model.stop() }
        var parts: [(String, CGRect)] = []
        for id in ["desk.header", "profiles.block", "desk.stage"] { parts.append((id, try #require(await window.frame(id), "\(id)"))) }
        for (above, below) in zip(parts, parts.dropFirst()) {
            #expect(above.1.maxY <= below.1.minY + 0.5, "«\(above.0)» \(above.1) выше «\(below.0)» \(below.1)")
        }
        let modules = try await modules(window)
        for module in modules {
            #expect(module.minY >= parts[2].1.maxY - 0.5, "модули — под макетом")
            #expect(module.maxY <= Self.usual.height - 8, "низ модуля виден без прокрутки: \(module.maxY) из \(Self.usual.height)")
        }
        // Главное на странице — макет: на него приходится не меньше трети высоты окна.
        #expect(parts[2].1.height >= Self.usual.height / 3, "макету досталось \(parts[2].1.height)")
        let middle = try #require(await window.frame("monitor.средняя"))
        #expect(middle.width >= 250, "монитор на макете крупный: \(middle)")
        #expect(parts[2].1.insetBy(dx: -1, dy: -1).contains(middle), "и стоит внутри макета")
    }

    @Test("Окно выше — мониторы крупнее; окно ниже — макет ужимается до своей наименьшей высоты, а не налезает на соседей")
    func stageTakesTheFreeHeight() async throws {
        var widths: [CGFloat] = []
        for height in [700.0, 900.0, 1040.0, 1200.0] {
            let rig = fullRig()
            let window = await open(rig, NSSize(width: 1320, height: height))
            let monitor = try #require(await window.frame("monitor.средняя"))
            let stage = try #require(await window.frame("desk.stage"))
            let modules = try await modules(window)
            #expect(stage.height >= DeskStage.minHeight - 0.5, "при \(height) макет высотой \(stage.height)")
            #expect(modules.allSatisfy { $0.minY >= stage.maxY - 0.5 }, "модули — под макетом и при \(height)")
            if height == 700 { #expect(stage.height < DeskStage.minHeight + 40, "ниже своей наименьшей высоты не ужимается: \(stage.height)") }
            if height >= 1040 { #expect(modules.allSatisfy { $0.maxY <= height - 8 }, "всё помещается при \(height): \(modules.map(\.maxY))") }
            widths.append(monitor.width)
            window.close()
            rig.model.stop()
        }
        #expect(zip(widths, widths.dropFirst()).allSatisfy { $0 < $1 - 5 }, "каждый раз крупнее: \(widths)")
    }

    @Test("Четыре модуля — в один ряд, а где четвёртый не влезает — два на два: одного модуля под полным рядом не бывает", arguments: [
        (660.0, 2), (760.0, 2), (946.0, 2), (1120.0, 4), (1600.0, 4),
    ])
    func moduleRows(width: Double, inRow: Int) async throws {
        let rig = fullRig()
        let window = await open(rig, NSSize(width: width, height: 1300))
        defer { window.close(); rig.model.stop() }
        let rows = Dictionary(grouping: try await modules(window)) { Int($0.minY.rounded()) }
        #expect(rows.values.map(\.count) == Array(repeating: inRow, count: 4 / inRow), "при \(width): \(rows)")
        for row in rows.values {
            #expect(Set(row.map { Int($0.height.rounded()) }).count == 1, "модули ряда одной высоты: \(row)")
        }
    }

    @Test("Второй вход монитора — маленькой карточкой под четырьмя модулями: ради него полный модуль вниз не уезжает")
    func quietCardDoesNotBreakTheRow() async throws {
        let rig = ModelRig(display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.duplicateSet
        await LiveLayoutTests.start(rig, monitors: 5)
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 1300))
        defer { window.close(); rig.model.stop() }
        await window.settle(700)
        #expect(Set(try await modules(window).map { Int($0.minY.rounded()) }).count == 1, "четыре монитора — в одном ряду")
    }

    @Test("Подпись про оранжевые рамки: сказано крупно наверху — под макетом не повторяется; наверху о другом — подпись есть")
    func legendOnlyWhenNeeded() async throws {
        let calm = fullRig()
        let first = await open(calm, Self.usual)
        #expect(calm.model.canvas.desks.misplacedOnOpenDesktops == 2 && calm.model.headline.title == "2 окна не на месте")
        #expect(first.frames.frame("desk.misplacedHint") == nil)
        first.close(); calm.model.stop()

        let blocked = fullRig(permission: .notGranted)
        let second = await open(blocked, Self.usual)
        #expect(blocked.model.headline.title == "Нужен доступ к окнам")
        #expect(await second.frame("desk.misplacedHint") != nil, "наверху — про доступ, а рамки на макете есть")
        second.close(); blocked.model.stop()
    }

    @Test("«Не вернула N окон»: в широком окне — в две колонки, в узком — в одну; строки не налезают и стоят внутри списка", arguments: [(1120.0, 3), (760.0, 5)])
    func missingRows(width: Double, rows: Int) async throws {
        let rig = fullRig()
        rig.windows.restoreReport = WindowRestoreReport(
            dryRun: false, planned: 9, moved: 4, reasons: [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)],
            missing: F.fiveMissing())
        let window = await open(rig, NSSize(width: width, height: 1300))
        defer { window.close(); rig.model.stop() }
        await rig.model.run(.restore)
        await window.settle(700)
        let list = try #require(await window.frame("missing.list"))
        var lines: [CGRect] = []
        for missing in F.fiveMissing() { lines.append(try #require(await window.frame("missing.row.\(missing.id)"))) }
        #expect(Set(lines.map { Int($0.minY.rounded()) }).count == rows, "при \(width): \(lines)")
        for (index, line) in lines.enumerated() {
            #expect(list.contains(line), "\(line) вылезла из \(list)")
            #expect(lines[(index + 1)...].allSatisfy { !$0.insetBy(dx: 1, dy: 1).intersects(line.insetBy(dx: 1, dy: 1)) }, "\(line) налезла на соседнюю")
        }
        let undo = try #require(await window.frame("missing.undo"))
        let hide = try #require(await window.frame("missing.hide"))
        #expect(list.contains(undo) && list.contains(hide) && !undo.intersects(hide), "«Отменить…» \(undo) и «Скрыть» \(hide)")
        #expect(undo.maxY <= lines[0].minY, "обе — над строками")
    }

    @Test("Рисованный двойник стеклянной кнопки (листы и снимки) — того же размера, что настоящая: снимок показывает ту же раскладку")
    func drawnGlassMatchesTheRealOne() async throws {
        let ids = ["action.remember", "action.restore"]
        var drawn: [CGRect] = []
        do {
            let rig = fullRig()
            await rig.start()
            let window = stage(rig, size: Self.usual, drawnGlass: true)
            await window.settle(600)
            for id in ids { drawn.append(try #require(await window.frame(id))) }
            window.close()
            rig.model.stop()
        }
        let rig = fullRig()
        await rig.start()
        let window = stage(rig, size: Self.usual)
        defer { window.close(); rig.model.stop() }
        await window.settle(600)
        // Настоящая доходит до своего размера плавно — ждём, пока встанет.
        func matches() -> Bool {
            zip(ids, drawn).allSatisfy { id, twin in
                guard let real = window.frames.frame(id) else { return false }
                return abs(real.width - twin.width) < 1.6 && abs(real.height - twin.height) < 1.6 && abs(real.minY - twin.minY) < 1.6
            }
        }
        #expect(await eventually { matches() }, "настоящие \(ids.map { window.frames.frame($0) as Any }), рисованные \(drawn)")
    }
}

@Suite("Кто стоит на макете")
struct StageMonitorsTests {
    private typealias F = MonitorFixtures

    @Test("Все на месте, не хватает одного или кого-то ждём — на макете весь набор: видно, кого нет")
    func wholeSet() {
        for canvas in [F.completeSet, F.missingRight, F.lateRight(waitingFor: 7)] {
            #expect(canvas.stageMonitors == canvas.monitors)
        }
    }

    @Test("Остался один ноутбук, и никого не ждём — он один и крупно; ждём хотя бы один монитор — снова весь набор")
    func laptopAlone() throws {
        var canvas = F.missingThree(displayLinkOff: false)
        #expect(canvas.stageMonitors.map(\.slot) == [F.laptop])
        let away = try #require(canvas.monitors.firstIndex { $0.slot == F.left })
        canvas.monitors[away].presence = .ghost(waitingSince: F.ago(3))
        #expect(canvas.stageMonitors.count == canvas.monitors.count)
    }

    @Test("Подключён внешний, а ноутбук закрыт — показаны все: внешний монитор — уже стол, а не ноутбук в дороге")
    func externalOnly() throws {
        var canvas = F.missingThree(displayLinkOff: false)
        for index in canvas.monitors.indices {
            canvas.monitors[index].presence = canvas.monitors[index].slot == F.left ? .active : .ghost(waitingSince: nil)
        }
        #expect(canvas.stageMonitors.count == canvas.monitors.count)
    }
}
