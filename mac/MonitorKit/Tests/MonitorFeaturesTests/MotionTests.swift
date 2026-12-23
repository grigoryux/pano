import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Движение страницы без часов и глаз: когда окна макета стоят «как вернут» и когда их отпускают, откуда и куда летит снимок стола, что на
// карточке, пока он в пути. Как это выглядит на деле, снимает `MotionStoryboards`.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Путь снимка стола в карточку")
struct FlightRouteTests {
    private typealias F = MonitorFixtures

    private func layout(_ monitors: [CanvasMonitor], _ size: CGSize) -> StageLayout { StageLayout(monitors: monitors, size: size) }

    @Test("Начинает ровно на макете, садится ровно на картинку карточки: корпус каждого монитора — на свой корпус")
    func startsAndLands() throws {
        let stage = layout(F.monitors(), CGSize(width: 1072, height: 420))
        let card = layout(F.monitors(), CGSize(width: 239, height: 95))
        let (stageOrigin, cardOrigin) = (CGPoint(x: 24, y: 320), CGPoint(x: 34, y: 150))
        let route = try #require(FlightRoute(stage: stage, at: stageOrigin, card: card, at: cardOrigin))
        #expect(route.scale(at: 0) == 1 && route.center(at: 0) == CGPoint(x: route.start.midX, y: route.start.midY))
        #expect(route.start.minX >= stageOrigin.x && route.start.minY >= stageOrigin.y)
        let scale = route.scale(at: 1)
        let center = route.center(at: 1)
        for device in stage.devices {
            let body = device.geometry.body.offsetBy(dx: stageOrigin.x, dy: stageOrigin.y)
            let landed = CGRect(
                x: center.x + (body.minX - route.start.midX) * scale, y: center.y + (body.minY - route.start.midY) * scale,
                width: body.width * scale, height: body.height * scale)
            let target = try #require(card.device(device.id)).geometry.body.offsetBy(dx: cardOrigin.x, dy: cardOrigin.y)
            #expect(abs(landed.midX - target.midX) < 1.5 && abs(landed.midY - target.midY) < 1.5, "«\(device.id)»: \(landed) против \(target)")
            #expect(abs(landed.width - target.width) < 2, "«\(device.id)»: \(landed.width) против \(target.width)")
        }
    }

    @Test("В пути копия только уменьшается и приближается к карточке, назад не отскакивает")
    func shrinksOnTheWay() throws {
        let stage = layout(F.monitors(), CGSize(width: 1072, height: 420))
        let card = layout(F.monitors(), CGSize(width: 239, height: 95))
        let route = try #require(FlightRoute(stage: stage, at: CGPoint(x: 24, y: 320), card: card, at: CGPoint(x: 34, y: 150)))
        let steps = stride(from: 0.0, through: 1.0, by: 0.05).map { CGFloat($0) }
        let scales = steps.map(route.scale)
        #expect(zip(scales, scales.dropFirst()).allSatisfy { $0 > $1 })
        let left = steps.map { hypot(route.center(at: $0).x - route.end.midX, route.center(at: $0).y - route.end.midY) }
        #expect(zip(left, left.dropFirst()).allSatisfy { $0 > $1 }, "\(left)")
    }

    @Test("Отключённого монитора на макете уже нет, а на картинке он ещё есть — садится по общим; общих нет — лететь некуда")
    func partialSets() throws {
        let three = F.monitors().filter { $0.slot != F.right }
        let card = layout(F.monitors(), CGSize(width: 239, height: 95))
        let route = try #require(FlightRoute(stage: layout(three, CGSize(width: 800, height: 420)), at: .zero, card: card, at: .zero))
        let common = [F.left, F.middle, F.laptop].compactMap { card.device($0)?.geometry.body }.reduce(CGRect.null) { $0.union($1) }
        #expect(route.end == common)
        let other = [CanvasMonitor(slot: "другой", name: "Другой", bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), presence: .active)]
        #expect(FlightRoute(stage: layout(other, CGSize(width: 800, height: 420)), at: .zero, card: card, at: .zero) == nil)
    }
}

@MainActor
@Suite("Окна макета «как вернут»: когда едут, сколько держатся, когда их отпускают", .timeLimit(.hangGuard))
struct StageReturnTests {
    private typealias F = MonitorFixtures

