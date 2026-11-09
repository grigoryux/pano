import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Второй вход монитора и профили прежних мониторов в окне «как человек» (владелец 07.11.2026, слова — 09.11.2026): «TriFold-M подключён
// дважды» — «Спрятать» синей кнопкой под состоянием и «Это другой монитор» тихой ссылкой рядом; «Новые мониторы · Взять …?» — «Взять» и
// тихое «Не нужно»; в «Расстановках» — «С прежних мониторов» и «Перенести»; в «Настройках» — «Второй вход TriFold-M спрятан · Показать».
// Синяя кнопка на странице одна.
// Нажатия — настоящими событиями мыши в невидимом окне; каждое доходит до службы ровно раз.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Окно: второй вход и перенос — нажатия доходят до службы один раз", .serialized, .timeLimit(.minutes(1)))
struct StatusActionsWindowTests {
    private typealias F = MonitorFixtures

    /// Запуск модели, когда мониторов на холсте не четыре (`ModelRig.start` ждёт ровно четыре).
    private func start(_ rig: ModelRig, monitors count: Int) async {
        rig.model.start()
        await rig.model.bootstrapTask?.value
        _ = await eventually { rig.model.canvas.monitors.count == count && !rig.model.profiles.isEmpty }
    }

    private func duplicateRig() async -> ModelRig {
        let rig = ModelRig()
        rig.displays.monitors = F.duplicateSet
        await start(rig, monitors: 5)
        return rig
    }

    private func calls(_ rig: ModelRig, _ call: FakeDisplayControl.Call) -> Int {
        rig.displays.calls.filter { $0 == call }.count
    }

    private func adopts(_ rig: ModelRig) -> [FakeWindowControl.Call] {
        rig.windows.calls.filter { if case .adoptArrangements = $0 { true } else { false } }
    }

    /// Двигает часы модели шагами ожидания подтверждения набора (200 мс), пока условие не выполнится.
    private func advanceUntil(_ rig: ModelRig, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<60 {
            if condition() { return true }
            await rig.time.advance(milliseconds: 200)
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    // MARK: Второй вход

    @Test("«TriFold-M подключён дважды»: «Спрятать» — синей кнопкой, «Это другой монитор» — ссылкой рядом, «Запомнить» и «Вернуть» не синие; «Спрятать» доходит до службы один раз")
    func hideFromTheStatus() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let presentation = rig.model.presentation
        #expect(presentation.title == "TriFold-M подключён дважды" && presentation.subtitle == "Второй вход через DisplayLink — его не видно")
        let main = HeroButtons.prominent(status: rig.model.status, presentation: presentation)
        #expect(!main.remember && !main.restore, "синяя на странице одна — «Спрятать»")
        let primary = try #require(await window.frame("status.callToAction"))
        let secondary = try #require(await window.frame("status.secondaryAction"))
        #expect(secondary.minX >= primary.maxX && abs(primary.midY - secondary.midY) < 2, "ссылка — в строке кнопки, справа: \(primary) · \(secondary)")
        let remember = try #require(await window.frame("action.remember"))
        #expect(primary.maxX <= remember.minX, "призыв — под состоянием, не у главных кнопок")

        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.displays.calls.contains(.hideDuplicate(F.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 0)
        #expect(rig.model.banner?.text == "Спрятала второй вход")
        #expect(await window.gone("status.secondaryAction"), "решено — вопроса и ссылки больше нет")
    }

    @Test("«Это другой монитор» — тихая ссылка на странице: доходит до службы один раз, «Спрятать» при этом не нажимается")
    func notDuplicateFromTheStatus() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("status.secondaryAction"))
        #expect(await eventually { rig.displays.calls.contains(.notDuplicate(F.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 0)
        #expect(rig.model.banner?.text == "Запомнила: это другой монитор")
        #expect(rig.model.availability.remember, "решено — «Запомнить» снова работает")
    }

