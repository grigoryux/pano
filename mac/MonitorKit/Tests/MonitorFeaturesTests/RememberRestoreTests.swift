import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// «Запомнить» и «Вернуть» — два главных действия вместо двух пар кнопок: раскладка экранов и окна идут одним нажатием, итог — одним
// сообщением. Окна привязаны к подтверждённому набору экранов, поэтому между шагами модель ждёт, пока слой экранов успокоится.

@MainActor
@Suite("«Запомнить» и «Вернуть»: раскладка и окна одним нажатием", .timeLimit(.minutes(1)))
struct RememberRestoreTests {
    // MARK: Запомнить

    @Test("«Запомнить»: сначала раскладка экранов, затем окна (закрепляются), одно сообщение «Расстановка «Работа» запомнена · 4 экрана · 9 окон»")
    func rememberSavesLayoutThenWindows() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.windows.calls == [.saveWindows(pinned: true)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» запомнена · 4 экрана · 9 окон", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)
        #expect(rig.model.lastAction?.text == "Расстановка «Работа» запомнена · 4 экрана · 9 окон", "в меню — то же сообщение")
        #expect(rig.model.activity == nil)
        rig.model.stop()
    }

    @Test("Права на окна нет: экраны запоминаются, окна не трогаются, сообщение говорит прямо «нужен доступ»")
    func rememberWithoutPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.windows.calls.isEmpty, "без права слой окон не зовём")
        #expect(rig.model.banner?.text == "Экраны запомнены · 4 экрана · окна не записаны: нужен доступ", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Раскладку сохранить нельзя (имя экрана ещё не пришло): окна не пишутся, сообщение — отказ слоя экранов")
    func rememberRefusedByLayout() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.saveResult = .refused("имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите")
        await rig.model.run(.remember)
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.tone == .attention)
        #expect(rig.model.banner?.text.contains("Имя одного из экранов") == true, "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("Экраны запомнены, а окна нет (нет окон для записи): сообщение называет оба итога, цвет внимания")
    func rememberWindowsRefused() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.saveResult = .refused("нет окон, которые можно записать: откройте нужные программы и расставьте их")
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Экраны запомнены · 4 экрана, а окна нет: нет окон, которые можно записать: откройте нужные программы и расставьте их",
                "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Слой экранов ещё в движении: окна пишутся только когда он успокоился, а не по «экраны ещё не подтверждены»")
    func rememberWaitsForCalm() async {
        let rig = ModelRig()
        await rig.start()
        rig.displays.emit(DisplayLayerState(status: .settling(since: rig.time.now), hasProfile: true, setIsComplete: true))
        _ = await eventually { rig.model.displayState.status.isBusy }
        // «Запомнить» при занятом слое экранов недоступно: проверяем сам ход действия, как после сохранения раскладки.
        let task = Task { @MainActor in await rig.model.remember() }
        await rig.waitForSleepers()
        #expect(rig.windows.calls.isEmpty, "пока экраны меняются, окна не пишутся")
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        _ = await eventually { !rig.model.displayState.status.isBusy }
        await rig.time.advance(1)  // будим ожидающего: он видит, что слой успокоился
        await task.value
        #expect(rig.windows.calls == [.saveWindows(pinned: true)])
        rig.model.stop()
    }

    // MARK: Вернуть

    @Test("«Вернуть»: сначала раскладка экранов, затем окна; одно сообщение «Расстановка возвращена: …»")
    func restoreAppliesLayoutThenWindows() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        await rig.model.run(.restore)
        #expect(rig.displays.calls.contains(.applyNow))
        #expect(rig.windows.calls == [.restoreNow(dryRun: false)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» возвращена: экраны сдвинуты (2); окна возвращены (9)", "у набора две расстановки — итог называет выбранную: \(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)
        rig.model.stop()
    }

    @Test("Экраны уже стоят верно (слой говорит «всё на месте»): раскладку не трогаем и не ждём, возвращаются только окна")
    func restoreOnlyWindows() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        await rig.model.run(.restore)
        #expect(!rig.displays.calls.contains(.applyNow), "раскладка верна — полный цикл с паузой на тишину не нужен")
        #expect(rig.windows.calls == [.restoreNow(dryRun: false)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» возвращена: окна возвращены (3)", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("Всё уже на месте: ни экраны, ни окна не сдвигаются — «Окна уже на местах»")
    func restoreNothingToDo() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0)
        await rig.model.run(.restore)
        #expect(rig.model.banner?.text == "Окна уже на местах", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .neutral)
        rig.model.stop()
    }

    @Test("Экраны стоят не так, а применять уже нечего (слой успел сам): «Всё уже на месте»")
    func restoreLayoutNothingToDoAfterDiffers() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .nothingToDo
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0)
        await rig.model.run(.restore)
        #expect(rig.displays.calls.contains(.applyNow))
        #expect(rig.model.banner?.text == "Окна уже на местах", "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("Раскладка не вернулась: окна не трогаем (они привязаны к экранам), сообщение — отказ слоя экранов")
    func restoreStopsWhenLayoutFails() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .failed("macOS вернула свою раскладку")
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.tone == .bad)
        #expect(rig.model.banner?.text.contains("macOS вернула свою раскладку") == true, "\(rig.model.banner as Any)")
        rig.model.stop()
    }

    @Test("Окна не вернулись частично: сообщение называет, сколько и почему, цвет внимания")
    func restorePartial() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(
            dryRun: false, planned: 9, moved: 7, reasons: [PartialReason(.appNotRunning, 2)])
        await rig.model.run(.restore)
        let text = rig.model.banner?.text ?? ""
        #expect(text.hasPrefix("Расстановка «Работа» возвращена не полностью: "), "\(text)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Слой окон отказал (нет права, экраны не подтверждены): сообщение объясняет, экраны при этом возвращены")
    func restoreWindowsRefused() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0, refusal: "экраны ещё не подтверждены — подождите несколько секунд")
        await rig.model.run(.restore)
        #expect(rig.model.banner?.text == "Экраны возвращены, а окна нет: экраны ещё не подтверждены — подождите несколько секунд", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Права на окна нет: экраны возвращены, а окна не тронуты — и сообщение так и говорит, а не «Всё уже на месте»")
    func restoreWithoutPermissionSaysWindowsUntouched() async {
        let rig = ModelRig(permission: .notGranted, display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty, "без права слой окон не зовём")
        #expect(rig.model.banner?.text == "Экраны возвращены, окна не тронуты: нужен «Универсальный доступ» — откройте «Права»", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Экраны и так на месте, права на окна нет: «Экраны на месте, окна не тронуты: …» — внимание, а не «Всё уже на месте»")
    func restoreLayoutFineWithoutPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        await rig.model.run(.restore)
        #expect(!rig.displays.calls.contains(.applyNow))
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.text == "Экраны на месте, окна не тронуты: нужен «Универсальный доступ» — откройте «Права»", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Право ещё не проверено (`.unknown`): подсказки нет, но окна не тронуты, и сообщение говорит об этом, а не «Всё уже на месте»")
    func restoreWithUnknownPermission() async {
        let rig = ModelRig(permission: .unknown)
        await rig.start()
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.text == "Экраны на месте, окна не тронуты: доступ к окнам ещё не проверен", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    // MARK: Доступность и занятость

    @Test("Кнопки доступны по правилам: «Запомнить» — когда можно сохранить раскладку; «Вернуть» — когда есть что возвращать")
    func availability() async {
        let rig = ModelRig()
        await rig.start()
        #expect(rig.model.availability.remember && rig.model.availability.restore)
        rig.displays.emit(DisplayLayerState(status: .settling(since: rig.time.now), hasProfile: true, setIsComplete: true))
        _ = await eventually { rig.model.displayState.status.isBusy }
        #expect(!rig.model.availability.remember, "экраны меняются — запоминать рано")
        #expect(!rig.model.availability.restore, "и возвращать тоже")
        rig.model.stop()

        let empty = ModelRig(
            display: DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true),
            windows: WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false))
        await empty.start()
        #expect(empty.model.availability.remember, "раскладки ещё нет: запомнить можно")
        #expect(!empty.model.availability.restore, "а возвращать нечего")
        empty.model.stop()
    }

    @Test("Пока идёт «Запомнить» или «Вернуть», остальные кнопки не нажимаются, а надпись на кнопке — «Запоминаю…» и «Возвращаю…»")
    func busyTitles() {
        #expect(Activity.remembering.title == "Запоминаю…" && Activity.restoringAll.title == "Возвращаю…")
        let rig = ModelRig()
        #expect(rig.model.busyActivity(for: .remember) == .remembering && rig.model.busyActivity(for: .restore) == .restoringAll)
    }
}
