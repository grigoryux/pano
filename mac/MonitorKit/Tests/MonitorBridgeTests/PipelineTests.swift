import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

// ═══════════════════════════════════════════════════════════════════════════════
// Сквозной сценарий владельца в одном процессе: НАСТОЯЩИЕ координаторы экранов и окон, оба переводчика и общие ручные часы;
// подставные только «система» (экраны и окна). Проверяет договор между слоями: фазы экранов («неустойчиво», «подтверждено»)
// → слой окон; один переключатель «Автовосстановление» на оба слоя; что в итоге видит окно программы.
// Боль владельца: после переподключения macOS сбивает расстановку экранов и сгребает окна — их нужно вернуть руками.
// ═══════════════════════════════════════════════════════════════════════════════

/// Стенд: два координатора на одних часах, подставные экраны и окна, переводчики, подписки на состояния для окна.
final class Pipeline: @unchecked Sendable {
    static let fixed = Date(timeIntervalSince1970: 1_760_000_000)

    let clock = ManualClock()
    let world: BridgeWorld
    let desktop: PipelineDesktop
    let log = MemoryEventLog()
    let dir = TempDir()
    let displayCoordinator: DisplayCoordinator<ManualClock>
    let windowCoordinator: WindowCoordinator
    let displayAdapter: DisplayControlAdapter<ManualClock>
    let windowAdapter: WindowControlAdapter
    private let displayStates = Locked<[DisplayLayerState]>([])
    private let windowStates = Locked<[WindowLayerState]>([])
    private let tasks = Locked<[Task<Void, Never>]>([])
    private let triggers: AsyncStream<WindowTrigger>.Continuation
    private let triggerStream: AsyncStream<WindowTrigger>

    /// Три окна, как владелец расставил: по одному на левую, среднюю и правую панели (рамки в общих координатах).
    static let arranged: [LiveWindow] = [
        PipelineDesktop.window(1, CGRect(x: -2048 + 100, y: -1280 + 100, width: 800, height: 600)),
        PipelineDesktop.window(2, CGRect(x: 0 + 200, y: -1280 + 150, width: 900, height: 700)),
        PipelineDesktop.window(3, CGRect(x: 2056 + 300, y: -1421 + 200, width: 1000, height: 800)),
    ]

    /// - Parameters:
    ///   - displays: экраны «системы» на старте (по умолчанию — прежний набор владельца);
    ///   - connections: чтение подключений мониторов (видеовыходы Mac); `nil` — без него, как раньше;
    ///   - desks: экраны со столами, как их отвечает точный источник столов.
    init(
        displays: [ObservedDisplay] = Screens.good(), connections: (any DisplayConnectionProbing)? = nil,
        desks: [PipelineDesktop.Screen] = PipelineDesktop.goodScreens
    ) {
        let world = BridgeWorld(displays: displays)
        self.world = world
        let desktop = PipelineDesktop(windows: Pipeline.arranged, screens: desks)
        self.desktop = desktop
        let store = LayoutStore(url: dir.file("layouts.json"), sink: log, now: { Pipeline.fixed })
        displayCoordinator = DisplayCoordinator(
            probe: world, modes: world, applier: world, store: store, sink: log, clock: clock, wallTime: { Pipeline.fixed })
        windowCoordinator = WindowCoordinator(
            source: desktop, mover: desktop, permission: desktop, drag: desktop, desktops: desktop,
            screenSlots: ScreenSlotsAdapter(probe: world, store: store, connections: connections),
            store: WindowsStore(url: dir.file("windows.json")), events: log, clock: clock, mode: .shadow, startDate: Pipeline.fixed)
        let windowFile = dir.file("windows.json")
        let windowAdapter = WindowControlAdapter(backend: windowCoordinator, windowsFile: windowFile)
        self.windowAdapter = windowAdapter
        displayAdapter = DisplayControlAdapter(
            coordinator: displayCoordinator, store: store, probe: world, sink: log, wall: { Pipeline.fixed }, connections: connections,
            autoApplyChanged: { on in await windowAdapter.setAutoRestore(on) })
        (triggerStream, triggers) = AsyncStream<WindowTrigger>.makeStream()
    }

    deinit {
        tasks.withLock { $0.forEach { $0.cancel() } }
        triggers.finish()
        displayAdapter.stop()
        windowAdapter.stop()
    }