    @Test("Пока прячет — на кнопке «Прячу…», повторное нажатие и ссылка до службы не доходят")
    func hidingShowsItsTitle() async throws {
        let rig = await duplicateRig()
        let gate = Gate()
        rig.displays.duplicateGate = gate
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.model.activity == .hidingDuplicate })
        let action = try #require(rig.model.presentation.callToAction)
        #expect(rig.model.callToActionTitle(action) == "Прячу…")
        let secondary = try #require(rig.model.presentation.secondaryAction)
        #expect(rig.model.callToActionTitle(secondary) == "Это другой монитор", "ссылка своё название не меняет: идёт не её действие")
        _ = await window.click("status.callToAction")
        _ = await window.click("status.secondaryAction")
        await window.settle(200)
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 0)
        await gate.open()
        await rig.model.waitForActions()
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 1)
    }

    // MARK: Второй вход на карточке

    /// Второй вход не решён, а строка состояния говорит о другом (DisplayLink Manager выключен — «Запустить DisplayLink Manager»).
    private func duplicateBehindSetupRig() async -> ModelRig {
        let rig = ModelRig()
        var canvas = F.duplicateSet
        canvas.displayLink = F.displayLinkOff
        rig.displays.monitors = canvas
        await start(rig, monitors: 5)
        return rig
    }

    @Test("Карточка второго входа: пока о нём спрашивает строка состояния, у карточки кнопок нет — призыв на странице один")
    func cardHasNoButtonsWhileTheStatusAsks() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.presentation.callToAction?.command == .hideDuplicate(F.middleDuplicate))
        #expect(await window.frame("duplicate.note.\(F.middleDuplicate.rawValue)") != nil, "«Окна на нём не видны»")
        #expect(await window.frame("status.callToAction") != nil)
        #expect(window.frames.frame("duplicate.hide.\(F.middleDuplicate.rawValue)") == nil)
        #expect(window.frames.frame("duplicate.keep.\(F.middleDuplicate.rawValue)") == nil)
    }

    @Test("Строка состояния говорит о другом: «Спрятать» на карточке второго входа — обычной кнопкой, доходит до службы один раз; «Это другой монитор» не нажат")
    func cardHideWhenTheStatusShowsSomethingElse() async throws {
        let rig = await duplicateBehindSetupRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.presentation.callToAction?.command == .startDisplayLink, "\(rig.model.presentation.title)")
        let slot = F.middleDuplicate.rawValue
        let card = try #require(await window.frame("screen.card.\(slot)"))
        let hide = try #require(await window.frame("duplicate.hide.\(slot)"))
        let keep = try #require(await window.frame("duplicate.keep.\(slot)"))
        #expect(card.contains(hide) && card.contains(keep), "кнопки — на карточке второго входа: \(hide) · \(keep) в \(card)")
        #expect(await window.click("duplicate.hide.\(slot)"))
        #expect(await eventually { rig.displays.calls.contains(.hideDuplicate(F.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 0)
        #expect(calls(rig, .startDisplayLink) == 0, "призыв состояния не нажат")
        #expect(rig.model.banner?.text == "Спрятала второй вход")
        #expect(await window.gone("screen.card.\(slot)"), "спрятан — карточки второго входа нет")
    }

    @Test("Строка состояния говорит о другом: «Это другой монитор» на карточке второго входа доходит до службы один раз; «Спрятать» не нажата")
    func cardKeepWhenTheStatusShowsSomethingElse() async throws {
        let rig = await duplicateBehindSetupRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let slot = F.middleDuplicate.rawValue
        #expect(await window.click("duplicate.keep.\(slot)"))
        #expect(await eventually { rig.displays.calls.contains(.notDuplicate(F.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 0)
        #expect(rig.model.banner?.text == "Запомнила: это другой монитор")
        #expect(await window.gone("duplicate.keep.\(slot)"), "решено — кнопок больше нет")
        #expect(await window.frame("brightness.\(slot)") != nil, "теперь это обычный монитор — полная карточка с яркостью")
    }

    @Test("Владелец уже решил прятать, а macOS показала второй вход снова: вопроса нет — у карточки «PANO спрячет его сама» и никаких кнопок")
    func rememberedDuplicateCardHasNoQuestion() async throws {
        let rig = ModelRig()
        var canvas = F.duplicateSet
        canvas.displayLink = F.displayLinkOff
        for index in canvas.monitors.indices where canvas.monitors[index].duplicateOf != nil {
            canvas.monitors[index].duplicateHideRemembered = true
        }
        rig.displays.monitors = canvas
        await start(rig, monitors: 5)
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let slot = F.middleDuplicate.rawValue
        #expect(rig.model.undecidedDuplicate == nil)
        #expect(await window.frame("duplicate.note.\(slot)") != nil)
        #expect(window.frames.frame("duplicate.hide.\(slot)") == nil && window.frames.frame("duplicate.keep.\(slot)") == nil)
    }

    @Test("«Настройки»: спрятанный второй вход — строка «Второй вход TriFold-M спрятан» и «Показать»; нажатие доходит до службы один раз, строка уходит")
    func showFromSettings() async throws {
        let rig = ModelRig()
        rig.displays.monitors = F.replacedSet
        await rig.start()
        #expect(rig.model.hiddenDuplicateOriginals.map(\.slot) == [F.middle])
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(400)
        #expect(await window.click("settings.duplicate.show.средняя"))
        #expect(await eventually { rig.displays.calls.contains(.showDuplicate(F.middle)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .showDuplicate(F.middle)) == 1)
        #expect(rig.model.banner?.text == "Показала второй вход")
        #expect(rig.model.hiddenDuplicateOriginals.isEmpty)
        #expect(await window.gone("settings.duplicate.show.средняя"), "показан — строки больше нет")
    }

    // MARK: Перенос

    @Test("«Расстановки» у новых мониторов: «С прежних мониторов» и «Перенести» — перенос один раз, окна не двигаются; «Новой расстановки» там нет")
    func carryOverFromTheInspector() async throws {
        let rig = ModelRig(
            display: DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
            windows: WindowLayerState(
                status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false, confirmedSetID: F.newSetID))
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        rig.model.selectedPane = .profiles
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(window.frames.frame("arrangements.new") == nil, "пока предлагается перенос, новой расстановки нет (как и «+» в шапке)")
        #expect(await window.click("arrangements.carryOver"))
        #expect(await eventually { !adopts(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adopts(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(!rig.windows.calls.contains(.restoreNow(dryRun: false)), "окна не двигаются")
        #expect(rig.model.banner?.text == "Перенесла профили «Первая» и «Вторая»", "\(rig.model.banner as Any)")
        #expect(await window.gone("arrangements.carryOver"), "перенесли — блока нет, расстановки свои")
        #expect(await window.frame("arrangements.new") != nil)
        #expect(rig.model.arrangements.map(\.name) == ["Первая", "Вторая"])
    }

    @Test("«Новые мониторы · Взять профили «Первая» и «Вторая»?»: «Взять» — единственная синяя; пока переносит — «Переношу…», второе нажатие не доходит; перенос один раз")
    func carryOverFromTheStatus() async throws {
        let rig = ModelRig(display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let presentation = rig.model.presentation
        #expect(presentation.title == "Новые мониторы")
        #expect(presentation.subtitle == "Взять профили «Первая» и «Вторая»?")
        #expect(presentation.callToAction == StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: F.oldSetID)))
        let main = HeroButtons.prominent(status: rig.model.status, presentation: presentation)
        #expect(!main.remember && !main.restore, "«Запомнить» не синяя: синяя — «Взять»")

        #expect(await window.click("status.callToAction"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) }, "мониторы ещё не запомнены — сначала они")
        #expect(await eventually { rig.model.activity == .carryingOver })
        let action = try #require(rig.model.presentation.callToAction)
        #expect(rig.model.callToActionTitle(action) == "Переношу…")
        _ = await window.click("status.callToAction")
        // Так отвечают настоящие слои, когда мониторы запомнены: положение есть, слой окон подтвердил новый набор.
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        rig.windows.emit(WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false, confirmedSetID: F.newSetID))
        #expect(await advanceUntil(rig) { !adopts(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adopts(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(calls(rig, .saveCurrentLayout) == 1, "второе нажатие ничего не запустило")
        #expect(rig.model.banner?.text == "Перенесла профили «Первая» и «Вторая»", "\(rig.model.banner as Any)")
        #expect(rig.store.load().carryOverHandled == [F.oldSetID], "взяли — предложение решено навсегда")
    }

    @Test("«Не нужно» под «Новые мониторы» — настоящим нажатием: предложение уходит и решено навсегда (в настройках), ничего не переносится и не запоминается")
    func declineCarryOverFromTheStatus() async throws {
        let rig = ModelRig(display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.presentation.secondaryAction == StatusCallToAction(title: "Не нужно", command: .declineCarryOver(F.oldSetID)))
        #expect(await window.click("status.secondaryAction"))
        #expect(await eventually { rig.model.carryOverSource == nil })
        await rig.model.waitForActions()
        #expect(rig.store.load().carryOverHandled == [F.oldSetID])
        #expect(adopts(rig).isEmpty && !rig.displays.calls.contains(.saveCurrentLayout), "отказ ничего не переносит и не запоминает")
        #expect(rig.model.presentation.title == "Мониторы ещё не запомнены", "\(rig.model.presentation.title)")
    }

    // MARK: Одна синяя кнопка

    @Test("Синяя на странице одна: у состояния свой призыв — «Запомнить» и «Вернуть» обычные; иначе синяя — главная по состоянию")
    func oneProminentButton() {
        let now = F.referenceNow
        func main(_ status: RestoreStatus, _ presentation: StatusPresentation) -> (Bool, Bool) {
            let result = HeroButtons.prominent(status: status, presentation: presentation)
            return (result.remember, result.restore)
        }
        let noProfile = StatusPresenter.present(.noProfile, now: now)
        #expect(main(.noProfile, noProfile) == (true, false), "«Запомнить» — призыв самой кнопки, синяя она")
        let setup = StatusPresenter.present(.noProfile, now: now, setup: .notInstalled)
        #expect(setup.callToAction?.command == .installDisplayLink)
        #expect(main(.noProfile, setup) == (false, false), "«Установить» синяя — «Запомнить» обычная (прежде было две синих)")
        let carry = StatusPresenter.present(.noProfile, now: now, carryOver: .init(setID: "old", names: ["Первая"]))
        #expect(main(.noProfile, carry) == (false, false))
        let duplicate = StatusPresenter.present(.layoutDiffers(changes: 2), now: now, duplicate: .init(name: "TriFold-M", slot: F.middleDuplicate))
        #expect(main(.layoutDiffers(changes: 2), duplicate) == (false, false), "«Спрятать» синяя — «Вернуть» обычная")
        let differs = StatusPresenter.present(.layoutDiffers(changes: 2), now: now)
        #expect(main(.layoutDiffers(changes: 2), differs) == (false, true), "«Вернуть» — призыв самой кнопки")
        let permission = StatusPresenter.present(.needsPermission(.notGranted), now: now)
        #expect(main(.needsPermission(.notGranted), permission) == (false, false))
        #expect(main(.idle, StatusPresenter.present(.idle, now: now)) == (false, false))
    }
}
