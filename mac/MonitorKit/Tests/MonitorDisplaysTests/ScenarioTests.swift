import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorDisplays

// ═══════════════════════════════════════════════════════════════════════════════
// Сценарии стабилизатора на подставном мире: «мир» имитирует систему (экраны появляются и пропадают, применение
// меняет положения, macOS может вернуть своё). Время — ручные часы: час сценария проходит за миллисекунды.
// Данные — из замеров 18–19.10: пробуждение из гибернации, номера DisplayLink 22/23/8/10, 17 пересозданий за 8 всплесков.
// Это проверка ЛОГИКИ, а не macOS: как система поведёт себя на самом деле, покажет лестница L0–L3 у владельца.
// ═══════════════════════════════════════════════════════════════════════════════

/// Массив под замком в виде класса: `Mutex` нельзя копировать, а в замыкание сборщика нужна ссылка.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { mutex.withLock { body(&$0) } }
}

/// Подставная система: экраны, режимы, применение. Всё, что у настоящей системы делают CoreGraphics и WindowServer.
final class FakeWorld: DisplayProbe, ModeCatalog, LayoutApplier, @unchecked Sendable {
    struct Inner {
        var displays: [ObservedDisplay]
        var mainID: UInt32?
        var commits: [ApplyPlan] = []
        var commitAttempts = 0
        var commitTimes: [Duration] = []
        var failNextWithCG = 0
        var revertTo: [ObservedDisplay]?
        var revertsLeft = 0
        var modes: [UInt32: [ModeSpec]] = [:]
        /// Каталоги с пометками системы (для выбора разрешения); нет — из `modes` без пометок.
        var catalogs: [UInt32: [CatalogMode]] = [:]
        /// Панели, которые режим не принимают: запись проходит без ошибки, положения ставятся, а режим остаётся прежним.
        var rejectModesOf: Set<UInt32> = []
        /// После смены режима панель пересоздаётся (как DisplayLink): пропадает на время и возвращается с новым номером.
        var recreate: [UInt32: (newID: UInt32, hiddenFor: Duration)] = [:]
        /// После следующей записи экран мигает: пропадает на время и возвращается с тем же номером.
        var blink: [UInt32: Duration] = [:]
        var hidden: [(display: ObservedDisplay, until: Duration)] = []
        /// Режимы, которые панель сама поставит себе в заданное время (приняла, а потом вернула своё).
        var scheduledModes: [(id: UInt32, mode: ModeSpec, at: Duration)] = []
        /// Что сделать в момент записи (до неё): например, прочитать файл раскладок.
        var onCommit: (@Sendable (ApplyPlan) -> Void)?
        var snapshotCalls = 0
        /// Видеоповторы: отказать на шаге повтора (ничего не записано) или принять запись и не спрятать (macOS промолчала).
        var failMirrors = false
        var ignoreMirrors = false
        /// Повтор встаёт не сразу, а через столько после записи (панель DisplayLink пересоздаёт себя).
        var mirrorDelay: Duration = .zero
        var scheduledMirrors: [(step: MirrorStep, at: Duration)] = []
        /// Повтор теряет имя: `NSScreen` его не присылает (снятый повтор имя получает обратно).
        var mirrorDropsName = false
        var droppedNames: [UInt32: String] = [:]
    }

    private let state: Mutex<Inner>
    private let clock: ManualClock

    init(clock: ManualClock, displays: [ObservedDisplay], mainID: UInt32?) {
        self.clock = clock
        self.state = Mutex(Inner(displays: displays, mainID: mainID))
    }

    func snapshot() async -> DisplaySnapshot {
        let now = clock.now.offset
        return state.withLock { inner in
            inner.snapshotCalls += 1
            for entry in inner.hidden where now >= entry.until { inner.displays.append(entry.display) }
            inner.hidden.removeAll { now >= $0.until }
            for change in inner.scheduledModes where now >= change.at {
                if let index = inner.displays.firstIndex(where: { $0.runtimeID == change.id }) {
                    inner.displays[index].mode = change.mode
                    inner.displays[index].bounds.size = CGSize(width: change.mode.width, height: change.mode.height)
                }
            }
            let present = Set(inner.displays.map(\.runtimeID))
            inner.scheduledModes.removeAll { now >= $0.at && present.contains($0.id) }
            for entry in inner.scheduledMirrors where now >= entry.at { Self.applyMirror(entry.step, to: &inner) }
            inner.scheduledMirrors.removeAll { now >= $0.at }
            return DisplaySnapshot(capturedAt: Date(timeIntervalSince1970: 1_760_000_000), displays: inner.displays, mainID: inner.mainID)
        }
    }

