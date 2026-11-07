import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorDisplays

/// `Result<Void, _>` не `Equatable` из-за `Void`: для проверок в тестах сравниваем сами.
extension Result where Success == Void, Failure == ApplyFailure {
    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.success, .success): true
        case (.failure(let a), .failure(let b)): a == b
        default: false
        }
    }
}

@Suite("Допустимость расстановки экранов")
struct ArrangementTests {
    private func rects(_ displays: [ObservedDisplay]) -> [UInt32: CGRect] {
        Dictionary(uniqueKeysWithValues: displays.map { ($0.runtimeID, $0.bounds) })
    }

    @Test("Расстановка владельца допустима: правая касается ноутбука, средняя — ноутбука и левой")
    func ownersLayoutIsValid() {
        #expect(Arrangement.validate(rects(Fixture.good().displays)) == nil)
    }

    @Test("Зазор между экранами недопустим: система его закроет сама")
    func gapIsInvalid() {
        let bad = [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right(origin: CGPoint(x: 2100, y: -1421))]
        let problem = Arrangement.validate(rects(bad))
        #expect(problem?.contains("нет общего края") == true, "\(problem ?? "nil")")
    }

    @Test("Перекрытие недопустимо")
    func overlapIsInvalid() {
        let bad = [Fixture.builtin(), Fixture.left(origin: CGPoint(x: -100, y: -1280)), Fixture.middle(), Fixture.right()]
        #expect(Arrangement.validate(rects(bad))?.contains("перекрываются") == true)
    }

    @Test("Нужен ровно один экран в (0, 0)")
    func exactlyOneAtOrigin() {
        let shifted = [Fixture.builtin().movedTo(CGPoint(x: 10, y: 0)), Fixture.left(), Fixture.middle()]
        #expect(Arrangement.validate(rects(shifted))?.contains("(0, 0)") == true)
        #expect(Arrangement.validate([:]) == "нет экранов")
    }

    @Test("Касание только углом — не общий край")
    func cornerTouchIsNotConnected() {
        let corner = [Fixture.builtin(), Fixture.middle(origin: CGPoint(x: 2056, y: -1280))]
        #expect(Arrangement.validate(rects(corner)) != nil)
    }
}

extension ObservedDisplay {
    func movedTo(_ origin: CGPoint) -> ObservedDisplay {
        var copy = self
        copy.bounds = CGRect(origin: origin, size: bounds.size)
        return copy
    }
}