    /// Навести и дождаться паузы наведения на ручных часах. У открытого окна на них уже спит такт модели.
    private func point(_ rig: ModelRig) async {
        let idle = rig.model.isWindowVisible ? 1 : 0
        await rig.waitForSleepers(idle)
        rig.model.beginReturnPreview()
        #expect(await eventually { rig.time.clock.sleeperCount == idle + 1 }, "пауза наведения")
    }

    /// Навести и дождаться, пока окна макета поедут.
    private func hover(_ rig: ModelRig) async {
        await point(rig)
        await rig.time.advance(milliseconds: 120)
        #expect(await eventually { rig.model.stageShowsReturned })
    }

    @Test("Мышь над «Вернуть»: окна едут через 0,12 с, не дожидаясь прогона, — по последнему известному плану; ушла — возвращаются")
    func hoverMovesBeforeTheDryRun() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        await point(rig)
        #expect(!rig.model.stageShowsReturned, "пролёт мимо кнопки макет не дёргает")
        await rig.time.advance(milliseconds: 120)
        #expect(await eventually { rig.model.stageReturn == .hovering })
        #expect(rig.model.preview == nil && rig.windows.calls.isEmpty, "слой окон ещё не спрашивали")
        rig.model.endReturnPreview()
        #expect(!rig.model.stageShowsReturned)
        await rig.time.advance(milliseconds: 400)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!rig.model.stageShowsReturned && rig.model.preview == nil, "сами не вернутся")
    }

    @Test("Нажали «Вернуть»: окна макета едут сразу, мышь уходит — держатся; отпускают их, только перечитав столы")
    func pressHoldsUntilTheDesksAreRead() async throws {
        let rig = ModelRig()
        let gate = Gate()
        rig.windows.restoreGate = gate
        await rig.start()
        defer { rig.model.stop() }
        await hover(rig)
        rig.model.perform(.restore)
        #expect(await eventually { rig.model.stageReturn == .working })
        rig.model.endReturnPreview()
        #expect(rig.model.stageShowsReturned, "возврат идёт: макет держит места")
        // Настоящие окна встали, и столы это знают; отпущенный раньше макет показал бы их на прежних местах.
        let landed = DeskScenes.placed(rig.windows.desksSnapshot, by: rig.windows.ghostList)
        rig.windows.desksSnapshot = landed
        #expect(rig.model.canvas.desks != landed)
        let model = rig.model
        let released = Task { @MainActor in
            while model.stageShowsReturned { await Task.yield() }
            return model.canvas.desks
        }
        await gate.open()
        await rig.model.waitForActions()
        #expect(await released.value == landed, "к этому мигу столы уже перечитаны")
        #expect(rig.model.stageReturn == nil && rig.model.preview == nil)
    }

    @Test("Нажатие без наведения (клавиатура, меню): окна макета держат места от нажатия до конца")
    func pressWithoutHover() async {
        let rig = ModelRig()
        let gate = Gate()
        rig.windows.restoreGate = gate
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.restore)
        #expect(await eventually { rig.model.stageReturn == .working })
        await gate.open()
        await rig.model.waitForActions()
        #expect(!rig.model.stageShowsReturned)
    }

    @Test("Другой профиль: окна макета трогаются, когда места нового профиля уже известны, — на места прежнего не едут")
    func switchStartsWithTheNewPlaces() async {
        let rig = ModelRig()
        let gate = Gate()
        rig.windows.restoreGate = gate
        rig.windows.infoList = F.threeProfileWindowProfiles()
        await rig.start()
        defer { rig.model.stop() }
        let places = DeskScenes.evening()
        rig.windows.ghostList = places
        #expect(rig.model.canvas.ghosts != places)
        let model = rig.model
        let seen = Task { @MainActor in
            while model.stageReturn != .working { await Task.yield() }
            return model.canvas.ghosts
        }
        rig.model.perform(.applyArrangement("arr-evening"))
        #expect(await seen.value == places)
        await gate.open()
        await rig.model.waitForActions()
        #expect(!rig.model.stageShowsReturned)
    }

    @Test("«Запомнить», «Отменить» и другие действия окна макета не трогают")
    func otherActionsLeaveTheStage() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        for action in [AppCommand.remember, .undo, .rememberInto("arr-work")] {
            await rig.model.run(action)
            #expect(rig.model.stageReturn == nil && rig.model.preview == nil, "\(action)")
        }
    }

    @Test("Опоздавший ответ о столах не перетирает свежий: окна макета не прыгают назад")
    func lateAnswerIsDropped() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        let gate = Gate()
        rig.windows.desksGate = gate
        let late = Task { await rig.model.reloadCanvas() }
        #expect(await eventually { rig.windows.desksGate == nil }, "первый вопрос задан и застрял")
        let landed = DeskScenes.placed(rig.windows.desksSnapshot, by: rig.windows.ghostList)
        rig.windows.desksSnapshot = landed
        await rig.model.reloadCanvas()
        #expect(rig.model.canvas.desks == landed)
        await gate.open()
        await late.value
        #expect(rig.model.canvas.desks == landed, "старый ответ пришёл позже и выброшен")
    }

    @Test("Окно закрыли с клавиатуры, пока мышь над «Вернуть»: открытое снова, оно показывает, как всё стоит")
    func closedWhileHovering() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.windowAppeared()
        await hover(rig)
        rig.model.windowDisappeared()
        #expect(!rig.model.stageShowsReturned)
        rig.model.windowAppeared()
        #expect(!rig.model.stageShowsReturned && rig.model.returnPreviewTask == nil)
    }
}