    /// Повтор, как его ставит система: второй вход встаёт туда же, где оригинал, и повторяет его; снятый — снова свой экран справа от всех.
    private static func applyMirror(_ step: MirrorStep, to inner: inout Inner) {
        guard let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) else { return }
        if let master = step.masterID, let original = inner.displays.first(where: { $0.runtimeID == master }) {
            inner.displays[index].mirrorOf = master
            inner.displays[index].bounds.origin = original.bounds.origin
            if inner.mirrorDropsName {
                inner.droppedNames[step.runtimeID] = inner.displays[index].evidence.name
                inner.displays[index].evidence.name = ""
            }
        } else {
            let edge = inner.displays.filter(\.isOnDesktop).max { $0.bounds.maxX < $1.bounds.maxX }
            inner.displays[index].mirrorOf = nil
            inner.displays[index].bounds.origin = CGPoint(x: edge?.bounds.maxX ?? 0, y: edge?.bounds.minY ?? 0)
            if let name = inner.droppedNames.removeValue(forKey: step.runtimeID) { inner.displays[index].evidence.name = name }
        }
    }

    func modes(for runtimeID: UInt32) async -> [ModeSpec] {
        state.withLock { $0.modes[runtimeID] ?? $0.catalogs[runtimeID]?.map(\.spec) ?? [] }
    }

    func catalog(for runtimeID: UInt32) async -> [CatalogMode] {
        state.withLock { $0.catalogs[runtimeID] ?? ($0.modes[runtimeID] ?? []).map { CatalogMode(spec: $0) } }
    }

    func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure> {
        let now = clock.now.offset
        state.withLock { $0.onCommit }?(plan)
        return state.withLock { inner -> Result<Void, ApplyFailure> in
            inner.commitAttempts += 1
            if inner.failNextWithCG > 0 {
                inner.failNextWithCG -= 1
                return .failure(.cg(step: "origin", code: 1001))
            }
            let known = Set(inner.displays.map(\.runtimeID))
            // Повторы — первые шаги транзакции: отказ на них — ничего не записано.
            if let first = plan.mirrorSteps.first, inner.failMirrors { return .failure(.cg(step: first.label, code: 1001)) }
            for step in plan.mirrorSteps where !known.contains(step.runtimeID) { return .failure(.cg(step: step.label, code: 1001)) }
            for step in plan.originSteps where !known.contains(step.runtimeID) {
                return .failure(.cg(step: "origin:#\(step.runtimeID)", code: 1001))
            }
            // Видеоповтор стоит там же, где оригинал, и своего положения не имеет: запись положения ему (и тому, кто становится повтором в
            // этой же транзакции) — отказ (план его не называет).
            var mirrors = Set(inner.displays.filter { $0.mirrorOf != nil }.map(\.runtimeID))
            for step in plan.mirrorSteps {
                if step.masterID == nil { mirrors.remove(step.runtimeID) } else { mirrors.insert(step.runtimeID) }
            }
            for step in plan.originSteps where mirrors.contains(step.runtimeID) {
                return .failure(.cg(step: "origin:#\(step.runtimeID)", code: 1001))
            }
            for step in plan.mirrorSteps where !inner.ignoreMirrors {
                if inner.mirrorDelay > .zero {
                    inner.scheduledMirrors.append((step, now + inner.mirrorDelay))
                } else {
                    Self.applyMirror(step, to: &inner)
                }
            }
            for step in plan.modeSteps where !inner.rejectModesOf.contains(step.runtimeID) {
                if let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) {
                    inner.displays[index].mode = step.to
                    inner.displays[index].bounds.size = CGSize(width: step.to.width, height: step.to.height)
                }
            }
            for step in plan.originSteps {
                if let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) {
                    inner.displays[index].bounds.origin = step.to
                }
            }
            inner.commits.append(plan)
            inner.commitTimes.append(now)
            inner.mainID = inner.displays.first { $0.bounds.origin == .zero && $0.mirrorOf == nil }?.runtimeID
            for step in plan.modeSteps {
                guard let (newID, hiddenFor) = inner.recreate[step.runtimeID],
                      let index = inner.displays.firstIndex(where: { $0.runtimeID == step.runtimeID }) else { continue }
                var display = inner.displays.remove(at: index)
                display.runtimeID = newID
                inner.hidden.append((display, now + hiddenFor))
                inner.recreate[step.runtimeID] = nil
            }
            for (id, hiddenFor) in inner.blink {
                guard let index = inner.displays.firstIndex(where: { $0.runtimeID == id }) else { continue }
                inner.hidden.append((inner.displays.remove(at: index), now + hiddenFor))
            }
            inner.blink.removeAll()
            if inner.revertsLeft > 0, let back = inner.revertTo {
                inner.revertsLeft -= 1
                inner.displays = back  // macOS вернула своё до того, как мы успели проверить
            }
            return .success(())
        }
    }

    // Управление сценарием.
    func set(_ displays: [ObservedDisplay], main: UInt32? = 1) {
        state.withLock {
            $0.displays = displays
            $0.mainID = main
        }
    }

    func failNextCommits(_ count: Int) { state.withLock { $0.failNextWithCG = count } }

    func macOSRevertsAfterCommit(to displays: [ObservedDisplay], times: Int) {
        state.withLock {
            $0.revertTo = displays
            $0.revertsLeft = times
        }
    }

    func setModes(_ modes: [ModeSpec], for id: UInt32) { state.withLock { $0.modes[id] = modes } }
    func setCatalog(_ catalog: [CatalogMode], for id: UInt32) { state.withLock { $0.catalogs[id] = catalog } }
    func rejectModes(of id: UInt32) { state.withLock { _ = $0.rejectModesOf.insert(id) } }
    func recreateAfterModeChange(of id: UInt32, newID: UInt32, hiddenFor: Duration) {
        state.withLock { $0.recreate[id] = (newID, hiddenFor) }
    }
    func blinkAfterNextCommit(_ id: UInt32, for duration: Duration) { state.withLock { $0.blink[id] = duration } }
    /// Панель сама поставит себе режим `mode` в момент `at` (по ручным часам).
    func scheduleMode(_ mode: ModeSpec, for id: UInt32, at: Duration) { state.withLock { $0.scheduledModes.append((id, mode, at)) } }
    func onCommit(_ hook: @escaping @Sendable (ApplyPlan) -> Void) { state.withLock { $0.onCommit = hook } }
    /// Система отказывает на шаге повтора (код 1001): транзакция отменена, ничего не записано.
    func failMirrorSteps(_ on: Bool = true) { state.withLock { $0.failMirrors = on } }
    /// Система принимает запись повтора, но второй вход так и остаётся своим экраном.
    func ignoreMirrorSteps(_ on: Bool = true) { state.withLock { $0.ignoreMirrors = on } }
    /// Повтор встаёт через `delay` после записи.
    func delayMirrors(by delay: Duration) { state.withLock { $0.mirrorDelay = delay } }
    /// Повтор теряет имя (`NSScreen` не присылает имени повтору).
    func mirrorsDropName() { state.withLock { $0.mirrorDropsName = true } }

    var commits: [ApplyPlan] { state.withLock { $0.commits } }
    var commitAttempts: Int { state.withLock { $0.commitAttempts } }
    var commitTimes: [Duration] { state.withLock { $0.commitTimes } }
    var current: DisplaySnapshot { state.withLock { DisplaySnapshot(capturedAt: Date(), displays: $0.displays, mainID: $0.mainID) } }
}