@Suite("План применения раскладки")
struct ApplyPlannerTests {
    /// Положения после пробуждения в 15:13: левая на x=8, средняя на x=−2040, правая на y=−1200.
    private func wrongSet(rightID: UInt32 = 10) -> DisplaySnapshot {
        DisplaySnapshot(
            capturedAt: Date(),
            displays: [
                Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280)),
                Fixture.middle(origin: CGPoint(x: -2040, y: -1280)), Fixture.right(id: rightID, origin: CGPoint(x: 2056, y: -1200)),
            ],
            mainID: 1)
    }

    private func plan(_ snapshot: DisplaySnapshot, profile: DisplayProfile? = nil, modes: [UInt32: [ModeSpec]] = [:], partial: Bool = false) -> Result<ApplyPlan, ApplyFailure> {
        ApplyPlanner.plan(
            snapshot: snapshot, profile: profile ?? Fixture.profile(), assignments: Fixture.slots,
            availableModes: modes, allowPartial: partial)
    }

    @Test("Случай 15:13: левая и средняя меняются местами, правая поднимается; ноутбук не двигается; запись постоянная")
    func swappedPanelsAreCorrected() throws {
        let result = try plan(wrongSet()).get()
        let moves = result.originSteps.filter { $0.from != $0.to }
        #expect(moves.map(\.slot) == ["левая", "правая", "средняя"] || Set(moves.compactMap(\.slot)) == ["левая", "средняя", "правая"])
        #expect(result.originSteps.first { $0.slot == "левая" }?.to == CGPoint(x: -2048, y: -1280))
        #expect(result.originSteps.first { $0.slot == "средняя" }?.to == CGPoint(x: 0, y: -1280))
        #expect(result.originSteps.first { $0.slot == "правая" }?.to == CGPoint(x: 2056, y: -1421))
        #expect(result.originSteps.first { $0.slot == "ноутбук" }.map { $0.from == $0.to } == true)
        #expect(result.originSteps.count == 4, "положения названы у ВСЕХ активных экранов")
        #expect(result.modeSteps.isEmpty)
        #expect(result.option == .permanently && result.isComplete && result.changesAnything)
    }

    @Test("Уже как в профиле — менять нечего")
    func nothingToChange() throws {
        let result = try plan(Fixture.good()).get()
        #expect(!result.changesAnything)
        #expect(result.originSteps.allSatisfy { $0.from == $0.to })
    }

    @Test("Другой режим берётся из списка режимов экрана; размер после смены входит в проверку расстановки")
    func modeChange() throws {
        let snapshot = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(mode: Fixture.panelMode(1920, 1200)), Fixture.middle(), Fixture.right()],
            mainID: 1)
        let modes: [UInt32: [ModeSpec]] = [2: [Fixture.panelMode(1920, 1200), Fixture.panelMode(2048, 1280), Fixture.panelMode(2560, 1600)]]
        let result = try plan(snapshot, modes: modes).get()
        #expect(result.modeSteps.count == 1)
        #expect(result.modeSteps.first?.to == Fixture.panelMode(2048, 1280))
        #expect(result.modeSteps.first?.substituted == false)
        #expect(result.option == .permanently)
    }

    @Test("Нужного режима нет вовсе — ошибка, а не подмена чем попало")
    func modeUnavailable() {
        let snapshot = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(mode: Fixture.panelMode(1920, 1200)), Fixture.middle(), Fixture.right()],
            mainID: 1)
        let result = plan(snapshot, modes: [2: [Fixture.panelMode(640, 480)]])
        #expect(result == .failure(.modeUnavailable(slot: "левая", wanted: Fixture.panelMode(2048, 1280))))
    }

    @Test("Близкий режим берётся как замена и снижает запись до сеанса")
    func substitutedModeLowersOption() throws {
        let snapshot = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(mode: Fixture.panelMode(1920, 1200)), Fixture.middle(), Fixture.right()],
            mainID: 1)
        // Есть 1920×1200 и 2560×1600, нужного 2048×1280 нет: ближайший — 1920×1200.
        let result = try plan(snapshot, modes: [2: [Fixture.panelMode(1920, 1200), Fixture.panelMode(2560, 1600)]]).get()
        #expect(result.modeSteps.first?.substituted == true)
        #expect(result.option == .forSession)
        // Левая стала уже на 128 pt: расстановка перестроена, её правый край по-прежнему касается средней.
        #expect(result.originSteps.first { $0.slot == "левая" }?.to == CGPoint(x: -1920, y: -1280))
        #expect(result.originSteps.first { $0.slot == "средняя" }?.to == CGPoint(x: 0, y: -1280))
        #expect(result.originSteps.first { $0.slot == "правая" }?.to == CGPoint(x: 2056, y: -1421))
    }

    @Test("Нет правой панели: без разрешения на частичное применение — отказ, с разрешением — только на сеанс")
    func partialSet() throws {
        let partialSnapshot = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280)), Fixture.middle(origin: CGPoint(x: -2040, y: -1280))],
            mainID: 1)
        guard case .failure(let failure) = plan(partialSnapshot), case .precondition(let text) = failure else {
            Issue.record("ожидался отказ по условию")
            return
        }
        #expect(text.contains("правая"))
        let allowed = try plan(partialSnapshot, partial: true).get()
        #expect(allowed.option == .forSession && !allowed.isComplete)
    }

    @Test("Телевизор на пути переставляется вправо от остальных; запись только на сеанс")
    func extraDisplayIsParked() throws {
        let tv = Fixture.television(id: 30).movedTo(CGPoint(x: 100, y: 0))
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: Fixture.good().displays + [tv], mainID: 1)
        let result = try plan(snapshot).get()
        #expect(result.parkedExtras == [30])
        let parked = try #require(result.originSteps.first { $0.runtimeID == 30 })
        #expect(parked.to == CGPoint(x: 4616, y: -1421), "справа от правой панели, по её верхнему краю")
        #expect(result.option == .forSession)
    }

    @Test("Телевизор, который не мешает, остаётся где стоял")
    func harmlessExtraStays() throws {
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: Fixture.good().displays + [Fixture.television(id: 30)], mainID: 1)
        let result = try plan(snapshot).get()
        #expect(result.parkedExtras.isEmpty)
        #expect(result.originSteps.first { $0.runtimeID == 30 }.map { $0.from == $0.to } == true)
        #expect(!result.changesAnything)
    }

    @Test("Видеоповтор не участник расстановки: план его не двигает и не отодвигает; запись положения повтора мир отверг бы")
    func mirrorNeverMovedOrParked() async throws {
        // Повтор средней стоит там же, где она: в расстановке он «перекрыл» бы её, и план отодвинул бы его как лишний, сломав повтор.
        let mirror = Fixture.phantom(id: 7, mirrorOf: 4).mirroring(Fixture.middle(origin: CGPoint(x: -2040, y: -1280)))
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: wrongSet().displays + [mirror], mainID: 1)
        let result = try plan(snapshot).get()
        #expect(!result.originSteps.contains { $0.runtimeID == mirror.runtimeID }, "у повтора своего положения нет")
        #expect(result.parkedExtras.isEmpty)
        #expect(result.option == .permanently, "повтор не мешает постоянной записи")
        #expect(result.originSteps.count == 4)

        // Подставной мир отвергает любую запись положения повтора: план его не называет — запись проходит, повтор на месте.
        let world = FakeWorld(clock: ManualClock(), displays: snapshot.displays, mainID: 1)
        #expect(await world.commit(result) == .success(()))
        #expect(world.current.displays.first { $0.runtimeID == mirror.runtimeID }?.bounds == mirror.bounds)
        var leaking = result
        leaking.originSteps.append(OriginStep(runtimeID: mirror.runtimeID, slot: nil, from: mirror.bounds.origin, to: CGPoint(x: 4616, y: -1421)))
        #expect(await world.commit(leaking) == .failure(.cg(step: "origin:#7", code: 1001)))
    }

    @Test("Близнецы по номеру блока опознаются с низкой уверенностью: запись только на сеанс")
    func twinsLowerConfidence() throws {
        let key = DisplayKey(Fixture.twin(id: 5, unit: 1, origin: .zero).evidence)
        let assignments = [
            SlotAssignment(slot: "слева", key: key, ordinal: 0),
            SlotAssignment(slot: "справа", key: key, ordinal: 1),
        ]
        let good = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.twin(id: 5, unit: 1, origin: .zero), Fixture.twin(id: 6, unit: 2, origin: CGPoint(x: 2560, y: 0))],
            mainID: 5)
        let layouts = [
            SlotLayout(slot: "слева", key: key, ordinal: 0, origin: .zero, mode: Fixture.panelMode(2560, 1440), isMain: true),
            SlotLayout(slot: "справа", key: key, ordinal: 1, origin: CGPoint(x: 2560, y: 0), mode: Fixture.panelMode(2560, 1440), isMain: false),
        ]
        let profile = DisplayProfile(name: "Пара", fingerprint: DisplaySetFingerprint.make(for: good.displays), layouts: layouts, savedAt: Date())
        // Система поменяла блоки местами: «справа» стоит там, где должна быть «слева».
        let swapped = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.twin(id: 5, unit: 2, origin: .zero), Fixture.twin(id: 6, unit: 1, origin: CGPoint(x: 2560, y: 0))],
            mainID: 5)
        let result = try ApplyPlanner.plan(snapshot: swapped, profile: profile, assignments: assignments).get()
        #expect(result.option == .forSession)
    }
}

