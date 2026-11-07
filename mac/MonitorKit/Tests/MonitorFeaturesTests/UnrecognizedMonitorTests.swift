import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Монитор набора подключён, но не узнан (владелец 24.10.2026: «перезапустил комп и нифига у меня всё сбилось опять, на среднем вообще
// разрешение куда то делось»): после перезагрузки TriFold-M по HDMI прислал macOS запасной паспорт без имени, система показала его
// безымянным монитором 1920×1080, а PANO ждала TriFold-M и советовала «Подключите TriFold-M или нажмите «Запомнить»» — хотя он
// подключён, а «Запомнить» отказывало. Теперь — «TriFold-M не узнан» и одно действие руками.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Монитор не узнан", .serialized, .timeLimit(.minutes(1)))
struct UnrecognizedMonitorTests {
    let now = MonitorFixtures.referenceNow
    let middle = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false, unrecognized: true)

    @Test("Ждём и «3 из 4»: «TriFold-M не узнан» и что сделать руками; без кнопки «Запомнить» — запомнился бы чужой монитор")
    func texts() {
        for status in [RestoreStatus.assembling(have: 3, want: 4, since: now.addingTimeInterval(-20)), .incompleteSet(have: 3, want: 4)] {
            for autoRestore in [false, true] {
                let shown = StatusPresenter.present(status, now: now, autoRestore: autoRestore, missing: middle)
                #expect(shown.title == "TriFold-M не узнан", "\(status): \(shown.title)")
                #expect(shown.subtitle == "Выньте и снова вставьте его кабель")
                #expect(shown.compact == "TriFold-M не узнан")
                #expect(shown.callToAction == nil, "\(status)")
                #expect(shown.tone == .attention)
                #expect(shown.glyph == MenuBarGlyph(symbol: MenuBarGlyph.baseSymbol, badge: .text("3/4")), "в строке меню — как у ожидания")
                #expect(!shown.offersUndo)
            }
        }
    }

    @Test("«Не узнан» важнее второго входа и переноса: пока монитор не узнан, ни «Спрятать», ни «Перенести» не предлагаются")
    func unrecognizedStillWins() {
        let duplicate = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)
        let offer = StatusPresenter.CarryOverOffer(setID: MonitorFixtures.oldSetID, names: ["Первая", "Вторая"])
        for status in [RestoreStatus.assembling(have: 3, want: 4, since: now.addingTimeInterval(-20)), .incompleteSet(have: 3, want: 4)] {
            let shown = StatusPresenter.present(status, now: now, missing: middle, duplicate: duplicate, carryOver: offer)
            #expect(shown.title == "TriFold-M не узнан", "\(status): \(shown.title)")
            #expect(shown.callToAction == nil && shown.secondaryAction == nil)
        }
    }

    @Test("Узнан — прежние тексты: «Ждём TriFold-M · 7 с», «Подключено 3 из 4»; в остальных состояниях «не узнан» не говорится")
    func otherStates() {
        let plain = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false)
        let waiting = StatusPresenter.present(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)), now: now, missing: plain)
        #expect(waiting.title == "Ждём TriFold-M · 7 с", "\(waiting.title)")
        let incomplete = StatusPresenter.present(.incompleteSet(have: 3, want: 4), now: now, missing: plain)
        #expect(incomplete.title.hasPrefix("Подключено 3 из 4"), "\(incomplete.title)")
        let others: [RestoreStatus] = [.idle, .paused, .settling, .noProfile, .restoring(done: 0, total: 2), .layoutDiffers(changes: 2), .failed(.storeCorrupt)]
        for status in others {
            #expect(!StatusPresenter.present(status, now: now, missing: middle).title.contains("не узнан"), "\(status)")
        }
    }

    @Test("Кнопки: «Запомнить» и «Вернуть» выключены (слой всё равно отказал бы), подсказка — «Сначала переподключите TriFold-M»")
    func buttonsAndHint() {
        let context = ActionContext(hasLayoutProfile: true, setIsComplete: false, monitorUnrecognized: true)
        let available = ActionAvailability.make(status: .incompleteSet(have: 3, want: 4), context: context)
        #expect(!available.remember && !available.saveLayout && !available.restore)
        #expect(ActionHints.displays(status: .incompleteSet(have: 3, want: 4), context: context, missing: middle)
                == "Сначала переподключите TriFold-M")
        let busy = ActionContext(hasLayoutProfile: true, setIsComplete: false, displayBusy: true, monitorUnrecognized: true)
        #expect(ActionHints.displays(status: .assembling(have: 3, want: 4, since: now), context: busy, missing: middle)
                == "Сначала переподключите TriFold-M", "ждать бесполезно — «Ждём TriFold-M» был бы неправдой")

        let plainContext = ActionContext(hasLayoutProfile: true, setIsComplete: false)
        #expect(ActionAvailability.make(status: .incompleteSet(have: 3, want: 4), context: plainContext).remember,
                "просто не хватает монитора — «Запомнить» можно (запомнить набор без него)")
        let plain = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false)
        #expect(ActionHints.displays(status: .incompleteSet(have: 3, want: 4), context: plainContext, missing: plain)
                == "«Вернуть» заработает, когда подключится TriFold-M")
    }

    @Test("Карточка пропавшего: «средняя · не узнан», а не «ждём» или «не подключён» — он подключён")
    func captions() throws {
        let ghost = try #require(MonitorFixtures.middleNotRecognized().monitor(for: MonitorFixtures.middle))
        #expect(ScreenCard.caption(for: ghost, showsSize: false, unrecognized: true) == "средняя · не узнан")
        #expect(ScreenCard.caption(for: ghost, showsSize: false) == "средняя · ждём")
    }

    @Test("Модель: «не узнан» — только когда безымянный монитор простоял 6 с, и сообщение сменяется само; имя пришло — отсчёт заново")
    func modelWaitsBeforeSaying() async {
        let rig = ModelRig(display: DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false))
        await rig.start()
        rig.displays.monitors = MonitorFixtures.middleNotRecognized()
        await rig.model.reloadCanvas()
        #expect(rig.model.missingScreen == .init(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false),
                "первые секунды имя могло просто ещё не прийти — пока «не хватает», а не «не узнан»")
        #expect(rig.model.presentation.title.hasPrefix("Подключено 3 из 4"), "\(rig.model.presentation.title)")

        await rig.waitForSleepers(1)
        await rig.time.advance(5)
        rig.model.refreshClock()
        #expect(rig.model.missingScreen?.unrecognized == false, "5 с — ещё рано")

        // Секундного тика у «3 из 4» нет: сообщение меняет таймер самой модели.
        await rig.time.advance(1)
        #expect(await eventually { rig.model.presentation.title == "TriFold-M не узнан" }, "\(rig.model.presentation.title)")
        #expect(rig.model.presentation.subtitle == "Выньте и снова вставьте его кабель")
        #expect(rig.model.presentation.callToAction == nil)
        #expect(rig.model.unrecognizedSlot == MonitorFixtures.middle, "плитка и карточка средней говорят «не узнан»")
        #expect(!rig.model.availability.remember && !rig.model.availability.restore)
        #expect(rig.model.layoutHint == "Сначала переподключите TriFold-M")

        // Монитор узнан (имя пришло): набор полный, отсчёт сброшен. Снова безымянный — опять с нуля, хотя часы ушли вперёд.
        rig.displays.monitors = MonitorFixtures.completeSet
        await rig.model.reloadCanvas()
        #expect(rig.model.missingScreen == nil && rig.model.unrecognizedSlot == nil)
        rig.displays.monitors = MonitorFixtures.middleNotRecognized()
        await rig.model.reloadCanvas()
        rig.model.refreshClock()
        #expect(rig.model.missingScreen?.unrecognized == false, "безымянный только что появился снова")
        rig.model.stop()
    }

    @Test("Безымянный монитор без пропавшего из набора (чужой, первый запуск) и пропавший встроенный — не «не узнан»")
    func namelessAlone() async {
        let rig = ModelRig()
        await rig.start()
        var extra = MonitorFixtures.completeSet
        extra.monitors.append(CanvasMonitor(
            slot: SlotID("монитор"), name: "Монитор", bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080), presence: .active,
            link: .direct, nameless: true))
        rig.displays.monitors = extra
        await rig.model.reloadCanvas()
        await rig.waitForSleepers(1)
        await rig.time.advance(6)
        _ = await eventually { rig.model.now >= MonitorFixtures.referenceNow.addingTimeInterval(6) }
        #expect(rig.model.missingScreen == nil, "из набора никто не пропал — некого называть")

        var laptopGone = extra
        laptopGone.monitors[2].presence = .ghost(waitingSince: nil)
        rig.displays.monitors = laptopGone
        await rig.model.reloadCanvas()
        #expect(rig.model.missingScreen?.unrecognized == false, "встроенный экран паспорта по кабелю не получает")
        rig.model.stop()
    }
}