/// Стенд сценария: ручные часы, подставной мир, настоящее хранилище во временной папке, координатор и сборщики фаз.
final class Harness: @unchecked Sendable {
    let clock = ManualClock()
    let world: FakeWorld
    let log = MemoryEventLog()
    let dir = TempDirectory()
    let coordinator: DisplayCoordinator<ManualClock>
    private let phaseLog = Locked<[DisplayPhase]>([])
    private let statusLog = Locked<[DisplayLayerStatus]>([])
    private let collectors = Locked<[Task<Void, Never>]>([])

    convenience init(
        displays: [ObservedDisplay], profile: DisplayProfile? = Fixture.profile(), autoApply: Bool = true, mainID: UInt32? = 1,
        config: StabilizerConfig = StabilizerConfig(), assignments: [SlotAssignment] = Fixture.slots,
        schemaVersion: Int = LayoutDocument.currentSchema, duplicates: [DuplicateDecision] = []
    ) throws {
        try self.init(
            displays: displays, profiles: profile.map { [$0] } ?? [], autoApply: autoApply, mainID: mainID, config: config,
            assignments: assignments, schemaVersion: schemaVersion, duplicates: duplicates)
    }

    init(
        displays: [ObservedDisplay], profiles: [DisplayProfile], autoApply: Bool = true, mainID: UInt32? = 1,
        config: StabilizerConfig = StabilizerConfig(), assignments: [SlotAssignment] = Fixture.slots,
        schemaVersion: Int = LayoutDocument.currentSchema, duplicates: [DuplicateDecision] = []
    ) throws {
        world = FakeWorld(clock: clock, displays: displays, mainID: mainID)
        let url = dir.file("layouts.json")
        let document = LayoutDocument(
            schemaVersion: schemaVersion, assignments: assignments, profiles: profiles, autoApply: autoApply, duplicates: duplicates)
        try JSONStore<LayoutDocument>(url: url).save(document)
        let store = LayoutStore(url: url, sink: log, now: { Date(timeIntervalSince1970: 1_760_000_000) })
        coordinator = DisplayCoordinator(
            probe: world, modes: world, applier: world, store: store, sink: log, clock: clock, config: config,
            wallTime: { Date(timeIntervalSince1970: 1_760_000_000) })
        let phases = coordinator.phases
        let statuses = coordinator.statuses
        let phaseTask = Task { [phaseLog] in
            for await phase in phases { phaseLog.withLock { $0.append(phase) } }
        }
        let statusTask = Task { [statusLog] in
            for await status in statuses { statusLog.withLock { $0.append(status) } }
        }
        collectors.withLock { $0 = [phaseTask, statusTask] }
    }

    deinit {
        collectors.withLock { $0.forEach { $0.cancel() } }
    }

    var phases: [DisplayPhase] { phaseLog.withLock { $0 } }
    var statuses: [DisplayLayerStatus] { statusLog.withLock { $0 } }
    var lastVerified: DisplayEpoch? {
        for phase in phases.reversed() { if case .verified(let epoch) = phase { return epoch } }
        return nil
    }
    var verifiedEpochs: [DisplayEpoch] { phases.compactMap { if case .verified(let epoch) = $0 { epoch } else { nil } } }

    func start() async {
        await coordinator.start()
        await settle()
    }

    func settle() async {
        for _ in 0..<30 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(2))
    }

    func hint(_ hint: DisplayHint) async {
        await coordinator.ingest(hint)
        await settle()
    }

    func reconfigure(_ id: UInt32 = 1) async {
        await hint(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: id))
    }

    /// Двигает часы шагами, давая задачам координатора успеть между шагами.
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

    /// Положения экранов мира по местам (для сверки с профилем).
    func origin(of name: String) -> CGPoint? {
        world.current.displays.first { $0.evidence.name == name }?.bounds.origin
    }
}

extension Fixture {
    /// Расставлено так, как система поставила после пробуждения в 15:13: левая x=8, средняя x=−2040; правая стоит верно.
    static func swappedSet(rightID: UInt32 = 10) -> [ObservedDisplay] {
        [builtin(), left(origin: CGPoint(x: 8, y: -1280)), middle(origin: CGPoint(x: -2040, y: -1280)), right(id: rightID)]
    }
}