/// Подставной API настройки экранов: пишет все вызовы; может отказать на заданном шаге.
private final class FakeConfigAPI: DisplayConfigAPI, @unchecked Sendable {
    let calls = Mutex<[String]>([])
    let failStep: String?
    let canBegin: Bool

    init(failStep: String? = nil, canBegin: Bool = true) {
        self.failStep = failStep
        self.canBegin = canBegin
    }

    func begin() -> (any DisplayConfigTransaction)? {
        guard canBegin else { return nil }
        calls.withLock { $0.append("begin") }
        return Transaction(api: self)
    }

    final class Transaction: DisplayConfigTransaction {
        let api: FakeConfigAPI
        init(api: FakeConfigAPI) { self.api = api }

        func setOrigin(runtimeID: UInt32, x: Int32, y: Int32) -> Int32 {
            api.calls.withLock { $0.append("origin:\(runtimeID):\(x),\(y)") }
            return api.failStep == "origin:\(runtimeID)" ? 1001 : 0
        }

        func setMode(runtimeID: UInt32, mode: ModeSpec) -> Int32 {
            api.calls.withLock { $0.append("mode:\(runtimeID):\(mode.width)x\(mode.height)") }
            return api.failStep == "mode:\(runtimeID)" ? 1002 : 0
        }

        func setMirror(runtimeID: UInt32, of masterID: UInt32?) -> Int32 {
            api.calls.withLock { $0.append("mirror:\(runtimeID):\(masterID.map(String.init) ?? "-")") }
            return api.failStep == "mirror:\(runtimeID)" ? 1004 : 0
        }

