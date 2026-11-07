import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// «Спрятать» второй вход по нажатию владельца на подставном мире: отказы — до записи; одна транзакция только с повтором, насовсем; итог по
// факту; решение — только при удаче; стабилизатор сразу сверяет набор. Время — ручные часы; ожидания — с потолком настоящего времени
// (`RealTimeCeiling`), чтобы поломка не вешала гейт.

@Suite("«Спрятать» второй вход: по нажатию владельца", .timeLimit(.minutes(1)))
struct HideDuplicateTests {
    private static let wall = Date(timeIntervalSince1970: 1_760_000_000)

    /// Новый тройной до решения: второй вход виден. `profile` — раскладка набора, если она уже есть (без неё — «не запомнено»).
    private func undecided(profile: DisplayProfile? = nil, displays: [ObservedDisplay] = Fixture.newTriple(), schemaVersion: Int = LayoutDocument.currentSchema) async throws -> Harness {
        let h = try Harness(
            displays: displays, profile: profile, autoApply: false, assignments: profile == nil ? Fixture.slots : Fixture.newSlots,
            schemaVersion: schemaVersion)
        await h.start()
        await h.drive(12)
        return h
    }

    private func hide(_ h: Harness) async -> HideReport {
        await h.run("спрятать", fallback: HideReport(outcome: .refused(.stopped))) {
            await h.coordinator.hideDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key)
        }
    }

    /// Отказ обязан прийти сразу, без хода часов.
    private func refusal(_ h: Harness, _ what: String) async -> HideReport {
        await h.answer(what, fallback: HideReport(outcome: .hidden)) {
            await h.coordinator.hideDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key)
        }
    }

    private func decisions(_ h: Harness) -> [DuplicateDecision] {
        LayoutStore.peek(url: h.dir.file("layouts.json"))?.duplicates ?? []
    }

    private func phantom(_ h: Harness) -> ObservedDisplay? {
        h.world.current.displays.first { $0.runtimeID == 5 }
    }

    // MARK: Удача

    @Test("Спрятала: одна постоянная транзакция только с повтором, положения не названы; решение запомнено; набор сверен сразу, без тишины")
    func hidesAndReevaluatesAtOnce() async throws {
        let h = try await undecided(profile: Fixture.newProfile())
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
        let epochBefore = try #require(h.lastVerified)
        let report = await hide(h)
        #expect(report.outcome == .hidden && report.wrote && !report.show, "\(report.outcome)")
        let commit = try #require(h.world.commits.first)
        #expect(h.world.commits.count == 1)
        #expect(commit.mirrorSteps == [Fixture.hideStep] && commit.originSteps.isEmpty && commit.modeSteps.isEmpty)
        #expect(commit.option == .permanently)
        #expect(phantom(h)?.mirrorOf == 2)
        #expect(decisions(h) == [Fixture.hidePhantom()])
        // Сразу после итога (часы не шли): слой уже сверил набор без второго входа и подтвердил его ключом запомненной раскладки.
        let state = await h.coordinator.currentState
        #expect(state.phase == .watching && state.status == .alreadyCorrect, "\(state.phase) \(state.status)")
        let epoch = try #require(h.lastVerified)
        #expect(epoch.number > epochBefore.number && epoch.fingerprint == Fixture.newProfile().fingerprint)
        #expect(await !h.coordinator.isHidingDuplicate)
    }

    @Test("Первый раз, раскладки нового набора ещё нет: спрятала, и слой сразу говорит «не запомнено» — уже без второго входа")
    func hidesBeforeTheSetIsRemembered() async throws {
        let h = try await undecided()
        #expect(h.statuses.last == DisplayLayerStatus.noProfile)
        let report = await hide(h)
        #expect(report.outcome == .hidden, "\(report.outcome)")
        #expect(h.world.commits.first?.mirrorSteps == [MirrorStep(runtimeID: 5, masterID: 2, masterSlot: nil)], "места у новой средней ещё нет")
        let state = await h.coordinator.currentState
        #expect(state.phase == .degraded && state.status == .noProfile)
        #expect(state.snapshot?.active.count == 4, "второй вход больше не на рабочем столе")
    }

    @Test("Уже спрятан (повтор средней, имени у повтора нет): записи нет, только решение")
    func alreadyHiddenOnlyRemembers() async throws {
        let h = try await undecided(displays: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false))
        let report = await hide(h)
        #expect(report.outcome == .alreadyHidden && !report.wrote, "\(report.outcome)")
        #expect(h.world.commitAttempts == 0)
        #expect(decisions(h) == [Fixture.hidePhantom()])
    }

    @Test("«Показать»: повтор снят (шаг без оригинала), второй вход снова свой экран, решение «не прятать»; повтора нет — только решение")
    func showUnmirrorsAndRemembers() async throws {
        let h = try Harness(
            displays: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false), profile: Fixture.newProfile(), autoApply: false,
            assignments: Fixture.newSlots, duplicates: [Fixture.hidePhantom()])
        await h.start()
        await h.drive(8)
        let report = await h.run("показать", fallback: HideReport(outcome: .refused(.stopped))) {
            await h.coordinator.showDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key)
        }
        #expect(report.outcome == .shown && report.show && report.wrote, "\(report.outcome)")
        #expect(h.world.commits.map(\.mirrorSteps) == [[MirrorStep(runtimeID: 5, masterID: nil, masterSlot: "средняя")]])
        #expect(phantom(h)?.mirrorOf == nil && phantom(h)?.isOnDesktop == true)
        #expect(decisions(h) == [Fixture.hidePhantom(false)])
        let again = await h.run("показать ещё раз", fallback: HideReport(outcome: .refused(.stopped))) {
            await h.coordinator.showDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key)
        }
        #expect(again.outcome == .alreadyShown && h.world.commits.count == 1, "\(again.outcome)")
    }

    // MARK: Отказы до записи

    @Test("Каждый отказ — сразу и до записи: остановлен, проверка мониторов, экраны меняются, спят, файл только для чтения, мониторов нет")
    func refusalsBeforeAnyWrite() async throws {
        let h = try await undecided()
        await h.coordinator.beginCheckPause()
        #expect(await refusal(h, "во время проверки").outcome == .refused(.writeCheck))
        await h.coordinator.endCheckPause()
        await h.drive(12)

        await h.reconfigure(2)
        #expect(await refusal(h, "пока набор собирается").outcome == .refused(.settling))
        await h.drive(12)

        await h.hint(.power(.screensSleep))
        #expect(await refusal(h, "во сне").outcome == .refused(.asleep))
        await h.hint(.power(.screensWake))
        await h.drive(12)

        let pending = Task { await h.coordinator.applyNowAndWait() }
        await h.settle()
        #expect(await refusal(h, "пока ждёт «Применить сейчас»").outcome == .refused(.busy))
        _ = await h.finish(pending, "применить сейчас", fallback: .idle)

        await h.coordinator.stop()
        #expect(await refusal(h, "остановлен").outcome == .refused(.stopped))
        #expect(h.world.commitAttempts == 0 && decisions(h).isEmpty, "ничего не записано")

        let future = try await undecided(schemaVersion: LayoutDocument.currentSchema + 1)
        #expect(await refusal(future, "файл только для чтения").outcome == .refused(.readOnly))
        #expect(future.world.commitAttempts == 0)
    }

    @Test("Второго входа или средней нет на рабочем столе, или средних две — «нет на месте», ничего не записано")
    func refusedWhenDisplaysGone() async throws {
        let noMiddle = try await undecided(displays: Fixture.newTriple().filter { $0.runtimeID != 2 })
        #expect(await refusal(noMiddle, "без средней").outcome == .refused(.displaysGone))
        let noPhantom = try await undecided(displays: Fixture.newTriple().filter { $0.runtimeID != 5 })
        #expect(await refusal(noPhantom, "без второго входа").outcome == .refused(.displaysGone))
        let twoMiddles = try await undecided(displays: Fixture.newTriple() + [Fixture.newPanel(id: 9, name: "TriFold-M", serial: 0, unit: 9, origin: CGPoint(x: 4808, y: -1440))])
        #expect(await refusal(twoMiddles, "две средних").outcome == .refused(.displaysGone))
        for h in [noMiddle, noPhantom, twoMiddles] { #expect(h.world.commitAttempts == 0 && decisions(h).isEmpty) }
    }

    // MARK: Неудачи — ничего не запомнено

    @Test("macOS приняла запись, а повтора к сроку нет: «не спрятала», не запомнено; всё — не дольше 20 с")
    func notHiddenByDeadlineNotRemembered() async throws {
        let h = try await undecided()
        h.world.ignoreMirrorSteps()
        let report = await hide(h)
        #expect(report.outcome == .notApplied && report.wrote, "\(report.outcome)")
        #expect(report.elapsedMs >= 15_000 && report.elapsedMs <= 20_000, "\(report.elapsedMs) мс")
        #expect(decisions(h).isEmpty, "не спрятался — не запомнено")
        #expect(await !h.coordinator.isHidingDuplicate)
    }

    @Test("Система отказала на шаге повтора: итог — отказ системы (шаг назван), ничего не запомнено")
    func systemRefusalNotRemembered() async throws {
        let h = try await undecided()
        h.world.failMirrorSteps()
        let report = await hide(h)
        #expect(report.outcome == .failed(.cg(step: "mirror:#5", code: 1001)) && !report.wrote, "\(report.outcome)")
        #expect(decisions(h).isEmpty && phantom(h)?.mirrorOf == nil)
    }

    @Test("Экраны уснули посреди: «уснули», не запомнено; слой узнал о сне")
    func sleepDuringHide() async throws {
        let h = try await undecided()
        h.world.ignoreMirrorSteps()
        let task = Task { await h.coordinator.hideDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key) }
        for _ in 0..<20 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        await h.hint(.power(.screensSleep))
        let report = await h.finish(task, "прятанье во сне", fallback: HideReport(outcome: .refused(.stopped)))
        #expect(report.outcome == .asleep, "\(report.outcome)")
        #expect(decisions(h).isEmpty)
        #expect(await h.coordinator.currentState.phase == .suspended)
    }

    // MARK: Взаимные запреты и журнал

    @Test("Пока прячется второй вход: «Применить сейчас», смена разрешения, проверка мониторов, второе «Спрятать» и «Показать» отказывают сразу")
    func hideBlocksOtherWrites() async throws {
        let h = try await undecided(profile: Fixture.newProfile())
        h.world.delayMirrors(by: .seconds(6))
        let task = Task { await h.coordinator.hideDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key) }
        for _ in 0..<20 where h.world.commits.isEmpty {
            await h.settle()
            await h.clock.advance(by: .milliseconds(250))
        }
        #expect(await h.coordinator.isHidingDuplicate)
        let apply = await h.answer("применить сейчас", fallback: DisplayLayerStatus.idle) { await h.coordinator.applyNowAndWait() }
        #expect(apply == .failed(.precondition(HideRefusal.busyReason)), "\(apply)")
        let mode = await h.answer("смена разрешения", fallback: ModeChangeReport(slot: "правая", outcome: .applied)) {
            await h.coordinator.changeMode(of: "правая", to: "1920x1200")
        }
        #expect(mode.outcome == .refused(.busy), "\(mode.outcome)")
        let check = await h.answer("проверка мониторов", fallback: WriteCheckReport(kind: .nudge("правая", dy: 24), outcome: .works, runtimeIDsChanged: false, elapsedMs: 0)) {
            await h.coordinator.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(1))
        }
        #expect(check.outcome == .failed(.precondition(HideRefusal.busyReason)), "\(check.outcome)")
        #expect(await refusal(h, "второе «Спрятать»").outcome == .refused(.busy))
        let show = await h.answer("«Показать»", fallback: HideReport(outcome: .shown)) {
            await h.coordinator.showDuplicate(Fixture.phantom().key, of: Fixture.newMiddle().key)
        }
        #expect(show.outcome == .refused(.busy))
        let report = await h.finish(task, "спрятать", fallback: HideReport(outcome: .refused(.stopped)))
        #expect(report.outcome == .hidden, "повтор встал через 6 с: \(report.outcome)")
        #expect(h.world.commits.count == 1, "посреди прятанья ничего другого не записано")
    }

    @Test("Журнал: «display.hide» и «display.duplicate» — короткие метки и числа, без имён мониторов и описаний значений Swift")
    func journalLabelsOnly() async throws {
        let h = try await undecided()
        _ = await hide(h)
        _ = await hide(h)  // уже спрятан
        h.world.failMirrorSteps()
        await h.coordinator.stop()
        _ = await refusal(h, "остановлен")
        let hides = h.log.events.filter { $0.kind == "display.hide" }
        #expect(hides.map { $0.fields["outcome"] } == [.string("hidden"), .string("already_hidden"), .string("refused")])
        #expect(hides.allSatisfy { $0.fields["action"] == .string("hide") && $0.fields["auto"] == .bool(false) })
        #expect(hides.last?.fields["refusal"] == .string("stopped"))
        #expect(h.log.events.filter { $0.kind == "display.duplicate" }.map(\.fields) == [["decision": .string("hide")], ["decision": .string("hide")]])
        for event in h.log.events where event.kind == "display.hide" || event.kind == "display.duplicate" {
            for (key, value) in event.fields {
                guard case .string(let text) = value else { continue }
                #expect(!text.contains("TriFold"), "имя монитора в журнале: \(event.kind).\(key) = \(text)")
                #expect(text.range(of: #"[A-Za-z_]+\("#, options: .regularExpression) == nil, "\(event.kind).\(key) = \(text)")
            }
        }
    }
}