@Suite("Стабилизатор: сценарии на подставном мире", .timeLimit(.hangGuard(minutes: 2)))
struct ScenarioTests {
    @Test("Пробуждение из гибернации: экраны собираются по очереди 12 с, применение — одно, после полного набора и тишины")
    func wakeFromHibernateAppliesOnceAfterFinalReconfig() async throws {
        let h = try Harness(displays: [Fixture.middle(id: 4, origin: .zero)], mainID: 4)
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(1.0)
        // Через секунду появляются две панели с другим разрешением.
        h.world.set([Fixture.left(id: 2, origin: .zero), Fixture.middle(id: 4, origin: CGPoint(x: -1280, y: -800))], main: 2)
        await h.reconfigure(2)
        await h.drive(1.0)
        h.world.set([Fixture.left(id: 2, origin: CGPoint(x: 8, y: -1280)), Fixture.middle(id: 4, origin: CGPoint(x: -2040, y: -1280))], main: nil)
        await h.reconfigure(4)
        await h.drive(9.9)
        #expect(h.world.commitAttempts == 0, "пока набор неполон, применять нечего: нет профиля на два экрана")
        // На 12-й секунде встают встроенный и правая панель (с новым номером), положения — как у системы после пробуждения.
        h.world.set(Fixture.swappedSet(rightID: 22).map { $0.runtimeID == 22 ? $0.movedTo(CGPoint(x: 2056, y: -1200)) : $0 }, main: 1)
        await h.reconfigure(22)
        await h.drive(5.0)
        #expect(h.world.commitAttempts == 0, "после пробуждения тишина не меньше 6 с: на пятой секунде ещё рано")
        await h.drive(8.0)

        #expect(h.world.commits.count == 1)
        let commitAt = try #require(h.world.commitTimes.first)
        #expect(commitAt >= .seconds(12) + .seconds(6), "применено не раньше, чем набор полон и тих 6 с: \(commitAt)")
        #expect(h.origin(of: "TriFold-L") == CGPoint(x: -2048, y: -1280))
        #expect(h.origin(of: "TriFold-M") == CGPoint(x: 0, y: -1280))
        #expect(h.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421))
        #expect(h.world.commits.first?.option == .permanently)

        #expect(h.phases.first == DisplayPhase.unstable(since: Date(timeIntervalSince1970: 1_760_000_000)), "первый колбэк — сразу «неустойчиво»")
        let epoch = try #require(h.lastVerified)
        #expect(epoch.number == 1 && epoch.isComplete)
        #expect(Set(epoch.slots.keys) == ["ноутбук", "левая", "средняя", "правая"])
        #expect(epoch.slots["правая"]?.runtimeID == 22)
        #expect(h.statuses.contains { if case .assembling = $0 { true } else { false } })
        #expect(h.statuses.contains(DisplayLayerStatus.applying))
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 3), "сдвинуты левая, средняя и правая: \(h.statuses.last as Any)")
    }

    @Test("Тихий провал: колбэки молчат, экранов 2 из 4 — к половине набора ничего не применяется")
    func silentGapDoesNotApplyToHalfSet() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(44)
        #expect(h.world.commitAttempts == 0)
        #expect(h.statuses.last == DisplayLayerStatus.assembling(have: 3, want: 4, since: Date(timeIntervalSince1970: 1_760_000_000)))
        #expect(!h.phases.contains { if case .verified = $0 { true } else { false } })
        await h.drive(3)
        #expect(h.statuses.last == DisplayLayerStatus.partial(have: 3, want: 4), "45 с ожидания вышли")
        #expect(h.phases.last == DisplayPhase.degraded(reason: "partial"))
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Левая и средняя поменялись местами: один сдвиг, подтверждение, раскладка как в профиле")
    func swappedTwinsAreCorrected() async throws {
        let h = try Harness(displays: Fixture.swappedSet())
        await h.start()
        await h.reconfigure()
        await h.drive(8)
        #expect(h.world.commits.count == 1)
        #expect(DisplayDiff.compare(snapshot: h.world.current, profile: Fixture.profile()).isEmpty)
        #expect(h.lastVerified?.number == 1)

        let start = try #require(h.log.events.first { $0.kind == "apply.start" })
        #expect(start.fields["moves"] == .int(2))
        guard case .string(let plan)? = start.fields["plan"] else {
            Issue.record("в записи «apply.start» нет поля plan: журнал не говорит, какие экраны сдвинуты")
            return
        }
        #expect(plan.contains("левая (") && plan.contains("средняя (") && plan.contains("→"), "по журналу видно, какие места и куда сдвинуты: \(plan)")
    }

    @Test("Номера DisplayLink 22, 23, 8, 10 меняются, а места опознаются по имени; применять нечего")
    func displayLinkIDsResolveByName() async throws {
        let h = try Harness(displays: Fixture.good(rightID: 22).displays)
        await h.start()
        await h.reconfigure()
        await h.drive(15)
        for id in [UInt32(23), 8, 10] {
            h.world.set(Fixture.good(rightID: id).displays, main: 1)
            await h.reconfigure(id)
            await h.drive(20)
        }
        #expect(h.world.commitAttempts == 0, "раскладка и так верна: ни одного применения")
        let epochs = h.verifiedEpochs
        #expect(epochs.map(\.number) == [1, 2, 3, 4])
        #expect(epochs.map { $0.slots["правая"]?.runtimeID } == [22, 23, 8, 10])
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
    }

    @Test("Правая панель пересоздана во время применения: система отказала по старому номеру — перечитали и применили заново")
    func staleIDIsRetried() async throws {
        let h = try Harness(displays: Fixture.swappedSet())
        h.world.failNextCommits(1)
        await h.start()
        await h.reconfigure()
        await h.drive(15)
        #expect(h.world.commitAttempts == 2)
        #expect(h.world.commits.count == 1)
        #expect(h.lastVerified != nil)
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 2))
    }

    @Test("Автоприменение выключено (режим тени): ничего не меняется, в журнале «что сделали бы», фаза подтверждена")
    func shadowModeChangesNothing() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.reconfigure()
        await h.drive(8)
        #expect(h.world.commitAttempts == 0)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        #expect(h.lastVerified?.isComplete == true)
        #expect(h.log.kinds().contains("apply.shadow"))
        #expect(!h.log.kinds().contains("apply.start"))
    }

    @Test("«Применить сейчас» срабатывает и при выключенном автоприменении")
    func applyNowOverridesShadow() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.reconfigure()
        await h.drive(8)
        #expect(h.world.commitAttempts == 0)
        await h.coordinator.applyNow()
        await h.settle()
        await h.drive(12)
        #expect(h.world.commits.count == 1)
        #expect(DisplayDiff.compare(snapshot: h.world.current, profile: Fixture.profile()).isEmpty)
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 2))
    }

    @Test("Новый тройной монитор владельца при старой раскладке: через 10 с «не запомнено», без «ждём ещё 3» и без записей")
    func ownersNewTripleNoProfileIn10s() async throws {
        let h = try Harness(displays: Fixture.newTriple())
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(9)
        #expect(!h.statuses.contains(.noProfile), "раньше срока незнакомого набора (10 с) «не запомнено» не говорим")
        await h.drive(3)
        #expect(h.statuses.last == DisplayLayerStatus.noProfile, "\(h.statuses.last as Any)")
        #expect(h.phases.last == DisplayPhase.degraded(reason: "unknown_set"))
        let waitedForOldPanels = h.statuses.contains {
            if case .assembling(1, 4, _) = $0 { true } else if case .partial = $0 { true } else { false }
        }
        #expect(!waitedForOldPanels, "прежние панели не ждём: \(h.statuses)")
        #expect(h.world.commitAttempts == 0)
        #expect(!h.phases.contains { if case .verified = $0 { true } else { false } })
    }

    @Test("Набор неизвестен: через 10 с «нет профиля», ничего не применяется")
    func unknownSet() async throws {
        let h = try Harness(displays: [Fixture.television(id: 30)], mainID: 30)
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(12)
        #expect(h.statuses.last == DisplayLayerStatus.noProfile)
        #expect(h.phases.last == DisplayPhase.degraded(reason: "unknown_set"))
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Правая панель пришла через минуту: после «частичного» ожидания применено ровно один раз")
    func lateArrivalAppliesOnce() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(50)
        #expect(h.statuses.contains(DisplayLayerStatus.partial(have: 3, want: 4)))
        h.world.set(Fixture.good().displays.map { $0.evidence.unit == 5 ? $0.movedTo(CGPoint(x: 2056, y: -1200)) : $0 }, main: 1)
        await h.reconfigure(10)
        await h.drive(12)
        #expect(h.world.commits.count == 1)
        #expect(h.lastVerified?.number == 1)
        #expect(h.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421))
    }

    @Test("Правая панель пришла тихо, без колбэка: медленный опрос в «частичном» состоянии её находит")
    func silentLateArrivalIsFoundByPolling() async throws {
        let h = try Harness(displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(50)
        #expect(h.phases.last == DisplayPhase.degraded(reason: "partial"))
        h.world.set(Fixture.good().displays, main: 1)  // колбэка нет
        await h.drive(20)
        #expect(h.lastVerified?.isComplete == true, "раскладка уже верна: подтверждено без применения")
        #expect(h.world.commitAttempts == 0)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
    }

    @Test("macOS возвращает своё после применения: один повтор, затем «система вернула своё», дальше не воюем")
    func macOSOverridesAfterApply() async throws {
        let swapped = Fixture.swappedSet()
        let h = try Harness(displays: swapped)
        h.world.macOSRevertsAfterCommit(to: swapped, times: 10)
        await h.start()
        await h.reconfigure()
        await h.drive(20)
        #expect(h.world.commits.count == 2, "применение и один повтор")
        #expect(h.statuses.last == DisplayLayerStatus.failed(.overriddenByMacOS))
        #expect(h.phases.last == DisplayPhase.degraded(reason: "overridden_by_macos"))
        await h.drive(60)
        #expect(h.world.commits.count == 2, "после отказа больше не применяем без нового колбэка")
    }

    @Test("Сон экранов приостанавливает работу; колбэки во сне игнорируются; после пробуждения набор собирается заново")
    func sleepSuspends() async throws {
        let h = try Harness(displays: Fixture.good().displays)
        await h.start()
        await h.reconfigure()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
        await h.hint(.power(.screensSleep))
        #expect(h.statuses.last == DisplayLayerStatus.suspended)
        await h.reconfigure()
        await h.drive(10)
        #expect(h.statuses.last == DisplayLayerStatus.suspended, "колбэки во сне ничего не запускают")
        await h.hint(.power(.screensWake))
        await h.drive(10)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
        #expect(h.verifiedEpochs.count == 2)
    }

    @Test("Всплески: 9 переподключений за 6 минут — не больше 4 применений на любые 5 минут, потом снова можно")
    func flappingIsCapped() async throws {
        let h = try Harness(displays: Fixture.swappedSet())
        await h.start()
        for burst in 0..<9 {
            h.world.set(Fixture.swappedSet(rightID: UInt32(20 + burst)), main: 1)  // macOS каждый раз ставит по-своему
            await h.reconfigure(UInt32(20 + burst))
            await h.drive(40, step: .milliseconds(500))
        }
        let times = h.world.commitTimes
        #expect(times.count == 5, "четыре в первых пяти минутах и пятое, когда первое вышло из пятиминутки: \(times.count)")
        for index in times.indices {
            let window = times.filter { $0 >= times[index] && $0 < times[index] + .seconds(300) }
            #expect(window.count <= 4, "в пятиминутке с \(times[index]) применений \(window.count)")
        }
        #expect(h.statuses.contains(DisplayLayerStatus.failed(.rateLimited)), "предохранитель сработал")
    }


    @Test("Подходит меньший профиль, но больший ждёт правую панель: до прихода панели ничего не применяется, пришла — применяется большой")
    func smallerProfileWaitsForBigger() async throws {
        let small = Fixture.profile(
            from: DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1),
            name: "Ноутбук и две панели")
        let big = Fixture.profile(name: "Все четыре")
        let h = try Harness(
            displays: [Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280)), Fixture.middle(origin: CGPoint(x: -2040, y: -1280))],
            profiles: [small, big])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(30)
        #expect(h.world.commitAttempts == 0, "меньший профиль применим, но большой ещё ждёт правую панель")
        h.world.set(Fixture.swappedSet(rightID: 22), main: 1)
        await h.reconfigure(22)
        await h.drive(14)
        #expect(h.world.commits.count == 1)
        #expect(h.world.commits.first?.profileID == big.id, "применён большой профиль")
        #expect(h.lastVerified?.slots.count == 4)
    }

    @Test("Правая панель так и не пришла: через 45 с применяется меньший профиль")
    func smallerProfileAppliedAfterTimeout() async throws {
        let small = Fixture.profile(
            from: DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1),
            name: "Ноутбук и две панели")
        let big = Fixture.profile(name: "Все четыре")
        let h = try Harness(
            displays: [Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280)), Fixture.middle(origin: CGPoint(x: -2040, y: -1280))],
            profiles: [small, big])
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(44)
        #expect(h.world.commitAttempts == 0)
        await h.drive(12)
        #expect(h.world.commits.count == 1)
        #expect(h.world.commits.first?.profileID == small.id, "ожидание вышло: применён меньший профиль")
        #expect(h.world.commits.first?.isComplete == true)
    }

    @Test("Журнал координатора не содержит имён приложений: только счётчики и метки")
    func logsContainNoAppNames() async throws {
        let h = try Harness(displays: Fixture.swappedSet())
        await h.start()
        await h.reconfigure()
        await h.drive(8)
        for event in h.log.events {
            #expect(event.kind.hasPrefix("coordinator.") || event.kind.hasPrefix("apply.") || event.kind.hasPrefix("layout."), "\(event.kind)")
            for (key, value) in event.fields {
                if case .string(let text) = value { #expect(!text.contains(".app") && key != "title" && key != "app", "\(key)=\(text)") }
            }
        }
    }
}

