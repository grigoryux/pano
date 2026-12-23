import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Раскадровка движения: настоящее окно (невидимое окно тестов) снимается много раз подряд, пока на странице что-то едет, — смотреть глазами,
// как окна макета разъезжаются по местам, как снимок стола летит в карточку и как кольцо переезжает к другому профилю. В имени кадра —
// сколько миллисекунд прошло. Снимок окна стоит около четверти секунды, поэтому сцена играется несколько раз с разным отступом, и кадры
// складываются в одну ленту. Только с `PANO_RENDER_DIR`; в гейте не идёт (там то же проверяют тесты без часов).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Раскадровка движения", .serialized, .timeLimit(.hangGuard(minutes: 5)), .enabled(if: ProcessInfo.processInfo.environment["PANO_RENDER_DIR"] != nil))
struct MotionStoryboards {
    private typealias F = MonitorFixtures

    /// Сколько раз сцена играется и на сколько каждый следующий раз позже начинает снимать.
    nonisolated private static let passes = 5
    nonisolated private static let shift = 55

    // MARK: Съёмка

    /// Поднять окно в исходном виде сцены.
    private func open(_ rig: ModelRig) async -> HiddenWindow {
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: LiveWindowRenders.usual, drawnGlass: true)
        LiveWindowRenders().themed(window, "dark")
        await window.settle(900)
        return window
    }

    /// Снимать, пока не выйдет время: имя кадра — сколько миллисекунд прошло. Между кадрами окну даётся прожить.
    private func film(_ window: HiddenWindow, _ name: String, pass: Int, milliseconds total: Int) async {
        let folder = LiveWindowRenders.directory.appending(path: name)
        if pass == 0 { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clock = ContinuousClock()
        let start = clock.now
        if pass > 0 { try? await Task.sleep(for: .milliseconds(pass * Self.shift)) }
        while true {
            let passed = Int((clock.now - start) / .milliseconds(1))
            #expect(window.snapshot(to: folder.appending(path: String(format: "%05d.png", passed)), scale: 1))
            if passed >= total { return }
            await window.settle(20)
        }
    }

    @Test("Мышь над «Вернуть»: окна с ноутбука разъезжаются по своим панелям, ушла — возвращаются", arguments: 0..<passes)
    func hoverReturn(pass: Int) async {
        let rig = LiveWindowRenders().dayRig()
        rig.windows.desksSnapshot = DeskScenes.heaped()
        let window = await open(rig)
        rig.model.beginReturnPreview()
        _ = await eventually { rig.time.clock.sleeperCount >= 2 }
        await rig.time.advance(milliseconds: 130)
        _ = await eventually { rig.model.stageShowsReturned }
        await film(window, "hover-in", pass: pass, milliseconds: 1000)
        rig.model.endReturnPreview()
        await film(window, "hover-out", pass: pass, milliseconds: 900)
        window.close(); rig.model.stop()
    }

    @Test("«Запомнить»: снимок стола летит в карточку профиля", arguments: 0..<passes)
    func remember(pass: Int) async {
        // Стол переставили иначе, чем в профиле: на карточке прежняя картинка, новую привозит снимок.
        let rig = LiveWindowRenders().dayRig(misplaced: true)
        rig.windows.desksSnapshot = DeskScenes.placed(DeskScenes.rearranged(rig.windows.desksSnapshot), by: DeskScenes.evening())
        rig.windows.windowsToPin = DeskScenes.evening().map {
            ArrangementWindow(id: "new-\($0.id)", slot: $0.slot, fraction: $0.fraction, bundleID: $0.bundleID, desktopID: $0.desktopID)
        }
        let window = await open(rig)
        rig.model.perform(.remember)
        _ = await eventually { rig.model.snapshotFlight != nil }
        await film(window, "remember", pass: pass, milliseconds: 1000)
        window.close(); rig.model.stop()
    }

    @Test("Другой профиль: кольцо переезжает, окна летят на его места", arguments: 0..<passes)
    func profileSwitch(pass: Int) async {
        let rig = LiveWindowRenders().dayRig()
        let window = await open(rig)
        let ghosts = DeskScenes.evening()
        let desks = DeskScenes.rearranged(rig.windows.desksSnapshot)
        let gate = Gate()
        rig.windows.restoreGate = gate
        rig.windows.ghostList = ghosts
        rig.windows.desksSnapshot = desks
        rig.model.perform(.applyArrangement("arr-evening"))
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            rig.windows.desksSnapshot = DeskScenes.placed(desks, by: ghosts)
            await gate.open()
        }
        await film(window, "switch", pass: pass, milliseconds: 1700)
        await rig.model.waitForActions()
        window.close(); rig.model.stop()
    }
}
