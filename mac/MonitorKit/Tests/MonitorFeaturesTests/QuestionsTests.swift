import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Вопросы «Начать проверку записи?» и «Удалить профиль?» (экраны на ~25 секунд уходят с места / профиль стирается):
//   • «да» раньше 0,7 с после появления вопроса молча игнорируется, вопрос остаётся (быстрый двойной щелчок по той же точке);
//   • вопрос снимается при смене панели, закрытии окна и когда действие стало недоступным;
//   • кнопка подтверждения гаснет, если действие недоступно или идёт другое.
// Время — ручные часы модели (`TimeSource`), поэтому «0,3 с» и «0,8 с» в тестах точные.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Вопросы «Начать?» и «Удалить профиль?»: защита от двойного щелчка, сброс при уходе и при недоступности", .timeLimit(.minutes(1)))
struct QuestionTests {
    func checkWriteCalls(_ rig: ModelRig) -> [FakeDisplayControl.Call] {
        rig.displays.calls.filter { if case .checkWrite = $0 { true } else { false } }
    }

    func deleteCalls(_ rig: ModelRig) -> [FakeDisplayControl.Call] {
        rig.displays.calls.filter { if case .deleteProfile = $0 { true } else { false } }
    }

    func settling(_ rig: ModelRig) -> DisplayLayerState {
        DisplayLayerState(status: .settling(since: rig.time.now), hasProfile: true, setIsComplete: true)
    }

    // MARK: Защита по времени

    @Test("Проверка записи: «Начать» через 0,3 с после вопроса молча игнорируется (вопрос остаётся), через 0,8 с — запускает")
    func writeCheckAnswerDelay() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestWriteCheck(.swapNeighbors)
        await rig.time.advance(milliseconds: 300)
        rig.model.confirmWriteCheckTapped()  // как нажатие кнопки
        await rig.model.waitForActions()
        #expect(rig.model.pendingWriteCheck == .swapNeighbors, "вопрос остался: ответа не было")
        #expect(checkWriteCalls(rig).isEmpty, "экраны не тронуты")
        #expect(rig.model.activity == nil && rig.model.banner == nil, "молча: ни «идёт проверка», ни сообщения")