@Suite("Стабилизатор: чистые переходы")
struct StabilizerReducerTests {
    private let wall = Date(timeIntervalSince1970: 1_760_000_000)

    private func reduce(_ state: inout StabilizerState, _ event: StabilizerEvent, at seconds: Double) -> [StabilizerEffect] {
        Stabilizer.reduce(&state, event, now: .seconds(seconds), wall: wall)
    }

    @Test("Первый колбэк публикует «неустойчиво» один раз, остальные его не повторяют")
    func unstablePublishedOnce() {
        var state = StabilizerState()
        let first = reduce(&state, .hint(.reconfigure(flags: 1, displayID: 1)), at: 0)
        let second = reduce(&state, .hint(.reconfigure(flags: 1, displayID: 2)), at: 0.5)
        let count = (first + second).filter { if case .publish(.unstable) = $0 { true } else { false } }.count
        #expect(count == 1)
        #expect(first.contains(.probe))
    }

    private func isVerified(_ effect: StabilizerEffect) -> Bool {
        if case .publish(.verified) = effect { return true }
        return false
    }

    /// Через сколько секунд тишины набор признаётся устоявшимся (профиль верен — значит, подтверждается).
    private func secondsUntilVerified(_ start: StabilizerState, at startSeconds: Double) -> Double? {
        var state = start
        _ = reduce(&state, .probed(Fixture.good()), at: startSeconds)  // первый снимок: отсчёт тишины пошёл
        var elapsed = 0.0
        while elapsed <= 60 {
            elapsed += 0.5
            if reduce(&state, .probed(Fixture.good()), at: startSeconds + elapsed).contains(where: isVerified) { return elapsed }
        }
        return nil
    }

