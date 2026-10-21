import Foundation
import Testing
@testable import MonitorFeatures

@Suite("Общее состояние: как слои и право сводятся в одно")
struct StatusDerivationTests {
    let now = MonitorFixtures.referenceNow

    func derive(
        permission: PermissionState = .granted,
        display: DisplayStatus = .idle,
        windows: WindowStatus = .idle,
        autoRestore: Bool = true
    ) -> RestoreStatus {
        RestoreStatus.derive(RestoreInputs(permission: permission, display: display, windows: windows, autoRestore: autoRestore))
    }

    @Test("Спокойно: право есть, слои молчат — «всё на месте», а при выключенном автовосстановлении — «выключено»")
    func calm() {
        #expect(derive() == .idle)
        #expect(derive(autoRestore: false) == .paused)
    }

    @Test("Режим тени: экраны стоят не так, как запомнено — «стоят не так» выше «нужен доступ» и «выключено»; работа и отказы выше него")
    func layoutDiffers() {
        #expect(derive(display: .differs(changes: 2), autoRestore: false) == .layoutDiffers(changes: 2))
        #expect(derive(permission: .notGranted, display: .differs(changes: 1), autoRestore: false) == .layoutDiffers(changes: 1),
                "раскладку можно поправить без права на окна")
        #expect(derive(display: .settling(since: now), autoRestore: false) == .settling, "идущая работа важнее")
        #expect(derive(display: .degraded(reason: "x"), autoRestore: false) == .failed(.displayApplyFailed(reason: "x")))
        #expect(derive(display: .idle, autoRestore: false) == .paused, "разницы нет — по-прежнему «выключено»")
        // Слой выдаёт «стоят не так» только в режиме тени, то есть это его собственная истина. Флаг модели её не прячет: включили
        // переключатель, а слой ещё не принял значение (или не принял вовсе) — окно честно говорит, что экраны стоят не так.
        #expect(derive(display: .differs(changes: 2), autoRestore: true) == .layoutDiffers(changes: 2),
                "флаг модели не прячет «стоят не так»: слой ещё в режиме тени")
        #expect(derive(permission: .notGranted, display: .differs(changes: 1), autoRestore: true) == .layoutDiffers(changes: 1))
        #expect(derive(display: .settling(since: now), autoRestore: true) == .settling, "работа по-прежнему выше «стоят не так»")
        #expect(!RestoreStatus.layoutDiffers(changes: 2).isBusy, "применить можно: кнопки не гасятся")
    }

    @Test("Набор неполный и слой больше не ждёт: «неполный набор» — не «занято»: сохранить для этого набора можно; выше «нужен доступ»")
    func incompleteSet() {
        #expect(derive(display: .incomplete(have: 3, want: 4)) == .incompleteSet(have: 3, want: 4))
        #expect(derive(permission: .notGranted, display: .incomplete(have: 3, want: 4)) == .incompleteSet(have: 3, want: 4))
        #expect(derive(display: .assembling(have: 3, want: 4, since: now)) == .assembling(have: 3, want: 4, since: now), "пока ждём — «ждём»")
        #expect(!RestoreStatus.incompleteSet(have: 3, want: 4).isBusy, "иначе «Сохранить» гасло бы навсегда")
    }

    @Test("Право: не выдано и выдано прежней сборке — «нужен доступ»; «не проверено» не пугает")
    func permission() {
        #expect(derive(permission: .notGranted) == .needsPermission(.notGranted))
        #expect(derive(permission: .grantedToEarlierBuild) == .needsPermission(.grantedToEarlierBuild))
        #expect(derive(permission: .unknown) == .idle, "пока проба не закончилась, предупреждение не вспыхивает")
    }

    @Test("Сбор набора, ожидание и запись раскладки видны, даже если права на окна нет")
    func activityBeatsPermission() {
        let since = now.addingTimeInterval(-7)
        #expect(derive(permission: .notGranted, display: .assembling(have: 3, want: 4, since: since))
            == .assembling(have: 3, want: 4, since: since))
        #expect(derive(permission: .notGranted, display: .settling(since: since)) == .settling)
        #expect(derive(permission: .notGranted, display: .applying(done: 1, total: 2)) == .restoring(done: 1, total: 2))
        #expect(derive(permission: .grantedToEarlierBuild, windows: .restoring(done: 3, total: 9)) == .restoring(done: 3, total: 9))
    }

    @Test("Отказы выше всего: повреждённый файл, слой экранов, слой окон, молчащий Accessibility")
    func failuresWin() {
        #expect(derive(permission: .notGranted, display: .storeCorrupt) == .failed(.storeCorrupt))
        #expect(derive(display: .unavailable(reason: NotConnected.displaysReason), windows: .unavailable(reason: NotConnected.windowsReason))
            == .failed(.displayLayer(reason: NotConnected.displaysReason)), "оба слоя не подключены — одна ошибка, про мониторы")
        #expect(derive(display: .degraded(reason: "macOS вернула своё")) == .failed(.displayApplyFailed(reason: "macOS вернула своё")),
                "не удалось применить — не то же самое, что слой не работает")
        #expect(derive(windows: .unavailable(reason: "нет Accessibility")) == .failed(.windowLayer(reason: "нет Accessibility")))
        #expect(derive(windows: .axUnresponsive) == .failed(.axUnresponsive))
        #expect(derive(display: .assembling(have: 1, want: 4, since: now), windows: .axUnresponsive) == .failed(.axUnresponsive),
                "ошибка важнее ожидания")
    }

    @Test("Окна вернулись не все — «частично», причины сохраняются; все — «вернула»")
    func partialAndApplied() {
        let reasons = [PartialReason(.appNotRunning, 2)]
        #expect(derive(windows: .restored(placed: 7, total: 9, reasons: reasons, at: now))
            == .partial(placed: 7, total: 9, reasons: reasons))
        #expect(derive(windows: .restored(placed: 7, total: 9, reasons: [], at: now))
            == .partial(placed: 7, total: 9, reasons: []), "не все, причин не названо — всё равно частично")
        #expect(derive(windows: .restored(placed: 9, total: 9, reasons: reasons, at: now))
            == .partial(placed: 9, total: 9, reasons: reasons), "причины есть — значит, были пропуски")
        #expect(derive(windows: .restored(placed: 9, total: 9, reasons: [], at: now)) == .applied(at: now))
        #expect(derive(display: .applied(at: now)) == .applied(at: now))
    }

    @Test("Для набора нет раскладки — призыв «Сохранить»; он выше «выключено»")
    func noProfile() {
        #expect(derive(display: .noProfile) == .noProfile)
        #expect(derive(display: .noProfile, autoRestore: false) == .noProfile)
        #expect(derive(permission: .notGranted, display: .noProfile) == .needsPermission(.notGranted), "право — первое, что нужно владельцу")
    }

    @Test("Порядок: работа выше права, право выше итога, итог выше «выключено»")
    func order() {
        let reasons = [PartialReason(.otherSpace, 2)]
        let restored = WindowStatus.restored(placed: 7, total: 9, reasons: reasons, at: now)
        #expect(derive(permission: .notGranted, windows: restored) == .needsPermission(.notGranted))
        #expect(derive(windows: restored, autoRestore: false) == .partial(placed: 7, total: 9, reasons: reasons))
        #expect(derive(display: .applied(at: now), autoRestore: false) == .applied(at: now))
        #expect(derive(display: .applying(done: 1, total: 4), windows: .restoring(done: 2, total: 9)) == .restoring(done: 1, total: 4),
                "сначала экраны, потом окна")
    }

    @Test("Занятость и зависимость от времени: сохранять нельзя, пока экраны в движении; секунды тикают только при сборе набора")
    func flags() {
        #expect(RestoreStatus.settling.isBusy)
        #expect(RestoreStatus.restoring(done: 1, total: 2).isBusy)
        #expect(RestoreStatus.assembling(have: 1, want: 2, since: now).isBusy)
        #expect(!RestoreStatus.idle.isBusy && !RestoreStatus.noProfile.isBusy && !RestoreStatus.applied(at: nil).isBusy)
        #expect(RestoreStatus.assembling(have: 1, want: 2, since: now).isTimeDependent)
        #expect(!RestoreStatus.settling.isTimeDependent && !RestoreStatus.idle.isTimeDependent)
    }
}