@MainActor
@Suite("Снимок стола летит в карточку: когда, в какую и что на ней, пока он в пути", .timeLimit(.hangGuard))
struct SnapshotFlightTests {
    private typealias F = MonitorFixtures

    private func active(_ rig: ModelRig) throws -> ArrangementInfo { try #require(rig.model.activeArrangement) }

    @Test("«Запомнить» при открытом окне: снимок летит в выбранный профиль; на карточке до посадки прежняя картинка, потом — новая")
    func pictureChangesOnLanding() async throws {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.windowAppeared()
        let before = try active(rig)
        rig.windows.windowsToPin = F.editWindows(prefix: "fresh")
        await rig.model.run(.remember)
        let flight = try #require(rig.model.snapshotFlight)
        #expect(flight.profileID == before.id && !flight.landed)
        let after = try active(rig)
        #expect(after.windows == F.editWindows(prefix: "fresh"), "модель уже знает новые окна")
        #expect(rig.model.pictureWindows(after) == before.windows, "снимок в пути — картинка прежняя")
        for other in rig.model.arrangements where other.id != after.id { #expect(rig.model.pictureWindows(other) == other.windows) }
        rig.model.snapshotLanded(flight.id)
        #expect(rig.model.snapshotFlight?.landed == true && rig.model.pictureWindows(after) == after.windows)
        rig.model.snapshotGone(flight.id)
        #expect(rig.model.snapshotFlight == nil)
    }

    @Test("Карточка не мигает новой картинкой до отлёта: снимок трогается раньше, чем профили перечитаны")
    func noFlashBeforeTheFlight() async throws {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.windowAppeared()
        let before = try active(rig)
        rig.windows.windowsToPin = F.editWindows(prefix: "fresh")
        let model = rig.model
        let watch = Task { @MainActor in
            var shown: [[ArrangementWindow]] = []
            while !Task.isCancelled {
                if let item = model.activeArrangement { shown.append(model.pictureWindows(item)) }
                await Task.yield()
            }
            return shown
        }
        await rig.model.run(.remember)
        watch.cancel()
        let shown = await watch.value
        #expect(!shown.isEmpty && shown.allSatisfy { $0 == before.windows })
    }

    @Test("Не запомнилось, нет доступа к окнам или окно закрыто — снимок не летит")
    func noFlightWithoutSaving() async {
        let refused = ModelRig()
        refused.windows.saveResult = .refused("мониторы ещё не подтверждены — подождите несколько секунд")
        let blocked = ModelRig(permission: .notGranted)
        let closed = ModelRig()
        for (rig, open) in [(refused, true), (blocked, true), (closed, false)] {
            await rig.start()
            if open { rig.model.windowAppeared() }
            await rig.model.run(.remember)
            #expect(rig.model.snapshotFlight == nil)
            rig.model.stop()
        }
    }

    @Test("Первый профиль и «Новый профиль»: карточка появляется с пустым столом, снимок привозит окна")
    func newCards() async throws {
        let first = ModelRig()
        var infos = F.windowProfiles()
        infos[0].arrangements = []
        first.windows.infoList = infos
        await first.start()
        first.model.windowAppeared()
        await first.model.run(.remember)
        let created = try active(first)
        #expect(first.model.snapshotFlight?.profileID == created.id && first.model.pictureWindows(created).isEmpty)
        first.model.stop()

        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.windowAppeared()
        await rig.model.run(.createProfile(name: "Созвоны"))
        let fresh = try active(rig)
        #expect(fresh.name == "Созвоны" && rig.model.snapshotFlight?.profileID == fresh.id)
        #expect(rig.model.pictureWindows(fresh).isEmpty && !fresh.windows.isEmpty)
    }

    @Test("Новая карточка не мигает окнами до отлёта снимка: с первого мига на ней пустой стол — и у «Нового профиля», и у самого первого")
    func newCardStartsEmpty() async throws {
        for command in [AppCommand.createProfile(name: "Созвоны"), .remember] {
            let rig = ModelRig()
            if command == .remember {
                var infos = F.windowProfiles()
                infos[0].arrangements = []
                rig.windows.infoList = infos
            }
            await rig.start()
            rig.model.windowAppeared()
            #expect(await eventually { rig.model.backgroundTasks.isEmpty })
            let model = rig.model
            let old = Set(model.arrangements.map(\.id))
            let watch = Task { @MainActor in
                var shown: [[ArrangementWindow]] = []
                while !Task.isCancelled {
                    if let item = model.activeArrangement, !old.contains(item.id) { shown.append(model.pictureWindows(item)) }
                    await Task.yield()
                }
                return shown
            }
            await rig.model.run(command)
            for _ in 0..<3 { await Task.yield() }
            watch.cancel()
            let shown = await watch.value
            #expect(!shown.isEmpty && shown.allSatisfy(\.isEmpty), "\(command)")
            rig.model.stop()
        }
    }

    @Test("Запомнили дважды подряд: прежний снимок не снимает новый; окно закрыли — не летит ничего и карточка новая")
    func secondFlightAndClosing() async throws {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.windowAppeared()
        await rig.model.run(.remember)
        let old = try #require(rig.model.snapshotFlight)
        await rig.model.run(.remember)
        let new = try #require(rig.model.snapshotFlight)
        #expect(new.id > old.id)
        rig.model.snapshotLanded(old.id)
        rig.model.snapshotGone(old.id)
        #expect(rig.model.snapshotFlight == new)
        rig.model.windowDisappeared()
        let item = try active(rig)
        #expect(rig.model.snapshotFlight == nil && rig.model.pictureWindows(item) == item.windows)
    }
}

@MainActor
@Suite("Движение в настоящем окне: снимок долетает и исчезает, кольцо переезжает", .serialized, .timeLimit(.hangGuard))
struct MotionWindowTests {
    @Test("Нажали «Запомнить»: снимок стола долетел, карточка узнала новые окна, поверх страницы ничего не осталось")
    func snapshotArrives() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 980))
        defer { window.close(); rig.model.stop() }
        await window.settle(600)
        rig.windows.windowsToPin = MonitorFixtures.editWindows(prefix: "fresh").filter { $0.desktopID == nil } + MonitorFixtures.stageWindows()
        #expect(await window.click("action.remember"))
        #expect(await eventually { rig.model.snapshotFlight != nil })
        #expect(await eventually { rig.model.snapshotFlight == nil }, "долетел и растворился")
        let id = try #require(rig.model.activeArrangement).id
        #expect(await window.frame("profile.\(id).window.stage-w5") != nil, "на карточке — окна, которые привёз снимок")
    }

    @Test("Кольцо выбранного профиля одно и переезжает к карточке, на которую нажали")
    func ringFollowsTheProfile() async throws {
        let rig = ModelRig()
        rig.windows.infoList = MonitorFixtures.threeProfileWindowProfiles()
        await rig.start()
        rig.model.windowAppeared()
        let window = stage(rig, size: NSSize(width: 1120, height: 980))
        defer { window.close(); rig.model.stop() }
        await window.settle(600)
        func ringIsOn(_ id: String) -> Bool {
            guard let ring = window.frames.frame("profiles.ring"), let picture = window.frames.frame("profile.\(id).picture") else { return false }
            return abs(ring.midX - picture.midX) < 1 && abs(ring.midY - picture.midY) < 1 && ring.width > picture.width
        }
        #expect(ringIsOn("arr-work"), "\(String(describing: window.frames.frame("profiles.ring")))")
        #expect(await window.click("profile.arr-evening.picture"))
        await rig.model.waitForActions()
        var steps = 0
        while !ringIsOn("arr-evening"), steps < 100 {
            await window.settle(40)
            steps += 1
        }
        #expect(ringIsOn("arr-evening"), "\(String(describing: window.frames.frame("profiles.ring")))")
    }
}