    @Test("Помехи сразу после фиксации удлиняют тишину: 3 → 6 → 12 → 30 с и дальше не растёт")
    func quietGrowsWithDisturbances() {
        var needed: [Double?] = []
        for disturbancesBefore in [-1, 0, 1, 2, 3] {
            var state = StabilizerState()
            state.document = LayoutDocument(assignments: Fixture.slots, profiles: [Fixture.profile()])
            state.phase = .watching
            if disturbancesBefore < 0 {
                state.lastVerifiedAt = .seconds(10)  // фиксация давно: помехи нет
            } else {
                state.disturbances = disturbancesBefore
                state.lastDisturbanceAt = .seconds(95)
                state.lastVerifiedAt = .seconds(100)  // колбэк через 2 с после фиксации — помеха
            }
            _ = reduce(&state, .hint(.reconfigure(flags: 1, displayID: 1)), at: 102)
            needed.append(secondsUntilVerified(state, at: 102))
        }
        #expect(needed == [3, 6, 12, 30, 30], "\(needed)")
    }

    @Test("Предохранитель: четвёртое применение за пять минут проходит, пятое — «слишком часто»")
    func rateLimit() {
        var state = StabilizerState()
        state.document = LayoutDocument(assignments: Fixture.slots, profiles: [Fixture.profile()], autoApply: true)
        state.autoApply = true
        for index in 0..<4 { state.applyTimes.append(.seconds(Double(index) * 10)) }
        state.phase = .collecting
        state.collectingSince = .seconds(40)
        state.lastChangeAt = .seconds(40)
        state.lastSignature = DisplaySnapshot(capturedAt: wall, displays: Fixture.swappedSet(), mainID: 1).signature
        let snapshot = DisplaySnapshot(capturedAt: wall, displays: Fixture.swappedSet(), mainID: 1)
        let effects = reduce(&state, .probed(snapshot), at: 50)
        #expect(effects.contains(.status(.failed(.rateLimited))))
        #expect(state.phase == .degraded)
        #expect(!effects.contains { if case .apply = $0 { true } else { false } })
    }
}

