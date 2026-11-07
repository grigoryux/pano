import CoreGraphics
import Foundation
@testable import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Testing

// Второй вход монитора сквозь мост: что видит окно (пометки на холсте, строка «спрячу» в «Что изменится»), «Спрятать», «Это другой
// монитор», «Показать» и «Запомнить» до и после решения. Подставная только «система» (экраны и видеовыходы Mac).

@Suite("Второй вход сквозь мост: «Спрятать», «Это другой монитор», «Показать» и «Запомнить»", .timeLimit(.minutes(1)))
struct DuplicateAdapterTests {
    private static let wall = Date(timeIntervalSince1970: 1_760_000_000)

    /// Новый тройной: подключения — как у владельца (левая и средняя напрямую, правая и второй вход — DisplayLink).
    private func harness(layoutsFile: String? = nil, displays: [ObservedDisplay] = Screens.newTriple()) async -> BridgeHarness {
        let h = BridgeHarness(displays: displays, layoutsFile: layoutsFile, connections: FakeConnectionProbe(outputs: Screens.newTripleOutputs))
        await h.start()
        await h.drive(12)
        return h
    }

    private func phantom(_ h: BridgeHarness) -> ObservedDisplay? {
        h.world.current.first { $0.runtimeID == 5 }
    }

    /// Запись реестра второго входа (по паспорту: имя у спрятанного может пропасть).
    private func phantomAssignment(_ document: LayoutDocument) -> SlotAssignment? {
        document.assignments.first { $0.key.vendor == 25684 && $0.key.model == 7476 && $0.key.serial == 76 }
    }

    /// Файл после «Спрятать» и «Запомнить» на новом тройном.
    private func rememberedFile() async throws -> String {
        let h = await harness()
        let hidden = await h.call { await h.adapter.hideDuplicate("средняя 2") }
        try #require(hidden == .done(count: 1), "\(hidden)")
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        try #require(saved.kind == .done, "\(saved)")
        return try String(contentsOf: h.dir.file("layouts.json"), encoding: .utf8)
    }

    @Test("До решения: плитка второго входа помечена местом средней, «Запомнить» отказывает «Сначала решите…», файл не тронут")
    func saveRefusedWhileUndecided() async throws {
        let h = await harness()
        #expect(h.last?.status == .noProfile, "\(h.last as Any)")
        let canvas = await h.adapter.currentMonitors()
        let duplicate = try #require(canvas.monitors.first { $0.duplicateOf != nil })
        #expect(duplicate.slot == "средняя 2" && duplicate.duplicateOf == "средняя" && duplicate.isUndecidedDuplicate)
        #expect(duplicate.link == .displayLink && duplicate.presence == .active)
        #expect(canvas.monitors.filter { $0.duplicateOf != nil }.count == 1 && !canvas.monitors.contains { $0.hiddenDuplicate })
        let result = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(result == .refused("Сначала решите про второй вход TriFold-M"), "\(result)")
        #expect(!FileManager.default.fileExists(atPath: h.dir.file("layouts.json").path), "ничего не записано")
        #expect(h.world.commits.isEmpty)
    }

