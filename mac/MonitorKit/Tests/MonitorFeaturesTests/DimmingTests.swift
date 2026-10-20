import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Затемнение экранов: правила и настройки")
struct DimmingRulesTests {
    @Test("Проценты приводятся к шагу 5 и пределу 70; отрицательные и огромные — к краям")
    func clamping() {
        #expect(DimmingRules.step == 5 && DimmingRules.maximum == 70)
        #expect(DimmingRules.clamped(0) == 0)
        #expect(DimmingRules.clamped(32) == 30)
        #expect(DimmingRules.clamped(33) == 35)
        #expect(DimmingRules.clamped(34) == 35)
        #expect(DimmingRules.clamped(35) == 35)
        #expect(DimmingRules.clamped(70) == 70)
        #expect(DimmingRules.clamped(72) == 70)
        #expect(DimmingRules.clamped(1_000) == 70)
        #expect(DimmingRules.clamped(-5) == 0)
        #expect(DimmingRules.clamped(-400) == 0)
    }

    @Test("Настройки: затемнение по местам записывается и читается; нулей и значений вне предела в файле нет")
    func settingsRoundTrip() throws {
        let values = AppSettingsValues(autoRestore: true, dimming: ["левая": 30, "правая": 70, "средняя": 0, "ноутбук": 95])
        #expect(values.dimming == ["левая": 30, "правая": 70, "ноутбук": 70], "ноль выброшен, 95 подогнано к пределу")

        let dir = TempDir()
        let store = JSONSettingsStore(url: dir.file("settings.json"))
        store.save(values)
        #expect(JSONSettingsStore(url: dir.file("settings.json")).load() == values)
    }

    @Test("Старый файл настроек без затемнения читается: затемнения нет, остальное на месте")
    func oldFileHasNoDimming() throws {
        let old = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"schemaVersion": 1, "autoRestore": true}"#.utf8))
        #expect(old.autoRestore && old.dimming.isEmpty)
    }

    @Test("Файл правили руками: 57 → 55, −10 и 0 выбрасываются, 500 → 70")
    func handEditedFile() throws {
        let text = #"{"schemaVersion": 1, "dimming": {"левая": 57, "средняя": -10, "правая": 0, "ноутбук": 500}}"#
        let values = try JSONDecoder().decode(AppSettingsValues.self, from: Data(text.utf8))
        #expect(values.dimming == ["левая": 55, "ноутбук": 70])
    }
}

@MainActor
@Suite("Затемнение экранов в модели", .timeLimit(.minutes(1)))
struct DimmingModelTests {
    let left = MonitorFixtures.left
    let right = MonitorFixtures.right

    @Test("Шаг «+» затемняет на 5 %, слою уходят подписи подключённых экранов, выбор записывается в настройки")
    func stepUp() async {
        let rig = ModelRig()
        await rig.start()
        #expect(rig.model.dimmingPercent(for: left) == 0 && !rig.model.isDimmed)

        rig.model.adjustDimming(left, by: 1)
        #expect(rig.model.dimmingPercent(for: left) == 5 && rig.model.isDimmed)
        #expect(rig.dimmer.current == ["TriFold-L": 5], "слой получает подпись экрана из паспорта, а не место")
        #expect(rig.store.load().dimming == ["левая": 5], "в настройках — место экрана")
        rig.model.stop()
    }

    @Test("Выше 70 % не поднимается, ниже нуля не опускается; на нуле запись о месте исчезает")
    func limits() async {
        let rig = ModelRig()
        await rig.start()
        for _ in 0..<20 { rig.model.adjustDimming(left, by: 1) }
        #expect(rig.model.dimmingPercent(for: left) == 70)
        #expect(rig.dimmer.current == ["TriFold-L": 70])

        for _ in 0..<20 { rig.model.adjustDimming(left, by: -1) }
        #expect(rig.model.dimmingPercent(for: left) == 0 && !rig.model.isDimmed)
        #expect(rig.dimmer.current.isEmpty, "на нуле слою не остаётся ни одного экрана")
        #expect(rig.store.load().dimming.isEmpty)
        rig.model.stop()
    }