        func complete(option: ApplyOption) -> Int32 {
            api.calls.withLock { $0.append("complete:\(option.rawValue)") }
            return api.failStep == "complete" ? 1003 : 0
        }

        func cancel() {
            api.calls.withLock { $0.append("cancel") }
        }
    }
}

@Suite("Применение плана через API настройки экранов (без экрана)")
struct LayoutApplierTests {
    private func samplePlan(option: ApplyOption = .permanently) -> ApplyPlan {
        ApplyPlan(
            profileID: UUID(), fingerprint: "f",
            modeSteps: [ModeStep(runtimeID: 2, slot: "левая", from: Fixture.panelMode(1920, 1200), to: Fixture.panelMode(2048, 1280), substituted: false)],
            originSteps: [
                OriginStep(runtimeID: 1, slot: "ноутбук", from: .zero, to: .zero),
                OriginStep(runtimeID: 2, slot: "левая", from: CGPoint(x: 8, y: -1280), to: CGPoint(x: -2048, y: -1280)),
            ],
            parkedExtras: [], option: option, isComplete: true)
    }

    @Test("Порядок вызовов: начать, режимы, положения у ВСЕХ экранов, зафиксировать")
    func callOrder() async {
        let api = FakeConfigAPI()
        let result = await DisplayLayoutApplier(api: api).commit(samplePlan())
        #expect(result == .success(()))
        #expect(api.calls.withLock { $0 } == ["begin", "mode:2:2048x1280", "origin:1:0,0", "origin:2:-2048,-1280", "complete:permanently"])
    }

    @Test("Ошибка на любом шаге отменяет транзакцию и называет шаг")
    func errorCancels() async {
        let api = FakeConfigAPI(failStep: "origin:2")
        let result = await DisplayLayoutApplier(api: api).commit(samplePlan())
        #expect(result == .failure(.cg(step: "origin:левая", code: 1001)))
        #expect(api.calls.withLock { $0 }.last == "cancel")
        #expect(!api.calls.withLock { $0 }.contains { $0.hasPrefix("complete") })

        let modeFail = FakeConfigAPI(failStep: "mode:2")
        #expect(await DisplayLayoutApplier(api: modeFail).commit(samplePlan()) == .failure(.cg(step: "mode:левая", code: 1002)))
        let completeFail = FakeConfigAPI(failStep: "complete")
        #expect(await DisplayLayoutApplier(api: completeFail).commit(samplePlan()) == .failure(.cg(step: "complete", code: 1003)))
    }

    @Test("Система не дала начать транзакцию — отказ без вызовов")
    func beginRefused() async {
        let api = FakeConfigAPI(canBegin: false)
        #expect(await DisplayLayoutApplier(api: api).commit(samplePlan()) == .failure(.cg(step: "begin", code: -1)))
        #expect(api.calls.withLock { $0 }.isEmpty)
    }

    @Test("Сеансовая запись передаётся как есть")
    func optionPassedThrough() async {
        let api = FakeConfigAPI()
        _ = await DisplayLayoutApplier(api: api).commit(samplePlan(option: .forSession))
        #expect(api.calls.withLock { $0 }.last == "complete:forSession")
    }
}

@Suite("План и запись: второй вход прячется видеоповтором")
struct HidePlanTests {
    private let profile = Fixture.newProfile()
    private let visible = Fixture.newTripleSnapshot()

    private func plan(_ snapshot: DisplaySnapshot, hides: [MirrorStep], partial: Bool = false) throws -> ApplyPlan {
        try ApplyPlanner.plan(snapshot: snapshot, profile: profile, assignments: Fixture.newSlots, allowPartial: partial, hides: hides).get()
    }

    @Test("Второй вход снова виден: план — повтор первым, у второго входа ни положения, ни «парковки»; запись постоянная")
    func hidePlanMirrorFirstNoOrigin() throws {
        let result = try plan(visible, hides: [Fixture.hideStep])
        #expect(result.mirrorSteps == [Fixture.hideStep])
        #expect(!result.originSteps.contains { $0.runtimeID == 5 }, "у второго входа своего положения нет")
        #expect(result.originSteps.count == 4 && result.originSteps.allSatisfy { $0.from == $0.to }, "панели и так на местах")
        #expect(result.parkedExtras.isEmpty && result.option == .permanently && result.changesAnything)
        // Без прятанья второй вход — лишний на пути (касается левой одним углом): его пришлось бы отодвинуть, и запись — только на сеанс.
        let plain = try plan(visible, hides: [])
        #expect(plain.parkedExtras == [5] && plain.option == .forSession && plain.mirrorSteps.isEmpty)
        // Разница: «спрятать» — единственное, что не так.
        let diff = DisplayDiff.compare(snapshot: visible, profile: profile, hides: [Fixture.hideStep])
        #expect(diff.entries.isEmpty && diff.missing.isEmpty && diff.hides == [Fixture.hideStep] && !diff.isEmpty)
        #expect(!diff.extras.contains(5), "второй вход, который прячется, — не «лишний»")
    }

