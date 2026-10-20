import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// «Применить сейчас» с ожиданием итога: окно программы просит применить раскладку и должно узнать, чем кончилось.
// Сценарии на подставном мире, время — ручные часы (как в остальных сценариях).

@Suite("«Применить сейчас»: цикл с ожиданием итога", .timeLimit(.minutes(1)))
struct ApplyNowTests {
    /// Просьба и ожидание идут параллельно с ходом ручных часов; когда итог готов, часы останавливаются.
    private func applyAndWait(_ h: Harness, timeout: Duration = .seconds(90)) async -> DisplayLayerStatus {
        let done = Locked(false)
        let task = Task { () -> DisplayLayerStatus in
            let status = await h.coordinator.applyNowAndWait(timeout: timeout)
            done.withLock { $0 = true }
            return status
        }
        for _ in 0..<600 {
            if done.withLock({ $0 }) { break }
            await h.settle()
            await h.clock.advance(by: .milliseconds(500))
        }
        return await task.value
    }

    @Test("Экраны стоят как в профиле: ответ «уже верно», записи нет")
    func alreadyCorrect() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        let status = await applyAndWait(h)
        #expect(status == .alreadyCorrect, "\(status)")
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Экраны переставлены: применено при выключенном автоприменении, ответ говорит, сколько экранов сдвинуто")
    func appliesInShadowMode() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "режим тени: только «сдвинула бы»")
        #expect(h.world.commitAttempts == 0)
        let status = await applyAndWait(h)
        #expect(status == .applied(changed: 2), "\(status)")
        #expect(h.world.commits.count == 1)
        #expect(DisplayDiff.compare(snapshot: h.world.current, profile: Fixture.profile()).isEmpty)
    }

    @Test("Просьба применить не остаётся в силе после цикла: когда раскладка уже верна, а потом macOS сбивает её, режим тени снова тень")
    func forcedFlagDoesNotOutliveCycle() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        let first = await applyAndWait(h)
        #expect(first == .alreadyCorrect, "\(first)")
        // Позже macOS ставит экраны по-своему. Автоприменение выключено: программа лишь записывает «сдвинула бы».
        h.world.set(Fixture.swappedSet(), main: 1)
        await h.reconfigure()
        await h.drive(10)
        #expect(h.world.commitAttempts == 0, "старая просьба «применить сейчас» не должна применять раскладку сама")
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2), "\(h.statuses.last as Any)")
    }

    @Test("Номер экрана устарел на записи: перечитали и применили заново и при выключенном автоприменении (повтор не уходит в тень)")
    func staleIDRetryStaysForced() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        h.world.failNextCommits(1)
        await h.start()
        await h.drive(8)
        let status = await applyAndWait(h)
        #expect(status == .applied(changed: 2), "\(status)")
        #expect(h.world.commitAttempts == 2)
        #expect(h.world.commits.count == 1)
    }

    @Test("Для набора нет профиля: ответ «нет профиля», ничего не записано")
    func noProfile() async throws {
        let h = try Harness(displays: [Fixture.television(id: 30)], mainID: 30)
        await h.start()
        let status = await applyAndWait(h)
        #expect(status == .noProfile, "\(status)")
        #expect(h.world.commitAttempts == 0)
    }

    @Test("macOS вернула своё после повтора: ответ «система вернула своё»")
    func overriddenByMacOS() async throws {
        let swapped = Fixture.swappedSet()
        let h = try Harness(displays: swapped, autoApply: false)
        h.world.macOSRevertsAfterCommit(to: swapped, times: 10)
        await h.start()
        let status = await applyAndWait(h)
        #expect(status == .failed(.overriddenByMacOS), "\(status)")
        #expect(h.world.commits.count == 2, "применение и один повтор")
    }

    @Test("Срок вышел раньше конца цикла: ответ «не дождалась», цикл продолжает идти сам")
    func timesOut() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        let status = await applyAndWait(h, timeout: .seconds(1))
        #expect(status == .failed(.mismatch("не дождалась ответа")), "\(status)")
    }

    @Test("Остановка координатора освобождает ожидающего: он не зависает навсегда")
    func stopReleasesWaiter() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        let task = Task { await h.coordinator.applyNowAndWait() }
        await h.settle()
        await h.coordinator.stop()
        let status = await task.value
        #expect(status == .failed(.precondition("координатор остановлен")), "\(status)")
    }

    @Test("Во время проверки записи просьба отклоняется сразу: стабилизатор в это время замер")
    func refusedDuringWriteCheck() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.coordinator.beginCheckPause()
        let status = await h.coordinator.applyNowAndWait()
        #expect(status == .failed(.precondition("идёт проверка записи")), "\(status)")
    }
}