@Suite("Второй вход: PANO прячет его сама в цикле применения", .timeLimit(.hangGuard))
struct DuplicateScenarioTests {
    /// Новый тройной после «Спрятать» и «Запомнить»: второй вход — повтор средней, решение «прятать» в файле, набор подтверждён.
    private func remembered(autoApply: Bool) async throws -> Harness {
        let h = try Harness(
            displays: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false), profile: Fixture.newProfile(), autoApply: autoApply,
            assignments: Fixture.newSlots, duplicates: [Fixture.hidePhantom()])
        await h.start()
        await h.drive(8)
        return h
    }

    /// Сон и пробуждение: после него на месте `displays` (по умолчанию macOS забыла повтор — второй вход снова свой экран в (-4152, -2160)).
    private func sleepAndWake(_ h: Harness, to displays: [ObservedDisplay] = Fixture.newTriple()) async {
        await h.hint(.power(.sleep))
        h.world.set(displays)
        await h.hint(.power(.wake))
        await h.drive(15)
    }

    private func phantom(_ h: Harness) -> ObservedDisplay? {
        h.world.current.displays.first { $0.runtimeID == 5 }
    }

    private func lastEvent(_ h: Harness, _ kind: String) -> LogEvent? {
        h.log.events.last { $0.kind == kind }
    }

    @Test("★ После сна macOS снова показала второй вход: «Возвращать после сна» прячет его сама — одна запись, повтор первым, ключ окон тот же")
    func autoRehideAfterWake() async throws {
        let h = try await remembered(autoApply: true)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect && h.world.commitAttempts == 0)
        await sleepAndWake(h)
        #expect(h.world.commits.count == 1)
        let commit = try #require(h.world.commits.first)
        #expect(commit.mirrorSteps == [Fixture.hideStep])
        #expect(!commit.originSteps.contains { $0.runtimeID == 5 } && commit.option == .permanently)
        #expect(phantom(h)?.mirrorOf == 2, "второй вход снова повтор средней")
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 1), "\(h.statuses.last as Any)")
        #expect(h.lastVerified?.fingerprint == Fixture.newProfile().fingerprint, "тот же набор — тот же ключ окон")
        #expect(lastEvent(h, "apply.start")?.fields["hides"] == .int(1))
        #expect(lastEvent(h, "coordinator.verified")?.fields["hides"] == .int(1))
    }

    @Test("Режим тени: «прятать» сообщается как «стоят не так» (1), в журнале — hides 1; «Применить сейчас» прячет")
    func shadowReportsPendingHide() async throws {
        let h = try await remembered(autoApply: false)
        await sleepAndWake(h)
        #expect(h.world.commitAttempts == 0, "режим тени ничего не пишет")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 1), "\(h.statuses.last as Any)")
        let shadow = try #require(lastEvent(h, "apply.shadow"))
        #expect(shadow.fields["hides"] == .int(1) && shadow.fields["entries"] == .int(0))
        #expect(h.lastVerified?.fingerprint == Fixture.newProfile().fingerprint)

        await h.coordinator.applyNow()
        await h.settle()
        await h.drive(12)
        #expect(h.world.commits.map(\.mirrorSteps) == [[Fixture.hideStep]])
        #expect(phantom(h)?.mirrorOf == 2)
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 1))
    }

    @Test("macOS отказала на шаге повтора: положения всё равно возвращаются второй записью; следующий сбор снова пробует спрятать")
    func mirrorErrorStillRestoresPositions() async throws {
        let h = try await remembered(autoApply: true)
        h.world.failMirrorSteps()
        // После сна второй вход виден, а левая и средняя поменялись местами.
        let swapped = [
            Fixture.builtin(), Fixture.newMiddle().movedTo(CGPoint(x: -2872, y: -1440)), Fixture.newLeft().movedTo(CGPoint(x: -312, y: -1440)),
            Fixture.phantom(), Fixture.newRight(),
        ]
        await sleepAndWake(h, to: swapped)
        #expect(h.world.commitAttempts == 2, "повтор отказан, положения — второй транзакцией")
        #expect(h.world.commits.count == 1 && h.world.commits.first?.mirrorSteps.isEmpty == true)
        #expect(h.world.current.displays.first { $0.runtimeID == 3 }?.bounds.origin == CGPoint(x: -2872, y: -1440), "левая на месте")
        #expect(h.world.current.displays.first { $0.runtimeID == 2 }?.bounds.origin == CGPoint(x: -312, y: -1440), "средняя на месте")
        #expect(phantom(h)?.mirrorOf == nil)
        guard case .applied? = h.statuses.last else {
            Issue.record("положения поставлены — «применено»: \(h.statuses.last as Any)")
            return
        }
        #expect(lastEvent(h, "apply.failed")?.fields["step"] == .string("mirror:средняя"))
        let hide = try #require(lastEvent(h, "display.hide"))
        #expect(hide.fields["outcome"] == .string("failed") && hide.fields["auto"] == .bool(true))
        #expect(h.lastVerified?.fingerprint == Fixture.newProfile().fingerprint, "набор и ключ окон те же: окна вернутся")

        // Следующий сон: macOS снова принимает повтор — PANO прячет.
        h.world.failMirrorSteps(false)
        await sleepAndWake(h, to: Fixture.newTriple())
        #expect(phantom(h)?.mirrorOf == 2, "новый сбор — новая попытка")
    }

    @Test("macOS приняла запись повтора и не спрятала: повтора записи нет, это не «macOS вернула своё»; набор подтверждён тем же ключом")
    func ignoredHideIsNotOverride() async throws {
        let h = try await remembered(autoApply: true)
        h.world.ignoreMirrorSteps()
        await sleepAndWake(h)
        #expect(h.world.commits.count == 1, "одна запись, без повтора")
        #expect(!h.statuses.contains(.failed(.overriddenByMacOS)))
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "мониторы на местах: \(h.statuses.last as Any)")
        let hide = try #require(lastEvent(h, "display.hide"))
        #expect(hide.fields["outcome"] == .string("not_applied") && hide.fields["auto"] == .bool(true) && hide.fields["hides"] == .int(1))
        #expect(h.lastVerified?.fingerprint == Fixture.newProfile().fingerprint, "окна вернутся, хотя второй вход виден")
        await h.drive(30)
        #expect(h.world.commits.count == 1, "до следующего сбора не прячем")
    }

    @Test("macOS сохранила повтор после сна: прятать нечего — ни одной записи, в журнале «спрятан 1»")
    func macOSKeptMirrorNothingToDo() async throws {
        let h = try await remembered(autoApply: true)
        await sleepAndWake(h, to: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false))
        #expect(h.world.commitAttempts == 0)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
        #expect(lastEvent(h, "coordinator.verified")?.fields["hides"] == .int(1))
        #expect(h.verifiedEpochs.count == 2)
    }

    @Test("Второй вход снова виден: набор и ключ окон те же, у второго входа своего места нет; без оригинала — уже другой набор")
    func visiblePhantomKeepsWindowKey() async throws {
        let h = try await remembered(autoApply: false)
        let hidden = try #require(h.lastVerified)
        await sleepAndWake(h)
        let visible = try #require(h.lastVerified)
        #expect(visible.number > hidden.number)
        #expect(visible.fingerprint == hidden.fingerprint)
        #expect(Set(visible.slots.keys) == ["ноутбук", "левая", "средняя", "правая"], "\(visible.slots.keys.sorted())")
        let excluded: Set<DisplayKey> = [Fixture.phantom().key]
        #expect(DisplaySetFingerprint.make(for: Fixture.newTriple(), excluding: excluded)
            == DisplaySetFingerprint.make(for: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false)))
        #expect(DisplaySetFingerprint.make(for: Fixture.newTriple()) != hidden.fingerprint, "без решения второй вход — часть набора")
    }

    @Test("После сна DisplayLink поднялся раньше средней: запомненный второй вход — не «замена» недостающей, набор ждут, а не «не запомнено»")
    func rememberedPhantomIsNoReplacement() {
        let early = DisplaySnapshot(capturedAt: Date(), displays: Fixture.newTriple().filter { $0.runtimeID != 2 }, mainID: 1)
        let document = LayoutDocument(assignments: Fixture.newSlots, profiles: [Fixture.newProfile()], duplicates: [Fixture.hidePhantom()])
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: early, document: document) else {
            Issue.record("ждём среднюю: \(ProfileMatcher.match(snapshot: early, document: document))")
            return
        }
        #expect(partial.missing == [Fixture.newMiddle().key])
        var undecided = document
        undecided.duplicates = []
        #expect(ProfileMatcher.match(snapshot: early, document: undecided) == .unknown, "без решения «TriFold-M» через DisplayLink — замена средней")
    }
}
