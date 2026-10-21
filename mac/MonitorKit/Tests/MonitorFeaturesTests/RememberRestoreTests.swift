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

    @Test("«Запомнить»: сначала мониторы, затем окна (закрепляются), одно сообщение «Расстановка «Работа» запомнена · 4 монитора · 9 окон»")
    func rememberSavesLayoutThenWindows() async {
        let rig = ModelRig()
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.windows.calls == [.saveWindows(pinned: true)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» запомнена · 4 монитора · 9 окон", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)
        #expect(rig.model.lastAction?.text == "Расстановка «Работа» запомнена · 4 монитора · 9 окон", "в меню — то же сообщение")
        #expect(rig.model.activity == nil)
        rig.model.stop()
    }

    @Test("Права на окна нет: мониторы запоминаются, окна не трогаются, сообщение говорит прямо «нужен доступ»")
    func rememberWithoutPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        await rig.model.run(.remember)
        #expect(rig.windows.calls.isEmpty, "без права слой окон не зовём")
        #expect(rig.model.banner?.text == "Мониторы запомнены, а окна нет: нужен доступ", "\(rig.model.banner as Any)")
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

    @Test("Мониторы запомнены, а окна нет (нет окон для записи): сообщение называет оба итога, главное — в начале, цвет внимания")
    func rememberWindowsRefused() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.saveResult = .refused("нет окон, которые можно запомнить, — откройте нужные программы")
        await rig.model.run(.remember)
        #expect(rig.model.banner?.text == "Мониторы запомнены, а окна нет: нет окон, которые можно запомнить, — откройте нужные программы",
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

    @Test("«Вернуть»: сначала мониторы, затем окна; одно короткое сообщение «Расстановка возвращена · 2 монитора и 9 окон»")
    func restoreAppliesLayoutThenWindows() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        await rig.model.run(.restore)
        #expect(rig.displays.calls.contains(.applyNow))
        #expect(rig.windows.calls == [.restoreNow(dryRun: false)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» возвращена · 2 монитора и 9 окон", "у набора две расстановки — итог называет выбранную: \(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .good)
        rig.model.stop()
    }

    @Test("Мониторы уже стоят верно (слой говорит «всё на месте»): мониторы не трогаем и не ждём, возвращаются только окна")
    func restoreOnlyWindows() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        await rig.model.run(.restore)
        #expect(!rig.displays.calls.contains(.applyNow), "раскладка верна — полный цикл с паузой на тишину не нужен")
        #expect(rig.windows.calls == [.restoreNow(dryRun: false)])
        #expect(rig.model.banner?.text == "Расстановка «Работа» возвращена · 3 окна", "\(rig.model.banner as Any)")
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

    @Test("Мониторы не встали на места: окна не трогаем (они привязаны к мониторам), сообщение — что не вышло и почему")
    func restoreStopsWhenLayoutFails() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .failed("macOS вернула своё положение мониторов")
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.tone == .bad)
        #expect(rig.model.banner?.text == "Не получилось поставить мониторы на места: macOS вернула своё положение мониторов", "\(rig.model.banner as Any)")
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

    @Test("Слой окон отказал (нет права, мониторы ещё меняются): сообщение объясняет, мониторы при этом поставлены на места")
    func restoreWindowsRefused() async {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0, refusal: "мониторы ещё меняются — повторите через несколько секунд")
        await rig.model.run(.restore)
        #expect(rig.model.banner?.text == "Мониторы поставлены на места, а окна нет: мониторы ещё меняются — повторите через несколько секунд", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Права на окна нет: мониторы поставлены на места, а окна не тронуты — и сообщение так и говорит, а не «Всё уже на месте»")
    func restoreWithoutPermissionSaysWindowsUntouched() async {
        let rig = ModelRig(permission: .notGranted, display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        await rig.start()
        rig.displays.applyResult = .done(count: 2)
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty, "без права слой окон не зовём")
        #expect(rig.model.banner?.text == "Мониторы поставлены на места, а окна не тронуты: нужен «Универсальный доступ» — откройте «Права»", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Мониторы и так на местах, права на окна нет: «Мониторы на местах, а окна не тронуты: …» — внимание, а не «Всё уже на месте»")
    func restoreLayoutFineWithoutPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        await rig.model.run(.restore)
        #expect(!rig.displays.calls.contains(.applyNow))
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.text == "Мониторы на местах, а окна не тронуты: нужен «Универсальный доступ» — откройте «Права»", "\(rig.model.banner as Any)")
        #expect(rig.model.banner?.tone == .attention)
        rig.model.stop()
    }

    @Test("Право ещё не проверено (`.unknown`): подсказки нет, но окна не тронуты, и сообщение говорит об этом, а не «Всё уже на месте»")
    func restoreWithUnknownPermission() async {
        let rig = ModelRig(permission: .unknown)
        await rig.start()
        await rig.model.run(.restore)
        #expect(rig.windows.calls.isEmpty)
        #expect(rig.model.banner?.text == "Мониторы на местах, а окна не тронуты: доступ к окнам ещё не проверен", "\(rig.model.banner as Any)")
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
