import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// Раскладки изменились по действию владельца (сохранил, обновил, удалил) — слой оценивает набор заново сразу, не дожидаясь
// нового колбэка от системы. Иначе после удаления окно так и говорило бы «всё на месте».

@Suite("Изменение раскладок: оценка набора заново", .timeLimit(.minutes(1)))
struct DocumentChangeTests {
    @Test("Раскладку набора удалили: слой сразу говорит «раскладка не сохранена», фаза для окон — «не подтверждено»")
    func deletingProfileWhileWatching() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
        let id = try #require(await h.coordinator.store.current().profiles.first?.id)
        try await h.coordinator.store.delete(profile: id)
        await h.coordinator.reloadDocument()
        await h.settle()
        #expect(h.statuses.last == DisplayLayerStatus.noProfile, "\(h.statuses.last as Any)")
        #expect(h.phases.last == DisplayPhase.degraded(reason: "unknown_set"))
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Ту же раскладку сохранили ещё раз: ничего не перезапускается, новой «эпохи» для окон нет")
    func savingSameLayoutDoesNotRestart() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        let epochs = h.verifiedEpochs.count
        try await h.coordinator.store.saveCurrent(snapshot: Fixture.good())
        await h.coordinator.reloadDocument()
        await h.drive(5)
        #expect(h.verifiedEpochs.count == epochs, "подбор профиля не изменился — повторного подтверждения не нужно")
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect)
    }

    @Test("Владелец переставил экраны и сохранил новую раскладку: слой сверяется с ней и говорит «уже верно»")
    func savingChangedLayoutIsVerified() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        let epochs = h.verifiedEpochs.count
        try await h.coordinator.store.saveCurrent(snapshot: h.world.current)
        await h.coordinator.reloadDocument()
        await h.settle()
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
        #expect(h.verifiedEpochs.count == epochs + 1)
        #expect(h.world.commitAttempts == 0, "сохранили то, что стоит, — применять нечего")
    }

    @Test("Раскладку удалили и сохранили заново: набор снова подтверждён")
    func deleteThenSaveAgain() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        let id = try #require(await h.coordinator.store.current().profiles.first?.id)
        try await h.coordinator.store.delete(profile: id)
        await h.coordinator.reloadDocument()
        await h.settle()
        #expect(h.statuses.last == DisplayLayerStatus.noProfile)
        try await h.coordinator.store.saveCurrent(snapshot: Fixture.good())
        await h.coordinator.reloadDocument()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
        #expect(h.lastVerified?.isComplete == true)
    }

    @Test("Набор неполный (правой нет), раскладку для него сохранили: принято сразу, без нового ожидания «недостающего» экрана")
    func savingForIncompleteSetIsImmediate() async throws {
        let displays = [Fixture.builtin(), Fixture.left(), Fixture.middle()]
        let h = try Harness(displays: displays, autoApply: false)
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(50)
        #expect(h.statuses.last == DisplayLayerStatus.partial(have: 3, want: 4), "\(h.statuses.last as Any)")
        try await h.coordinator.store.saveCurrent(snapshot: h.world.current)
        await h.coordinator.reloadDocument()
        await h.settle()
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "\(h.statuses.last as Any)")
        #expect(h.lastVerified?.isComplete == true)
        #expect(h.world.commitAttempts == 0)
    }

    @Test("Крышка закрыта, раскладки для такого набора нет: через 10 с «нет раскладки» (а не вечное ожидание встроенного экрана)")
    func closedLidIsAnUnknownSetNotAnIncompleteOne() async throws {
        let closed = [Fixture.builtin(active: false), Fixture.left(), Fixture.middle(), Fixture.right()]
        let h = try Harness(displays: closed, autoApply: false, mainID: 4)
        await h.start()
        await h.hint(.power(.wake))
        await h.drive(14)
        #expect(h.statuses.last == DisplayLayerStatus.noProfile, "\(h.statuses.last as Any)")
        #expect(!h.statuses.contains { if case .partial = $0 { true } else { false } })
    }

    @Test("Автовосстановление включили, пока экраны стоят не так (режим тени): раскладка применяется сразу, без нового колбэка")
    func turningAutoApplyOnAppliesWhatShadowOnlyReported() async throws {
        let h = try Harness(displays: Fixture.swappedSet(), autoApply: false)
        await h.start()
        await h.drive(8)
        #expect(h.statuses.last == DisplayLayerStatus.shadow(wouldChange: 2))
        #expect(h.world.commitAttempts == 0)
        try await h.coordinator.setAutoApply(true)
        await h.drive(6)
        #expect(h.world.commits.count == 1)
        #expect(h.statuses.last == DisplayLayerStatus.applied(changed: 2), "\(h.statuses.last as Any)")
        #expect(DisplayDiff.compare(snapshot: h.world.current, profile: Fixture.profile()).isEmpty)
    }

    @Test("Автовосстановление включили при верной раскладке: ничего не применяется и нового подтверждения для окон нет")
    func turningAutoApplyOnWhenCorrectDoesNothing() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        let epochs = h.verifiedEpochs.count
        try await h.coordinator.setAutoApply(true)
        await h.drive(6)
        #expect(h.world.commitAttempts == 0)
        #expect(h.verifiedEpochs.count == epochs)
    }

    @Test("Во время проверки записи изменение раскладок запоминается, но слой не вмешивается")
    func documentChangeDuringWriteCheckIsDeferred() async throws {
        let h = try Harness(displays: Fixture.good().displays, autoApply: false)
        await h.start()
        await h.drive(8)
        await h.coordinator.beginCheckPause()
        let id = try #require(await h.coordinator.store.current().profiles.first?.id)
        try await h.coordinator.store.delete(profile: id)
        await h.coordinator.reloadDocument()
        await h.settle()
        #expect(h.statuses.last == DisplayLayerStatus.alreadyCorrect, "пока идёт проверка, статус не меняется")
        #expect(await h.coordinator.currentState.document.profiles.isEmpty, "документ запомнен")
        await h.coordinator.endCheckPause()
        await h.drive(12)
        #expect(h.statuses.last == DisplayLayerStatus.noProfile, "после проверки набор оценивается заново по новому документу")
    }
}