    @Test("Произвольный процент приводится к шагу: 32 → 30, 95 → 70, −5 → 0")
    func arbitraryPercent() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setDimming(32, for: left)
        #expect(rig.model.dimmingPercent(for: left) == 30)
        rig.model.setDimming(95, for: left)
        #expect(rig.model.dimmingPercent(for: left) == 70)
        rig.model.setDimming(-5, for: left)
        #expect(rig.model.dimmingPercent(for: left) == 0 && rig.store.load().dimming.isEmpty)
        rig.model.stop()
    }

    @Test("То же значение второй раз ничего не делает: слой не дёргается, файл не пишется заново")
    func sameValueIsQuiet() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setDimming(30, for: left)
        let calls = rig.dimmer.applied.count
        rig.model.setDimming(30, for: left)
        rig.model.setDimming(32, for: left)
        #expect(rig.dimmer.applied.count == calls, "30, 30 и 32 (=30) — одно и то же")
        rig.model.resetDimming()
        let afterReset = rig.dimmer.applied.count
        rig.model.resetDimming()
        #expect(rig.dimmer.applied.count == afterReset, "убирать нечего — слой не трогаем")
        rig.model.stop()
    }

    @Test("«Убрать затемнение» снимает его со всех экранов, в том числе с отключённых сейчас")
    func reset() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setDimming(40, for: left)
        rig.model.setDimming(20, for: right)
        #expect(rig.dimmer.current == ["TriFold-L": 40, "TriFold-R": 20])

        rig.model.resetDimming()
        #expect(!rig.model.isDimmed && rig.dimmer.current.isEmpty)
        #expect(rig.store.load().dimming.isEmpty)
        rig.model.stop()
    }

    @Test("Выбранное при запуске программы сразу уходит слою: экраны темнеют так, как их оставили")
    func restoredAtStart() async {
        let rig = ModelRig(settings: AppSettingsValues(autoRestore: false, dimming: ["левая": 40, "правая": 20]))
        await rig.start()
        #expect(rig.dimmer.current == ["TriFold-L": 40, "TriFold-R": 20])
        rig.model.stop()
    }

    @Test("Отключённая панель не затемняется, но её выбор помнится и возвращается вместе с ней")
    func ghostScreenIsRemembered() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setDimming(50, for: right)
        #expect(rig.dimmer.current == ["TriFold-R": 50])

        rig.displays.monitors = MonitorFixtures.missingRight
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: false))
        #expect(await eventually { rig.dimmer.current.isEmpty }, "правой нет — слою просить нечего")
        #expect(rig.model.dimmingPercent(for: right) == 50, "а выбор не потерян")
        #expect(rig.store.load().dimming == ["правая": 50])

        rig.displays.monitors = MonitorFixtures.completeSet
        rig.displays.emit(DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.dimmer.current == ["TriFold-R": 50] }, "панель вернулась — затемнение вернулось")
        rig.model.stop()
    }

    @Test("Без слоя затемнения (листы состояний, слои не подключены) выбор записывается, ничего не падает")
    func withoutLayer() async {
        let store = MemorySettingsStore()
        let model = AppModel(
            displays: NotConnectedDisplays(), windows: NotConnectedWindows(), permissions: NotConnectedPermissions(),
            loginItem: FakeLoginItem(), journal: FakeJournal(), settings: store
        )
        model.adjustDimming(left, by: 2)
        #expect(model.dimmingPercent(for: left) == 10 && store.load().dimming == ["левая": 10])
        model.resetDimming()
        #expect(!model.isDimmed)
    }

    @Test("Яркость для окна — это 100 % минус затемнение: 80 % яркости = 20 % затемнения; ниже 30 % не опускается")
    func brightnessIsInverseOfDimming() async {
        let rig = ModelRig()
        await rig.start()
        #expect(rig.model.brightness(for: left) == 100 && AppModel.minimumBrightness == 30)
        rig.model.setBrightness(80, for: left)
        #expect(rig.model.dimmingPercent(for: left) == 20 && rig.model.brightness(for: left) == 80)
        #expect(rig.dimmer.current == ["TriFold-L": 20])
        rig.model.setBrightness(10, for: left)
        #expect(rig.model.brightness(for: left) == 30, "темнее предела не бывает")
        rig.model.setBrightness(100, for: left)
        #expect(!rig.model.isDimmed && rig.dimmer.current.isEmpty && rig.store.load().dimming.isEmpty)
        rig.model.stop()
    }

    @Test("Пока ползунок тянут, слой видит каждое положение, а файл настроек пишется один раз — в конце")
    func dragWritesOnce() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setBrightness(90, for: left, persist: false)
        rig.model.setBrightness(70, for: left, persist: false)
        #expect(rig.dimmer.current == ["TriFold-L": 30], "слой видит последнее положение")
        #expect(rig.store.load().dimming.isEmpty, "в файл ещё не писали")
        rig.model.persistDimming()
        #expect(rig.store.load().dimming == ["левая": 30])
        rig.model.setBrightness(70, for: left, persist: false)
        rig.model.persistDimming()
        #expect(rig.store.load().dimming == ["левая": 30], "то же значение: писать нечего")
        rig.model.stop()
    }
}