    func start() async {
        displayAdapter.start()
        windowAdapter.start()
        let phases = displayCoordinator.phases
        let stream = triggerStream
        let windows = windowCoordinator
        let loop = Task { await windows.run(phases: phases, triggers: stream) }
        let displayStream = displayAdapter.stateUpdates()
        let windowStream = windowAdapter.stateUpdates()
        let displayWatch = Task { [displayStates] in for await state in displayStream { displayStates.withLock { $0.append(state) } } }
        let windowWatch = Task { [windowStates] in for await state in windowStream { windowStates.withLock { $0.append(state) } } }
        tasks.withLock { $0 = [loop, displayWatch, windowWatch] }
        await displayCoordinator.start()
        await settle()
    }

    var display: DisplayLayerState? { displayStates.withLock { $0.last } }
    var windows: WindowLayerState? { windowStates.withLock { $0.last } }

    /// Всё, что слои показали окну за время стенда (описания значений состояний): для проверки приватности.
    var shownStates: [String] {
        displayStates.withLock { $0.map { String(describing: $0) } } + windowStates.withLock { $0.map { String(describing: $0) } }
    }

    /// Событие рабочего стола (сон, смена стола, запуск приложения) для слоя окон.
    func send(_ trigger: WindowTrigger) { triggers.yield(trigger) }

    func settle() async {
        for _ in 0..<40 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(2))
    }

    func drive(_ seconds: Double, step: Duration = .milliseconds(250)) async {
        let total = Duration.seconds(seconds)
        var elapsed = Duration.zero
        while elapsed < total {
            await settle()
            await clock.advance(by: step)
            elapsed += step
        }
        await settle()
    }

    /// Запускает действие параллельно с ходом часов; когда оно вернулось, часы останавливаются.
    func call<T: Sendable>(_ body: @escaping @Sendable () async -> T) async -> T {
        let done = Locked(false)
        let task = Task { () -> T in
            let value = await body()
            done.withLock { $0 = true }
            return value
        }
        for _ in 0..<600 {
            if done.withLock({ $0 }) { break }
            await settle()
            await clock.advance(by: .milliseconds(500))
        }
        return await task.value
    }

    /// Что делает macOS после переподключения: сбивает расстановку экранов (левая и средняя поменялись) и сгребает окна на
    /// встроенный экран. Порядок как в жизни: сначала колбэк об изменении экранов, потом уже окна съезжают.
    func scramble(rightID: UInt32 = 10) async {
        world.set([
            Screens.builtin(), Screens.left(origin: CGPoint(x: 8, y: -1280)), Screens.middle(origin: CGPoint(x: -2040, y: -1280)),
            Screens.right(id: rightID),
        ])
        await displayCoordinator.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: 2))
        await settle()
        desktop.setFrame(1, CGRect(x: 40, y: 60, width: 800, height: 600))
        desktop.setFrame(2, CGRect(x: 70, y: 90, width: 900, height: 700))
        desktop.setFrame(3, CGRect(x: 100, y: 120, width: 1000, height: 800))
    }

    /// Раскладка и окна сохранены, экраны подтверждены: «хороший день» перед переподключением.
    func prepareSavedDay() async throws {
        await start()
        await drive(12)
        let saved = await call { await self.displayAdapter.saveCurrentLayout() }
        try #require(saved.kind == .done, "\(saved)")
        await drive(8)
        let pinned = await call { await self.windowAdapter.saveWindows(pinned: true) }
        try #require(pinned == .done(count: 3), "\(pinned)")
    }

    func expectArrangementRestored(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(world.origin(of: "TriFold-L") == CGPoint(x: -2048, y: -1280), "левая на месте", sourceLocation: sourceLocation)
        #expect(world.origin(of: "TriFold-M") == CGPoint(x: 0, y: -1280), "средняя на месте", sourceLocation: sourceLocation)
    }

    func expectWindowsReturned(sourceLocation: SourceLocation = #_sourceLocation) {
        for window in Pipeline.arranged {
            let frame = desktop.frame(window.handle.token)
            #expect(frame != nil && abs(frame!.minX - window.frame.minX) <= 2 && abs(frame!.minY - window.frame.minY) <= 2,
                    "окно \(window.handle.token) вернулось на место: \(frame as Any) вместо \(window.frame)", sourceLocation: sourceLocation)
        }
    }
}