        await rig.time.advance(milliseconds: 500)  // всего 0,8 с
        rig.model.confirmWriteCheckTapped()
        await rig.model.waitForActions()
        #expect(checkWriteCalls(rig) == [.checkWrite(.swapNeighbors)], "через 0,8 с «Начать» срабатывает ровно один раз")
        #expect(rig.model.pendingWriteCheck == nil)
        rig.model.stop()
    }

    @Test("Удаление профиля: «Удалить» через 0,3 с после вопроса молча игнорируется (вопрос остаётся), через 0,8 с — стирает")
    func deletionAnswerDelay() async {
        let rig = ModelRig()
        await rig.start()
        let target = rig.model.profiles[1].id
        rig.model.requestDeletion(of: target)
        await rig.time.advance(milliseconds: 300)
        rig.model.confirmDeletionTapped()
        await rig.model.waitForActions()
        #expect(rig.model.pendingDeletion == target, "вопрос остался: ответа не было")
        #expect(deleteCalls(rig).isEmpty && rig.windows.calls.isEmpty, "ничего не стёрто")
        #expect(rig.model.activity == nil && rig.model.banner == nil, "молча")
        #expect(rig.model.profiles.count == 3)

        await rig.time.advance(milliseconds: 500)
        rig.model.confirmDeletionTapped()
        await rig.model.waitForActions()
        #expect(deleteCalls(rig) == [.deleteProfile(target)])
        #expect(rig.windows.calls.contains(.deleteWindows(target)))
        #expect(rig.model.pendingDeletion == nil && rig.model.profiles.count == 2)
        rig.model.stop()
    }

    @Test("Отсчёт идёт от появления именно этого вопроса: отменили и спросили заново — снова 0,7 с")
    func delayRestartsWithNewQuestion() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestWriteCheck(.swapNeighbors)
        await rig.time.advance(1)
        rig.model.cancelWriteCheck()
        rig.model.requestWriteCheck(.nudgeRightmost)  // новый вопрос только что появился
        await rig.model.confirmWriteCheck()
        #expect(checkWriteCalls(rig).isEmpty, "прежний вопрос был давно, но этот — только что")
        #expect(rig.model.pendingWriteCheck == .nudgeRightmost)
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmWriteCheck()
        #expect(checkWriteCalls(rig) == [.checkWrite(.nudgeRightmost)])
        rig.model.stop()
    }

    @Test("Ровно подряд два нажатия «Начать» (вопрос давно, а проверка уже идёт) вторую проверку не запускают")
    func secondConfirmDuringCheckDoesNothing() async {
        let rig = ModelRig()
        await rig.start()
        let gate = Gate()
        rig.displays.checkGate = gate
        rig.model.requestWriteCheck(.swapNeighbors)
        await rig.time.advance(milliseconds: 800)
        rig.model.confirmWriteCheckTapped()
        #expect(await eventually { rig.model.activity == .checkingWrite })
        rig.model.confirmWriteCheckTapped()
        for _ in 0..<30 { await Task.yield() }
        await gate.open()
        await rig.model.waitForActions()
        #expect(checkWriteCalls(rig).count == 1)
        rig.model.stop()
    }

    // MARK: Сброс вопросов

    @Test("Закрыли «Настройки» — оба вопроса сняты: открыв их снова, владелец не находит «Начать» и «Забыть», ждущие с прошлого раза; поле имени на карточке профиля (страница на месте) остаётся, меню «···» закрывается")
    func paneChangeDropsQuestions() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.selectedPane = .settings
        rig.model.requestWriteCheck(.swapNeighbors)
        rig.model.requestDeletion(of: rig.model.profiles[1].id)
        #expect(rig.model.pendingWriteCheck != nil && rig.model.pendingDeletion != nil)
        rig.model.selectedPane = .now
        #expect(rig.model.pendingWriteCheck == nil && rig.model.pendingDeletion == nil)

        rig.model.beginRename("arr-edit")
        rig.model.selectedPane = .settings
        #expect(rig.model.renamingArrangement == "arr-edit", "страница не сменилась — поле имени на карточке остаётся")
        rig.model.cancelRename()
        rig.model.toggleProfileMenu("arr-edit")
        #expect(rig.model.profileMenu == "arr-edit")
        rig.model.selectedPane = .now
        #expect(rig.model.profileMenu == nil, "нажатие ушло мимо меню — меню закрыто")
        rig.model.stop()
    }

    @Test("Закрытие окна снимает вопросы: при следующем открытии их нет")
    func closingWindowDropsQuestions() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.windowAppeared()
        rig.model.requestWriteCheck(.nudgeRightmost)
        rig.model.requestDeletion(of: rig.model.profiles[0].id)
        rig.model.windowDisappeared()
        #expect(rig.model.pendingWriteCheck == nil && rig.model.pendingDeletion == nil)
        rig.model.windowAppeared()
        #expect(rig.model.pendingWriteCheck == nil && rig.model.pendingDeletion == nil)
        rig.model.stop()
    }

    @Test("Проверка записи стала недоступной (экраны снова меняются) — вопрос снимается сам, а не висит с мёртвой «Начать»")
    func unavailableDropsWriteCheckQuestion() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestWriteCheck(.swapNeighbors)
        #expect(rig.model.canConfirmWriteCheck)
        rig.displays.emit(settling(rig))
        #expect(await eventually { rig.model.pendingWriteCheck == nil })
        #expect(!rig.model.canConfirmWriteCheck)

        // слой экранов совсем отказал — то же
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.availability.writeCheck })
        rig.model.requestWriteCheck(.nudgeRightmost)
        rig.displays.emit(.unavailable(NotConnected.displaysReason))
        #expect(await eventually { rig.model.pendingWriteCheck == nil })
        rig.model.stop()
    }

    @Test("Удаление стало недоступным (экраны в движении) — вопрос «Удалить профиль?» снимается")
    func unavailableDropsDeletionQuestion() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.requestDeletion(of: rig.model.profiles[1].id)
        #expect(rig.model.canConfirmDeletion)
        rig.displays.emit(DisplayLayerState(status: .assembling(have: 3, want: 4, since: rig.time.now), hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.model.pendingDeletion == nil })
        #expect(!rig.model.canConfirmDeletion)
        rig.model.stop()
    }

    @Test("Пока экраны в движении, удаление профиля и проверка записи вопросов не задают")
    func noQuestionsWhileDisplaysBusy() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.emit(settling(rig))
        #expect(await eventually { rig.model.displayState.status == .settling(since: rig.time.now) })
        rig.model.requestDeletion(of: rig.model.profiles[1].id)
        rig.model.requestWriteCheck(.swapNeighbors)
        #expect(rig.model.pendingDeletion == nil && rig.model.pendingWriteCheck == nil)
        rig.model.stop()
    }

    // MARK: Кнопка подтверждения

    @Test("Пока идёт другое действие, «Начать» и «Удалить» не нажимаются (кнопки гаснут), вопросы остаются и оживают после действия")
    func confirmButtonsDimWhileAnotherActionRuns() async {
        let rig = ModelRig()
        await rig.start()
        let gate = Gate()
        rig.displays.applyGate = gate
        rig.model.requestWriteCheck(.swapNeighbors)
        rig.model.requestDeletion(of: rig.model.profiles[1].id)
        await rig.time.advance(milliseconds: 800)
        #expect(rig.model.canConfirmWriteCheck && rig.model.canConfirmDeletion, "вопрос давний, ничего не идёт: ответить можно")

        rig.model.perform(.applyLayout)
        #expect(await eventually { rig.model.activity == .applyingLayout })
        #expect(!rig.model.canConfirmWriteCheck && !rig.model.canConfirmDeletion, "идёт другое действие: кнопки гаснут")
        rig.model.confirmWriteCheckTapped()
        rig.model.confirmDeletionTapped()
        for _ in 0..<30 { await Task.yield() }
        #expect(checkWriteCalls(rig).isEmpty && deleteCalls(rig).isEmpty, "нажатия во время действия ничего не запустили")
        #expect(rig.model.pendingWriteCheck != nil && rig.model.pendingDeletion != nil, "вопросы остались")

        await gate.open()
        await rig.model.waitForActions()
        #expect(rig.model.canConfirmWriteCheck && rig.model.canConfirmDeletion, "действие кончилось — кнопки ожили")
        rig.model.stop()
    }

    @Test("Подтверждение недоступного действия вопрос снимает, а не оставляет «мёртвым»: ни экраны, ни профили не тронуты")
    func confirmWhenUnavailableDropsQuestion() async {
        let rig = ModelRig(display: .unavailable(NotConnected.displaysReason))
        await rig.start()
        rig.model.pendingWriteCheck = .swapNeighbors
        rig.model.pendingDeletion = rig.model.profiles[0].id
        await rig.time.advance(milliseconds: 800)
        await rig.model.confirmWriteCheck()
        await rig.model.confirmDeletion()
        #expect(rig.model.pendingWriteCheck == nil && rig.model.pendingDeletion == nil)
        #expect(checkWriteCalls(rig).isEmpty && deleteCalls(rig).isEmpty)
        #expect(rig.windows.calls.isEmpty)
        rig.model.stop()
    }
}