    @Test("«Это другой монитор»: экраны не тронуты, пометки нет, «Запомнить» работает — у второго входа своё место «средняя 2»")
    func notDuplicateThenSave() async throws {
        let h = await harness()
        let result = await h.call { await h.adapter.notDuplicate("средняя 2") }
        #expect(result == .done(), "\(result)")
        #expect(h.world.commits.isEmpty, "экраны не тронуты")
        #expect(await !h.adapter.currentMonitors().monitors.contains { $0.duplicateOf != nil }, "пометки нет")
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done && saved.count == 5, "\(saved)")
        let document = await h.store.current()
        #expect(document.duplicates == [DuplicateDecision(duplicate: Screens.phantom().key, original: Screens.newMiddle().key, hide: false, decidedAt: Self.wall)])
        #expect(phantomAssignment(document)?.slot == "средняя 2", "другой монитор — со своим местом")
    }

    @Test("«Спрятать» — ровно одна запись: только повтор (второй вход → средняя), без положений и режимов, насовсем; решение запомнено")
    func hideIsOneMirrorOnlyPermanentPlan() async throws {
        let h = await harness()
        let result = await h.call { await h.adapter.hideDuplicate("средняя 2") }
        #expect(result == .done(count: 1), "\(result)")
        #expect(h.world.commits.count == 1)
        let plan = try #require(h.world.commits.first)
        #expect(plan.mirrorSteps.map(\.runtimeID) == [5] && plan.mirrorSteps.map(\.masterID) == [2])
        #expect(plan.originSteps.isEmpty && plan.modeSteps.isEmpty && plan.option == .permanently)
        #expect(phantom(h)?.mirrorOf == 2)
        #expect(await h.store.current().duplicates.map(\.hide) == [true])
        #expect(h.last?.status == .noProfile, "сразу сверено: набор без второго входа по-прежнему не запомнен")
    }

    @Test("После «Спрятать»: на холсте четыре монитора с прежними местами, у средней — «спрятан»; «Запомнить» — без второго входа")
    func afterHidePlacesAreShared() async throws {
        // Файл владельца до 07.11.2026: раскладка ноутбука и прежних панелей.
        let first = BridgeHarness()
        await first.start()
        await first.drive(12)
        let old = await first.call { await first.adapter.saveCurrentLayout() }
        try #require(old.kind == .done, "\(old)")
        let h = await harness(layoutsFile: try String(contentsOf: first.dir.file("layouts.json"), encoding: .utf8))
        let hidden = await h.call { await h.adapter.hideDuplicate("средняя 2") }
        #expect(hidden == .done(count: 1), "\(hidden)")
        let canvas = await h.adapter.currentMonitors()
        #expect(Set(canvas.monitors.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"], "\(canvas.monitors.map(\.slot))")
        #expect(canvas.monitors.allSatisfy { $0.presence == .active }, "призраков прежних панелей нет")
        #expect(canvas.monitors.first { $0.slot == "средняя" }?.hiddenDuplicate == true)
        #expect(!canvas.monitors.contains { $0.duplicateOf != nil })
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done && saved.count == 4, "\(saved)")
        let document = await h.store.current()
        #expect(phantomAssignment(document) == nil, "у второго входа места нет")
        #expect(document.profiles.count == 2, "прежняя раскладка осталась")
        #expect(Set(document.profiles.last?.layouts.map(\.slot) ?? []) == ["ноутбук", "левая", "средняя", "правая"])
    }

    @Test("«Спрятать» и «Это другой монитор» у монитора, который не второй вход, — отказ; без чтения подключений второй вход не узнать")
    func hideRefusedForNonSuspect() async throws {
        let h = await harness()
        #expect(await h.call { await h.adapter.hideDuplicate("левая") } == .refused("это не второй вход монитора"))
        #expect(await h.call { await h.adapter.notDuplicate("левая") } == .refused("это не второй вход монитора"))
        #expect(await h.call { await h.adapter.showDuplicate("средняя") } == .refused("у этого монитора нет спрятанного второго входа"))
        #expect(h.world.commits.isEmpty && !FileManager.default.fileExists(atPath: h.dir.file("layouts.json").path))
        let blind = BridgeHarness(displays: Screens.newTriple())
        await blind.start()
        await blind.drive(12)
        let slots = await blind.adapter.currentMonitors().monitors.map(\.slot)
        #expect(!(await blind.adapter.currentMonitors().monitors.contains { $0.duplicateOf != nil }))
        for slot in slots {
            #expect(await blind.call { await blind.adapter.hideDuplicate(slot) }.kind == .refused, "\(slot)")
        }
        #expect(blind.world.commits.isEmpty)
    }

    @Test("macOS снова показала спрятанный второй вход: пометка «запомнено», в «Что изменится» — «спрячу», «Запомнить» не мешает")
    func visibleRememberedDuplicateDoesNotBlockSave() async throws {
        let layouts = try await rememberedFile()
        let h = await harness(layoutsFile: layouts)
        #expect(h.last?.status == .differs(changes: 1), "режим тени: «Вернуть» спрятало бы второй вход: \(h.last as Any)")
        let canvas = await h.adapter.currentMonitors()
        let duplicate = try #require(canvas.monitors.first { $0.duplicateOf != nil })
        #expect(duplicate.duplicateOf == "средняя" && duplicate.duplicateHideRemembered && !duplicate.isUndecidedDuplicate)
        let diff = try #require(await h.adapter.previewDiff())
        #expect(diff.changes == [.init(slot: "средняя", name: "TriFold-M", kind: .hide)], "\(diff.changes)")
        #expect(diff.changes.first?.id == "средняя/hide" && diff.changes.first?.text == "TriFold-M — второй вход: спрячу его")
        #expect(diff.persistence == .permanent, "второй вход — не «лишний монитор на пути»: запись насовсем")
        let before = await h.store.current()
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done && saved.count == 4, "\(saved)")
        let after = await h.store.current()
        #expect(after.profiles.map(\.fingerprint) == before.profiles.map(\.fingerprint), "тот же набор — та же раскладка")
        #expect(phantomAssignment(after) == nil)
        // «Вернуть» прячет.
        let applied = await h.call { await h.adapter.applyNow() }
        #expect(applied.kind == .done, "\(applied)")
        #expect(phantom(h)?.mirrorOf == 2)
    }

    @Test("«Показать» в «Настройках»: повтор снят, решение «не прятать», у средней пометки нет; повторно — отказ «нет спрятанного»")
    func showThroughBridge() async throws {
        let h = await harness()
        _ = await h.call { await h.adapter.hideDuplicate("средняя 2") }
        let shown = await h.call { await h.adapter.showDuplicate("средняя") }
        #expect(shown == .done(count: 1), "\(shown)")
        #expect(phantom(h)?.mirrorOf == nil && phantom(h)?.evidence.name == "TriFold-M")
        #expect(await h.store.current().duplicates.map(\.hide) == [false])
        let canvas = await h.adapter.currentMonitors()
        #expect(!canvas.monitors.contains { $0.hiddenDuplicate } && !canvas.monitors.contains { $0.duplicateOf != nil })
        #expect(await h.call { await h.adapter.showDuplicate("средняя") } == .refused("у этого монитора нет спрятанного второго входа"))
    }

    @Test("Пока прячется второй вход, «Запомнить», «Вернуть», удаление, разрешение, проверка мониторов и второе нажатие отказывают сразу")
    func refusedWhileHiding() async throws {
        let h = await harness()
        h.world.ignoreMirrorSteps()
        let hiding = Task { await h.adapter.hideDuplicate("средняя 2") }
        for _ in 0..<40 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        #expect(await h.coordinator.isHidingDuplicate)
        let busy = ActionResult.refused(DisplayTexts.duplicateBusy)
        #expect(await h.answer { await h.adapter.saveCurrentLayout() } == busy)
        #expect(await h.answer { await h.adapter.applyNow() } == busy)
        #expect(await h.answer { await h.adapter.deleteProfile("x") } == busy)
        #expect(await h.answer { await h.adapter.setMode("x", for: "левая") } == busy)
        #expect(await h.answer { await h.adapter.checkWrite(.swapNeighbors) } == busy)
        #expect(await h.answer { await h.adapter.hideDuplicate("средняя 2") } == busy)
        #expect(await h.answer { await h.adapter.notDuplicate("средняя 2") } == busy)
        #expect(await h.answer { await h.adapter.showDuplicate("средняя") } == busy)
        let result = await h.finish(hiding, fallback: ActionResult.failed("тест не дождался"))
        #expect(result == .failed("macOS не спрятала второй вход — повторите"), "\(result)")
        #expect(await h.store.current().duplicates.isEmpty, "не спрятался — не запомнено")
    }

    @Test("Итоги и отказы словами: без кодов, «слоёв» и «координатора»; отказ системы на повторе — «macOS не спрятала второй вход»")
    func hideTexts() {
        #expect(DisplayTexts.hideResult(HideReport(outcome: .hidden)) == .done(count: 1))
        #expect(DisplayTexts.hideResult(HideReport(outcome: .alreadyHidden)) == .nothingToDo)
        #expect(DisplayTexts.hideResult(HideReport(outcome: .failed(.cg(step: "mirror:средняя", code: 1001)))) == .failed("macOS не спрятала второй вход"))
        #expect(DisplayTexts.hideResult(HideReport(outcome: .failed(.cg(step: "mirror:#5", code: 1001)), show: true)) == .failed("macOS не показала второй вход"))
        #expect(DisplayTexts.hideResult(HideReport(outcome: .notRemembered(.io("диск")))).message == "спрятала, но не запомнила: не удалось записать файл с положением мониторов")
        #expect(DisplayTexts.hideResult(HideReport(outcome: .asleep)) == .failed("мониторы уснули — повторите"))
        #expect(DisplayTexts.hideResult(HideReport(outcome: .refused(.readOnly))) == .refused("файл с положением мониторов записан более новой версией PANO"))
        #expect(DisplayTexts.reason(.precondition(HideRefusal.busyReason)) == DisplayTexts.duplicateBusy)
        #expect(DisplayTexts.reason(.cg(step: "mirror:средняя", code: 1001)) == "macOS не спрятала второй вход")
        let refusals: [HideRefusal] = [.stopped, .writeCheck, .busy, .settling, .asleep, .readOnly, .displaysGone]
        for text in refusals.map(DisplayTexts.hideRefusalText) {
            #expect(!text.contains("слой") && !text.contains("координатор") && !text.contains("профил") && !text.contains("экран"), "\(text)")
        }
    }
}