@Suite("Сквозной сценарий: переподключение экранов и окон", .timeLimit(.hangGuard(minutes: 2)))
struct PipelineTests {
    @Test("Автовосстановление включено: экраны возвращаются сами, затем окна на свои места; окно программы видит «применено» и «вернула 3»")
    func replugRestoresScreensThenWindows() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.displayAdapter.setAutoApply(true)  // один переключатель — оба слоя
        await p.scramble()
        await p.drive(15)

        p.expectArrangementRestored()
        p.expectWindowsReturned()
        #expect(p.world.commits.count == 1, "экраны записаны один раз")
        guard case .applied? = p.display?.status else {
            Issue.record("окно должно видеть «применено»: \(p.display as Any)")
            return
        }
        guard case .restored(let placed, let total, let reasons, _)? = p.windows?.status else {
            Issue.record("окно должно видеть «вернула окна»: \(p.windows as Any)")
            return
        }
        #expect(placed == 3 && total == 3 && reasons.isEmpty, "\(placed) из \(total), \(reasons)")
        #expect(p.windows?.canUndo == true)
        #expect(p.windows?.counts.saved == 3 && p.windows?.counts.seen == 3 && p.windows?.counts.known == 3)
    }

    @Test("Автовосстановление выключено (режим тени): ничего не двигается, окно видит «стоят не так»; затем кнопки «Применить сейчас» и «Применить окна»")
    func shadowModeThenManualButtons() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.scramble()
        await p.drive(15)

        #expect(p.world.commits.isEmpty, "режим тени: раскладка не записана")
        #expect(p.desktop.moves.isEmpty, "режим тени: окна не тронуты")
        #expect(p.display?.status == .differs(changes: 2), "\(p.display as Any)")
        #expect(p.windows?.canUndo == false)
        #expect(p.log.kinds().contains("apply.shadow") && p.log.kinds().contains("window.shadow"), "в журнале — что сделала бы")

        // Владелец жмёт «Применить сейчас».
        let applied = await p.call { await p.displayAdapter.applyNow() }
        #expect(applied.kind == .done && applied.count == 2, "\(applied)")
        p.expectArrangementRestored()
        await p.drive(6)
        #expect(p.desktop.moves.isEmpty, "окна по-прежнему не тронуты: слой окон тоже в тени")

        // Владелец жмёт «Применить окна».
        let report = await p.call { await p.windowAdapter.restoreNow(dryRun: false) }
        #expect(report.refusal == nil && report.moved == 3 && !report.dryRun, "\(report)")
        p.expectWindowsReturned()
        #expect(p.windows?.canUndo == true)
        // «Отменить» возвращает окна, как были до возврата (сгребёнными).
        let undone = await p.call { await p.windowAdapter.undo() }
        #expect(undone.kind == .done && undone.count == 3, "\(undone)")
        #expect(p.desktop.frame(1) == CGRect(x: 40, y: 60, width: 800, height: 600))
        #expect(p.windows?.canUndo == false)
    }

    @Test("Панель DisplayLink пересоздана с новым номером: экраны и окна находят её по имени и встают на места")
    func displayLinkPanelWithNewID() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.displayAdapter.setAutoApply(true)
        await p.scramble(rightID: 22)
        await p.drive(15)
        p.expectArrangementRestored()
        p.expectWindowsReturned()
        #expect(p.world.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421), "правая как была")
        guard case .restored(let placed, let total, _, _)? = p.windows?.status else {
            Issue.record("окно должно видеть «вернула окна»: \(p.windows as Any)")
            return
        }
        #expect(placed == 3 && total == 3)
    }

    @Test("Закрытая и открытая крышка — два набора: у каждого своя раскладка и свои окна; открыли крышку — вернулся прежний набор с его окнами")
    func lidClosedAndOpenAreTwoSets() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()  // набор из четырёх экранов: раскладка и три окна
        let fourSetID = try #require(await p.displayAdapter.profiles().first?.id)

        // Крышку закрыли: встроенный экран выключен, главным стал средний; окна поехали вместе со своими экранами.
        p.world.set([
            Screens.builtin(active: false), Screens.left(origin: CGPoint(x: -2048, y: 0)), Screens.middle(origin: .zero),
            Screens.right(origin: CGPoint(x: 2048, y: -141)),
        ], main: 4)
        await p.displayCoordinator.ingest(.reconfigure(flags: 1 << 9, displayID: 1))
        await p.settle()
        // Окна поехали вместе со своими экранами (левая и средняя ушли на 1280 вниз, правая — на 1280 вниз и на 8 влево).
        p.desktop.setFrame(1, CGRect(x: -1948, y: 100, width: 800, height: 600))
        p.desktop.setFrame(2, CGRect(x: 200, y: 150, width: 900, height: 700))
        p.desktop.setFrame(3, CGRect(x: 2348, y: 59, width: 1000, height: 800))
        await p.drive(14)
        #expect(p.display?.status == .noProfile, "для набора с закрытой крышкой раскладки нет, а не «ждём 3 из 4»: \(p.display as Any)")
        #expect(p.display?.setIsComplete == true)
        let closedSave = await p.call { await p.displayAdapter.saveCurrentLayout() }
        #expect(closedSave.kind == .done && closedSave.count == 3, "\(closedSave)")
        await p.drive(8)
        #expect(p.windows?.hasProfile == false, "окон для набора с закрытой крышкой ещё нет")
        let closedWindows = await p.call { await p.windowAdapter.saveWindows(pinned: true) }
        #expect(closedWindows.kind == .done, "\(closedWindows)")
        #expect(await p.windowAdapter.profileInfo().count == 2, "два набора — две записи окон")
        #expect(await p.windowAdapter.profileInfo().filter(\.isCurrent).count == 1, "набор, по которому работает слой окон, отмечен ровно один")

        // Крышку открыли: вернулся набор из четырёх экранов, окна встали как были.
        p.world.set(Screens.good())
        await p.displayCoordinator.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: 1))
        await p.settle()
        for window in Pipeline.arranged { p.desktop.setFrame(window.handle.token, window.frame) }
        await p.drive(12)
        #expect(p.display?.status == .idle, "\(p.display as Any)")
        #expect(p.windows?.hasProfile == true && p.windows?.counts.saved == 3, "окна набора из четырёх экранов снова в работе")
        let infos = await p.windowAdapter.profileInfo()
        #expect(infos.contains { $0.setID == fourSetID && $0.pinnedCount == 3 }, "окна набора из четырёх лежат под ключом его раскладки")
        #expect(infos.filter(\.isCurrent).map(\.setID) == [fourSetID], "крышку открыли — текущий набор из четырёх, набор с закрытой крышкой больше не текущий")
    }

    @Test("Проверка записи: окна замирают на её время — снимок, сделанный пока экраны сдвинуты, не портит записанные окна")
    func writeCheckDoesNotPoisonWindowProfile() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        let windowsFile = p.dir.file("windows.json")
        func slots() -> [String: String] {
            let document = WindowsStore(url: windowsFile).load().document
            guard let profile = document.profiles.values.first else { return [:] }
            return Dictionary(uniqueKeysWithValues: profile.lastGood.map { ($0.title, $0.placement.slot.rawValue) })
        }
        await p.drive(40)  // условия записи окон открыты: набор полон дольше 20 с, всё тихо
        let before = slots()
        #expect(before["Заметка 1"] == "левая" && before["Заметка 2"] == "средняя", "\(before)")

        let logBefore = p.log.events.count
        let done = Locked(false)
        let task = Task { () -> ActionResult in
            let result = await p.displayAdapter.checkWrite(.swapNeighbors)
            done.withLock { $0 = true }
            return result
        }
        await p.drive(6)  // сдвиг записан и держится
        // Окна едут вместе со своими экранами: окно левой теперь на месте средней и наоборот.
        p.desktop.setFrame(1, CGRect(x: -1948 + 2048, y: -1180, width: 800, height: 600))
        p.desktop.setFrame(2, CGRect(x: 200 - 2048, y: -1130, width: 900, height: 700))
        while !done.withLock({ $0 }) { await p.drive(0.5) }  // держим 20 с, возвращаем
        for window in Pipeline.arranged { p.desktop.setFrame(window.handle.token, window.frame) }
        let result = await task.value
        #expect(result.kind == .done, "\(result)")
        await p.drive(25)  // набор подтверждается заново, окна снова записываются как прежде

        let kinds = p.log.events.dropFirst(logBefore).map(\.kind)
        let freeze = try #require(kinds.firstIndex(of: "window.freeze"), "слой окон замер: \(kinds)")
        let epoch = try #require(kinds.dropFirst(freeze).firstIndex(of: "window.epoch"), "набор подтверждён заново")
        #expect(!kinds[freeze..<epoch].contains("window.capture"), "пока экраны сдвинуты, окна не записываются")
        #expect(slots() == before, "записанные окна не испорчены: \(slots())")
    }

    @Test("Пока экраны не подтверждены, окна не возвращаются: «Применить окна» отказывает с объяснением, а не двигает окна по старым границам")
    func windowsWaitForDisplays() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.scramble()
        await p.drive(1)  // экраны ещё собираются: «неустойчиво»
        let report = await p.call { await p.windowAdapter.restoreNow(dryRun: false) }
        #expect(report.refusal != nil && report.moved == 0, "\(report)")
        #expect(p.desktop.moves.isEmpty)
    }

    @Test("Рабочие столы сквозь мост: окно программы закрыто — столы каждого экрана с номерами и открытым, без приложений; открыто — приложения по столам и окна для холста; окно другого стола — на своём столе; свёрнутое не считается")
    func desksThroughTheBridge() async throws {
        let p = Pipeline()
        // Оконный сервер знает ещё два окна почты, которых нет в описи Accessibility: одно на втором столе средней панели,
        // другое свёрнуто на левой (в описи оно не на экране, а его стол открыт).
        p.desktop.setCGOnly([
            CGOnlyWindow(number: 900, pid: 600, bundleID: "com.example.mail", bounds: CGRect(x: 100, y: -1100, width: 800, height: 600), classification: .otherSpace),
            CGOnlyWindow(number: 901, pid: 600, bundleID: "com.example.mail", bounds: CGRect(x: -1900, y: -1100, width: 800, height: 600), classification: .minimized),
        ])
        p.desktop.setDesktops(901, [PipelineDesktop.Desk.left1])
        try await p.prepareSavedDay()
        await p.drive(3)

        let closed = await p.windowAdapter.desks()
        #expect(closed.source == .exact, "\(closed.source)")
        #expect(closed.screens.map(\.slot) == ["левая", "ноутбук", "правая", "средняя"], "\(closed.screens.map(\.slot))")
        #expect(closed.screen(for: "средняя")?.desktops.map(\.number) == [1, 2])
        #expect(closed.screen(for: "средняя")?.current?.id == PipelineDesktop.Desk.middle1)
        #expect(closed.screens.allSatisfy { $0.isEmpty } && closed.windows.isEmpty, "окно программы закрыто — приложений и окон нет")

        await p.windowAdapter.setDesksWatched(true)
        let open = await p.windowAdapter.desks()
        let notes = AppOnScreen(bundleID: PipelineDesktop.app, windows: 1)
        let mail = AppOnScreen(bundleID: "com.example.mail", windows: 1)
        #expect(["левая", "правая", "средняя"].map { open.screen(for: SlotID($0))?.currentApps } == [[notes], [notes], [notes]])
        #expect(open.screen(for: "средняя")?.desktops[1].apps == [mail], "окно другого стола — на своём столе")
        #expect(open.screen(for: "левая")?.elsewhereApps == [], "свёрнутое на открытом столе не считается нигде")
        #expect(open.windows.map(\.id).sorted() == ["1", "2", "3", "900"])
        #expect(open.windows.first { $0.id == "900" }?.desktopID == PipelineDesktop.Desk.middle2)
        #expect(open.windows.allSatisfy { $0.misplacedGhostID == nil })
        #expect((p.windows?.desksRevision ?? 0) > 0, "окно перечитывает столы по ревизии")

        await p.windowAdapter.setDesksWatched(false)
        #expect(await p.windowAdapter.desks().windows.isEmpty, "окно закрыто — окна для холста не держатся")
    }

    @Test("Первый запуск, раскладка экранов не сохранена (набор незнакомый): окно видит столы и окна подключённых экранов — на тех же местах, что плитки холста")
    func firstLaunchShowsDesksOnTheCanvasSlots() async throws {
        let p = Pipeline()
        await p.start()
        await p.drive(14)  // набор собрался, раскладки нет — «незнакомый набор»
        #expect(p.display?.status == .noProfile, "\(p.display as Any)")
        await p.windowAdapter.setDesksWatched(true)
        let desks = await p.windowAdapter.desks()
        let canvas = await p.displayAdapter.currentMonitors()
        #expect(desks.source == .exact)
        #expect(Set(desks.screens.map(\.slot)) == Set(canvas.monitors.filter(\.isConnected).map(\.slot)), "\(desks.screens.map(\.slot))")
        #expect(desks.screens.allSatisfy { !$0.desktops.isEmpty && $0.current != nil })
        #expect(desks.windows.map(\.id).sorted() == ["1", "2", "3"], "окна на экранах видны с первого запуска")
        #expect(p.desktop.moves.isEmpty)
    }

    @Test("Владелец переключил стол на средней панели: столы пересчитаны сразу и ревизия выросла; заметки — на прежнем столе, почта — на открытом; остальные экраны не тронуты")
    func switchingTheDesktopMovesAppsBetweenDesktops() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.drive(3)
        await p.windowAdapter.setDesksWatched(true)
        await p.drive(1)
        let before = p.windows?.desksRevision ?? 0

        // Открылся второй стол средней панели: окно заметок ушло с экрана (оконный сервер его знает), на новом столе — окно почты.
        let gone = Pipeline.arranged[1]
        p.desktop.openDesktop(PipelineDesktop.Desk.middle2, onDisplay: 4)
        p.desktop.remove(gone.handle.token)
        p.desktop.setCGOnly([
            CGOnlyWindow(number: Int(gone.handle.token), pid: PipelineDesktop.pid, bundleID: PipelineDesktop.app, bounds: gone.frame, classification: .otherSpace),
        ])
        p.desktop.add(PipelineDesktop.window(7, CGRect(x: 300, y: -1000, width: 700, height: 500), bundleID: "com.example.mail", pid: 600))
        p.send(.activeSpaceChanged)
        await p.settle()

        let desks = await p.windowAdapter.desks()
        let notes = AppOnScreen(bundleID: PipelineDesktop.app, windows: 1)
        let middle = try #require(desks.screen(for: "средняя"))
        #expect(middle.current?.id == PipelineDesktop.Desk.middle2)
        #expect(middle.currentApps == [AppOnScreen(bundleID: "com.example.mail", windows: 1)])
        #expect(middle.desktops[0].apps == [notes], "заметки остались на первом столе")
        #expect(desks.screen(for: "левая")?.currentApps == [notes] && desks.screen(for: "правая")?.currentApps == [notes])
        #expect((p.windows?.desksRevision ?? 0) > before, "смена стола видна окну без такта")
    }

    @Test("Призраки окон на холсте: после «Сохранить окна» — три призрака по местам; перенос призрака меняет запись, «Удалить окна набора» убирает профиль")
    func ghostsMoveAndDelete() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.drive(6)
        let ghosts = await p.windowAdapter.ghosts()
        #expect(ghosts.count == 3 && Set(ghosts.map(\.slot)) == ["левая", "средняя", "правая"], "\(ghosts)")
        #expect(ghosts.allSatisfy { $0.isPinned }, "окна закреплены кнопкой")
        #expect(ghosts.allSatisfy { $0.state == .inPlace }, "окна стоят там, где записаны: \(ghosts.map(\.state))")
        #expect(ghosts.allSatisfy { $0.bundleID == PipelineDesktop.app }, "у каждого призрака — приложение окна (для значка): \(ghosts.map(\.bundleID))")

        // Владелец перетащил призрак левой панели на правую.
        let moved = try #require(ghosts.first { $0.slot == "левая" })
        let target = GhostPlacement(slot: "правая", fraction: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3))
        let result = await p.call { await p.windowAdapter.moveGhost(moved.id, to: target) }
        #expect(result.kind == .done, "\(result)")
        let after = await p.windowAdapter.ghosts()
        let changed = try #require(after.first { $0.id == moved.id })
        #expect(changed.slot == "правая" && changed.fraction == target.fraction, "\(changed)")
        #expect(changed.bundleID == PipelineDesktop.app, "перенос призрака не отнимает у него значок: \(changed.bundleID as Any)")
        #expect(changed.state == .willMove, "окно стоит на прежнем месте, не на новом: \(changed.state)")
        #expect(after.count == 3)

        // «Удалить окна набора»: профиль исчезает из файла, призраков нет; повторное удаление — «нечего».
        let setID = try #require(await p.windowAdapter.profileInfo().first?.setID)
        let deleted = await p.call { await p.windowAdapter.deleteWindows(setID: setID) }
        #expect(deleted.kind == .done, "\(deleted)")
        #expect(await p.windowAdapter.profileInfo().isEmpty)
        #expect(await p.windowAdapter.ghosts().isEmpty)
        let again = await p.call { await p.windowAdapter.deleteWindows(setID: setID) }
        #expect(again.kind == .nothingToDo, "\(again)")
    }
}