    @Test("Прятать не за кого (оригинала нет на рабочем столе) или второй вход сам экран профиля — шаг отбрасывается, второй вход — обычный лишний")
    func hideDroppedWithoutOriginal() throws {
        let stale = MirrorStep(runtimeID: 5, masterID: 99, masterSlot: "средняя")
        let result = try plan(visible, hides: [stale])
        #expect(result.mirrorSteps.isEmpty)
        #expect(result.parkedExtras == [5], "второй вход назван и отодвинут, как любой чужой монитор на пути")
        #expect(DisplayDiff.compare(snapshot: visible, profile: profile, hides: [stale]).hides.isEmpty, "разница берёт те же шаги")
        let member = MirrorStep(runtimeID: 3, masterID: 2, masterSlot: "средняя")
        #expect(try plan(visible, hides: [member]).mirrorSteps.isEmpty, "экран профиля (левая) не прячется")
        let gone = MirrorStep(runtimeID: 42, masterID: 2, masterSlot: "средняя")
        #expect(try plan(visible, hides: [gone]).mirrorSteps.isEmpty, "второго входа нет на рабочем столе")
    }
}

@Suite("Запись видеоповтора через API настройки экранов (без экрана)")
struct MirrorApplierTests {
    private func samplePlan(mirror: MirrorStep) -> ApplyPlan {
        ApplyPlan(
            profileID: UUID(), fingerprint: "f",
            modeSteps: [ModeStep(runtimeID: 2, slot: "левая", from: Fixture.panelMode(1920, 1200), to: Fixture.panelMode(2048, 1280), substituted: false)],
            originSteps: [
                OriginStep(runtimeID: 1, slot: "ноутбук", from: .zero, to: .zero),
                OriginStep(runtimeID: 2, slot: "левая", from: CGPoint(x: 8, y: -1280), to: CGPoint(x: -2048, y: -1280)),
            ],
            parkedExtras: [], option: .permanently, isComplete: true, mirrorSteps: [mirror])
    }

    @Test("Порядок: начать, повтор, режимы, положения, зафиксировать; снять повтор — тот же шаг без оригинала")
    func orderMirrorModesOriginsComplete() async {
        let api = FakeConfigAPI()
        let result = await DisplayLayoutApplier(api: api).commit(samplePlan(mirror: MirrorStep(runtimeID: 5, masterID: 2, masterSlot: "средняя")))
        #expect(result == .success(()))
        #expect(api.calls.withLock { $0 } == ["begin", "mirror:5:2", "mode:2:2048x1280", "origin:1:0,0", "origin:2:-2048,-1280", "complete:permanently"])
        let unmirror = FakeConfigAPI()
        _ = await DisplayLayoutApplier(api: unmirror).commit(samplePlan(mirror: MirrorStep(runtimeID: 5, masterID: nil, masterSlot: "средняя")))
        #expect(unmirror.calls.withLock { $0 }.dropFirst().first == "mirror:5:-")
    }

    @Test("Отказ на шаге повтора отменяет транзакцию и называет шаг местом оригинала; без места — номером второго входа")
    func mirrorFailureCancelsNamesStep() async {
        let api = FakeConfigAPI(failStep: "mirror:5")
        let result = await DisplayLayoutApplier(api: api).commit(samplePlan(mirror: MirrorStep(runtimeID: 5, masterID: 2, masterSlot: "средняя")))
        #expect(result == .failure(.cg(step: "mirror:средняя", code: 1004)))
        #expect(api.calls.withLock { $0 } == ["begin", "mirror:5:2", "cancel"], "ни режимов, ни положений, ни фиксации")
        let unnamed = await DisplayLayoutApplier(api: FakeConfigAPI(failStep: "mirror:5")).commit(
            samplePlan(mirror: MirrorStep(runtimeID: 5, masterID: 2, masterSlot: nil)))
        #expect(unnamed == .failure(.cg(step: "mirror:#5", code: 1004)))
    }
}
