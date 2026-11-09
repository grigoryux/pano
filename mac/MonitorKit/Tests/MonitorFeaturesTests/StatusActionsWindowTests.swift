import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Второй вход монитора и профили прежних мониторов в окне «как человек» (владелец 07.11.2026, вид — 09.11.2026): «TriFold-M подключён
// дважды» — полосой над профилями: «Спрятать» синей кнопкой и «Это другой монитор» тихой ссылкой рядом; профили прежних мониторов —
// предложением в блоке «Профили»: «Взять» и «Не нужно»; в «Настройках» — «Второй вход TriFold-M спрятан · Показать».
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

    @Test("«TriFold-M подключён дважды» — полосой над профилями: «Спрятать» — синей кнопкой, «Это другой монитор» — ссылкой рядом; «Спрятать» доходит до службы один раз")
    func hideFromTheStatus() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let banner = try #require(rig.model.systemBanner)
        #expect(banner.title == "TriFold-M подключён дважды" && banner.subtitle == "Второй вход через DisplayLink — его не видно")
        #expect(banner.tone == .attention, "внимание — оранжевая полоса")
        let restore = try #require(await window.frame("action.restore"))
        #expect(restore.width > 0 && rig.model.systemBanner?.primary != nil, "у полосы своя главная кнопка — «Вернуть» обычная: синяя на странице одна")
        let primary = try #require(await window.frame("banner.primary"))
        let secondary = try #require(await window.frame("banner.secondary"))
        #expect(secondary.minX >= primary.maxX && abs(primary.midY - secondary.midY) < 2, "ссылка — в строке кнопки, справа: \(primary) · \(secondary)")
        let block = try #require(await window.frame("profiles.block"))
        #expect(primary.maxY <= block.minY, "вопрос — полосой над профилями, а не в блоке: \(primary) против \(block)")

        #expect(await window.click("banner.primary"))
        #expect(await eventually { rig.displays.calls.contains(.hideDuplicate(F.middleDuplicate)) })
        await rig.model.waitForActions()
        #expect(calls(rig, .hideDuplicate(F.middleDuplicate)) == 1)
        #expect(calls(rig, .notDuplicate(F.middleDuplicate)) == 0)
        #expect(rig.model.banner?.text == "Спрятала второй вход")
        #expect(await window.gone("banner.secondary"), "решено — вопроса и ссылки больше нет")
        #expect(await window.gone("banner"), "и полосы нет вовсе")
    }

    @Test("«Это другой монитор» — тихая ссылка в полосе: доходит до службы один раз, «Спрятать» при этом не нажимается")
    func notDuplicateFromTheStatus() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("banner.secondary"))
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
        #expect(await window.click("banner.primary"))
        #expect(await eventually { rig.model.activity == .hidingDuplicate })
        let action = try #require(rig.model.systemBanner?.primary)
        #expect(rig.model.callToActionTitle(action) == "Прячу…")
        let secondary = try #require(rig.model.systemBanner?.secondary)
        #expect(rig.model.callToActionTitle(secondary) == "Это другой монитор", "ссылка своё название не меняет: идёт не её действие")
        _ = await window.click("banner.primary")
        _ = await window.click("banner.secondary")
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

    @Test("Карточка второго входа: пока о нём спрашивает полоса над профилями, у карточки кнопок нет — призыв на странице один")
    func cardHasNoButtonsWhileTheStatusAsks() async throws {
        let rig = await duplicateRig()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.presentation.callToAction?.command == .hideDuplicate(F.middleDuplicate))
        #expect(await window.frame("duplicate.note.\(F.middleDuplicate.rawValue)") != nil, "«Окна на нём не видны»")
        #expect(await window.frame("banner.primary") != nil)
        #expect(window.frames.frame("duplicate.hide.\(F.middleDuplicate.rawValue)") == nil)
        #expect(window.frames.frame("duplicate.keep.\(F.middleDuplicate.rawValue)") == nil)
    }

    @Test("Полоса говорит о другом: «Спрятать» на карточке второго входа — обычной кнопкой, доходит до службы один раз; «Это другой монитор» не нажат")
    func cardHideWhenTheStatusShowsSomethingElse() async throws {
        let rig = await duplicateBehindSetupRig()
        let window = stage(rig, size: NSSize(width: 1320, height: 2200))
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

    @Test("Полоса говорит о другом: «Это другой монитор» на карточке второго входа доходит до службы один раз; «Спрятать» не нажата")
    func cardKeepWhenTheStatusShowsSomethingElse() async throws {
        let rig = await duplicateBehindSetupRig()
        let window = stage(rig, size: NSSize(width: 1320, height: 2200))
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

    @Test("Блок «Профили» у новых мониторов (набор подтверждён): «От прежних мониторов остались «Первая» и «Вторая»» — «Взять» переносит один раз, окна не двигаются; потом — свои карточки, а предложения нет")
    func carryOverFromTheBlockWhenConfirmed() async throws {
        let rig = ModelRig(
            display: DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
            windows: WindowLayerState(
                status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false, confirmedSetID: F.newSetID))
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(await window.frame("profiles.offer") != nil, "предложение — в блоке «Профили»")
        #expect(await window.frame("profiles.new") != nil, "рядом — «Новый профиль»")
        #expect(await window.click("profiles.offer.take"))
        #expect(await eventually { !adopts(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adopts(rig) == [.adoptArrangements(F.oldSetID, nil)])
        #expect(!rig.windows.calls.contains(.restoreNow(dryRun: false)), "окна не двигаются")
        #expect(rig.model.banner?.text == "Перенесла профили «Первая» и «Вторая»", "\(rig.model.banner as Any)")
        #expect(await window.gone("profiles.offer"), "взяли — предложения больше нет")
        #expect(rig.model.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(await window.frame("profile.adopted-1") != nil && window.frames.frame("profile.adopted-2") != nil, "свои карточки")
    }

    @Test("Новые мониторы не запомнены: «Взять» в блоке «Профили» — пока переносит, «Переношу…», второе нажатие не доходит; мониторы запоминаются, перенос один раз, решение — навсегда")
    func carryOverFromTheBlock() async throws {
        let rig = ModelRig(display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let prompt = try #require(rig.model.carryOverPrompt)
        #expect(prompt.title == "От прежних мониторов остались «Первая» и «Вторая»")
        #expect(prompt.take == StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: F.oldSetID)))
        #expect(rig.model.systemBanner == nil, "вопроса системы нет — полосы нет; предложение — в блоке")

        #expect(await window.click("profiles.offer.take"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) }, "мониторы ещё не запомнены — сначала они")
        #expect(await eventually { rig.model.activity == .carryingOver })
        #expect(rig.model.callToActionTitle(prompt.take) == "Переношу…")
        _ = await window.click("profiles.offer.take")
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

    @Test("«Не нужно» в блоке «Профили» — настоящим нажатием: предложение уходит и решено навсегда (в настройках), ничего не переносится и не запоминается")
    func declineCarryOverFromTheBlock() async throws {
        let rig = ModelRig(display: F.replacedSetDisplay, windows: F.replacedSetWindowState)
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.carryOverPrompt?.decline == StatusCallToAction(title: "Не нужно", command: .declineCarryOver(F.oldSetID)))
        #expect(await window.click("profiles.offer.decline"))
        #expect(await eventually { rig.model.carryOverSource == nil })
        await rig.model.waitForActions()
        #expect(rig.store.load().carryOverHandled == [F.oldSetID])
        #expect(adopts(rig).isEmpty && !rig.displays.calls.contains(.saveCurrentLayout), "отказ ничего не переносит и не запоминает")
        #expect(await window.gone("profiles.offer"), "предложения больше нет")
        #expect(rig.model.profileStatus == ProfileStatusLine.noProfiles && rig.model.arrangements.isEmpty, "удалённое само не возвращается")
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