@Suite("Сквозной сценарий: новый тройной монитор и второй вход средней", .timeLimit(.hangGuard))
struct PipelineDuplicateTests {
    /// Пять экранов владельца на 07.11.2026 с его видеовыходами и столами панелей.
    private func newTriple() -> Pipeline {
        Pipeline(
            displays: Screens.newTriple(), connections: FakeConnectionProbe(outputs: Screens.newTripleOutputs),
            desks: PipelineDesktop.newTripleScreens)
    }

    @Test("★ «Запомнить» до решения отказывает → «Спрятать» → «Запомнить» → сон: macOS снова показала второй вход — PANO прячет его сама, мониторы и окна на местах, ключ окон тот же")
    func newTripleHideRememberSleepWake() async throws {
        let p = newTriple()
        await p.start()
        await p.drive(14)
        #expect(p.display?.status == .noProfile, "\(p.display as Any)")
        let early = await p.call { await p.displayAdapter.saveCurrentLayout() }
        #expect(early == .refused("Сначала решите про второй вход TriFold-M"), "\(early)")
        let hidden = await p.call { await p.displayAdapter.hideDuplicate("средняя 2") }
        #expect(hidden == .done(count: 1), "\(hidden)")
        let saved = await p.call { await p.displayAdapter.saveCurrentLayout() }
        #expect(saved.kind == .done && saved.count == 4, "\(saved)")
        await p.drive(8)
        let pinned = await p.call { await p.windowAdapter.saveWindows(pinned: true) }
        #expect(pinned == .done(count: 3), "\(pinned)")
        let setID = try #require(await p.displayAdapter.profiles().first { $0.isCurrent }?.id)
        await p.displayAdapter.setAutoApply(true)

        // Сон. После пробуждения macOS забыла повтор (второй вход снова свой экран), левая и средняя поменялись местами, окна сгребены.
        p.send(.willSleep)
        await p.displayCoordinator.ingest(.power(.sleep))
        await p.settle()
        p.world.set([
            Screens.builtin(), Screens.newMiddle().movedTo(CGPoint(x: -2872, y: -1440)), Screens.newLeft().movedTo(CGPoint(x: -312, y: -1440)),
            Screens.phantom(), Screens.newRight(),
        ])
        p.desktop.setFrame(1, CGRect(x: 40, y: 60, width: 800, height: 600))
        p.desktop.setFrame(2, CGRect(x: 70, y: 90, width: 900, height: 700))
        p.desktop.setFrame(3, CGRect(x: 100, y: 120, width: 1000, height: 800))
        await p.displayCoordinator.ingest(.power(.wake))
        p.send(.wake)
        await p.drive(25)

        #expect(p.world.current.first { $0.runtimeID == 5 }?.mirrorOf == 2, "второй вход снова спрятан")
        #expect(p.world.commits.last?.mirrorSteps.map(\.runtimeID) == [5], "спрятан той же записью, что вернула мониторы")
        #expect(p.world.current.first { $0.runtimeID == 3 }?.bounds.origin == CGPoint(x: -2872, y: -1440), "левая на месте")
        #expect(p.world.current.first { $0.runtimeID == 2 }?.bounds.origin == CGPoint(x: -312, y: -1440), "средняя на месте")
        p.expectWindowsReturned()
        #expect(await p.windowAdapter.profileInfo().map(\.setID) == [setID], "тот же набор — те же окна, второй записи окон нет")
        guard case .applied? = p.display?.status else {
            Issue.record("окно видит «применено»: \(p.display as Any)")
            return
        }
        #expect(p.log.events.last { $0.kind == "apply.start" }?.fields["hides"] == .int(1))
    }
}
