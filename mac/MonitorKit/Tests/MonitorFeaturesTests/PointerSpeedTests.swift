import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума в модели: выбор владельца хранится в настройках и уходит слою; слой ставит ступень в систему. Слой
// здесь подставной (`FakePointerSpeed`): в настоящей системе ничего не меняется, курсор владельца не трогается.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Скорость курсора: настройки в файле")
struct PointerSpeedSettingsFileTests {
    @Test("Выбор записывается и читается; приведён к шагу и пределам")
    func roundTrip() throws {
        let values = AppSettingsValues(pointerSpeed: PointerSpeedSetting(enabled: true, percent: 80))
        let dir = TempDir()
        let store = JSONSettingsStore(url: dir.file("settings.json"))
        store.save(values)
        #expect(JSONSettingsStore(url: dir.file("settings.json")).load() == values)
        #expect(AppSettingsValues(pointerSpeed: PointerSpeedSetting(enabled: true, percent: 47)).pointerSpeed.percent == 45)
    }

    @Test("Файл прежней версии без скорости курсора читается: выключено, 45 %, остальное на месте")
    func oldFile() throws {
        let old = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"schemaVersion": 1, "autoRestore": true, "windowGlass": 0.3}"#.utf8))
        #expect(old.autoRestore && old.windowGlass == 0.3)
        #expect(old.pointerSpeed == PointerSpeedSetting(enabled: false, percent: 45))
    }

    @Test("Файл правили руками: 500 → 100, 3 → 5; отсутствующее поле — по умолчанию")
    func handEdited() throws {
        let high = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"pointerSpeed": {"enabled": true, "percent": 500}}"#.utf8))
        #expect(high.pointerSpeed == PointerSpeedSetting(enabled: true, percent: 100))
        let low = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"pointerSpeed": {"percent": 3}}"#.utf8))
        #expect(low.pointerSpeed == PointerSpeedSetting(enabled: false, percent: 5))
    }

    @Test("Версия схемы не менялась: прежние сборки файл читают (лишнее поле пропускают)")
    func schemaUnchanged() {
        #expect(AppSettingsValues.schemaVersion == 1)
    }
}

@MainActor
@Suite("Скорость курсора в модели", .timeLimit(.hangGuard))
struct PointerSpeedModelTests {
    private func rig(_ setting: PointerSpeedSetting = PointerSpeedSetting(), layer: FakePointerSpeed? = FakePointerSpeed()) -> ModelRig {
        ModelRig(settings: AppSettingsValues(autoRestore: true, pointerSpeed: setting), pointerSpeed: layer)
    }

    /// Ждёт, пока слой получит столько передач.
    private func waitForConfigurations(_ count: Int, _ layer: FakePointerSpeed) async -> Bool {
        for _ in 0..<4_000 {
            if await layer.configurations.count >= count { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await layer.configurations.count >= count
    }

    @Test("Запуск: сохранённый выбор уходит слою, итог слоя виден в модели")
    func startPushesSavedChoice() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 60), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(await layer.configurations == [PointerSpeedSetting(enabled: true, percent: 60)])
        rig.model.stop()
    }

    @Test("Выключено по умолчанию: слою уходит выключенный выбор один раз (убрать то, что осталось от прежнего запуска), сверки нет")
    func offByDefault() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        #expect(await waitForConfigurations(1, layer))
        #expect(await layer.configurations == [PointerSpeedSetting(enabled: false, percent: 45)])
        #expect(rig.model.pointerSpeedState == .off)
        await rig.advance(20, sleepers: 0)
        #expect(await layer.refreshCount == 0, "выключенной ступени сверять не с чем: и таймера на часах нет вовсе")
        rig.model.stop()
    }

    @Test("Включили — сверка заводится, выключили — гаснет: в простое PANO себя не будит")
    func watchFollowsSwitch() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        _ = await waitForConfigurations(1, layer)
        #expect(rig.time.clock.sleeperCount == 0)

        rig.model.setPointerSpeedEnabled(true)
        #expect(await eventually { rig.time.clock.sleeperCount == 1 }, "сверка заведена")
        #expect(await eventually { rig.model.pointerSpeedState == .active }, "передача закончилась: сверка пропускает такт, пока она идёт")
        await rig.advance(5, sleepers: 1)
        #expect(await eventuallyAsync { await layer.refreshCount == 1 })

        rig.model.setPointerSpeedEnabled(false)
        #expect(await eventually { rig.time.clock.sleeperCount == 0 }, "сверка погашена")
        await rig.advance(20, sleepers: 0)
        #expect(await layer.refreshCount == 1, "после выключения слой больше не спрашивают")
        rig.model.stop()
    }

    @Test("Переключатель: включил — слой получил выбор и выбор записан в файл; выключил — слой получил выключенный; то же значение второй раз ничего не делает")
    func toggle() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        _ = await waitForConfigurations(1, layer)

        rig.model.setPointerSpeedEnabled(true)
        #expect(await waitForConfigurations(2, layer))
        #expect(await layer.configurations.last == PointerSpeedSetting(enabled: true, percent: 45))
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(rig.store.load().pointerSpeed.enabled)

        rig.model.setPointerSpeedEnabled(true)
        rig.model.setPointerSpeedEnabled(true)
        rig.model.setPointerSpeedEnabled(false)
        #expect(await waitForConfigurations(3, layer))
        #expect(await layer.configurations.count == 3, "повторное «включить» слоя не дёргало")
        #expect(await layer.configurations.last == PointerSpeedSetting(enabled: false, percent: 45))
        #expect(await eventually { rig.model.pointerSpeedState == .off })
        #expect(!rig.store.load().pointerSpeed.enabled)
        rig.model.stop()
    }

    @Test("Прибавка при выключенной ступени только запоминается — слой не дёргается; приводится к шагу и пределам; не число игнорируется")
    func percentWhileOff() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        _ = await waitForConfigurations(1, layer)

        rig.model.setPointerSpeedPercent(80)
        #expect(rig.model.settings.pointerSpeed.percent == 80 && rig.store.load().pointerSpeed.percent == 80)
        rig.model.setPointerSpeedPercent(52)
        #expect(rig.model.settings.pointerSpeed.percent == 50)
        rig.model.setPointerSpeedPercent(1e300)
        #expect(rig.model.settings.pointerSpeed.percent == 100)
        rig.model.setPointerSpeedPercent(-40)
        #expect(rig.model.settings.pointerSpeed.percent == 5)
        rig.model.setPointerSpeedPercent(.nan)
        rig.model.setPointerSpeedPercent(.infinity)
        #expect(rig.model.settings.pointerSpeed.percent == 5, "не число и бесконечность игнорируются: значение осталось прежним")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await layer.configurations.count == 1, "включена не была — слою говорить нечего")
        rig.model.stop()
    }

    @Test("Ползунок тянут, пока слой отвечает: промежуточные положения слою не уходят, после ответа идёт одно — последнее; файл пишется, когда отпустили")
    func dragCoalesces() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        await layer.hold()

        rig.model.setPointerSpeedPercent(50, persist: false)
        #expect(await waitForConfigurations(2, layer), "первая передача пошла и застряла в слое")
        for value in [55.0, 60, 65, 70] { rig.model.setPointerSpeedPercent(value, persist: false) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await layer.configurations.count == 2, "пока слой отвечает, новые передачи не копятся")
        #expect(rig.model.settings.pointerSpeed.percent == 70, "а ползунок в окне уже стоит на 70")
        #expect(rig.store.load().pointerSpeed.percent == 45, "файл пока не писали: ползунок тянут")

        await layer.release()
        #expect(await waitForConfigurations(3, layer))
        #expect(await layer.configurations.last?.percent == 70, "ушло последнее положение")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await layer.configurations.count == 3, "промежуточных 55, 60, 65 слой не видел")
        #expect(await eventually { rig.model.pointerSpeedState == .active })

        rig.model.persistPointerSpeed()
        #expect(rig.store.load().pointerSpeed.percent == 70)
        rig.model.stop()
    }

    @Test("Ползунок бросили, не отпустив (окно закрыли): недописанное пишется при закрытии окна")
    func unfinishedDragIsSavedOnClose() async {
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45))
        await rig.start()
        rig.model.setPointerSpeedPercent(90, persist: false)
        #expect(rig.store.load().pointerSpeed.percent == 45)
        rig.model.windowDisappeared()
        #expect(rig.store.load().pointerSpeed.percent == 90)
        rig.model.stop()
    }

    @Test("Отказ слоя виден словами; «Повторить» передаёт выбор ещё раз")
    func failureAndRetry() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        _ = await waitForConfigurations(1, layer)
        await layer.script([.failed("Не удалось. Повторите.")])

        rig.model.setPointerSpeedEnabled(true)
        #expect(await eventually { rig.model.pointerSpeedState == .failed("Не удалось. Повторите.") })
        #expect(rig.model.settings.pointerSpeed.enabled, "переключатель остался включённым: просили включить, не вышло")

        rig.model.retryPointerSpeed()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(await layer.configurations.count == 3, "запуск, включение, повтор")
        rig.model.stop()
    }

    @Test("Сверка раз в 5 секунд: слой спрашивается, его итог попадает в модель; после отказа реже — раз в 30")
    func watchCheckpoints() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(await layer.refreshCount == 0)

        await rig.advance(4, sleepers: 1)
        #expect(await layer.refreshCount == 0, "рано")
        await layer.script([.needsMaximum])
        await rig.advance(1, sleepers: 1)
        #expect(await eventually { rig.model.pointerSpeedState == .needsMaximum })
        #expect(await layer.refreshCount == 1)

        await layer.script([.failed("сбой")])
        await rig.advance(5, sleepers: 1)
        #expect(await eventually { rig.model.pointerSpeedState == .failed("сбой") })
        #expect(await layer.refreshCount == 2)

        await rig.advance(29, sleepers: 1)
        #expect(await layer.refreshCount == 2, "после отказа сверка реже: 29 секунд прошло — ещё рано")
        await rig.advance(1, sleepers: 1)
        #expect(await eventuallyAsync { await layer.refreshCount == 3 })
        #expect(await eventually { rig.model.pointerSpeedState == .active }, "отказ прошёл — снова пять секунд")
        rig.model.stop()
    }

    @Test("Выход из программы: слой получает «стоп» один раз, сверка прекращается, итог — «выключено»")
    func stopOnQuit() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        #expect(rig.model.pointerSpeedNeedsCleanup)

        await rig.model.stopPointerSpeed()
        #expect(await layer.stopCount == 1)
        #expect(rig.model.pointerSpeedState == .off)
        let refreshes = await layer.refreshCount
        await rig.advance(30, sleepers: 0)
        #expect(await layer.refreshCount == refreshes, "после выхода сверять нечего: слой без хозяина")
        rig.model.stop()
    }

    @Test("Слой завис: выход не ждёт его вечно — срок вышел, программа закрывается (запись «систему менял я» остаётся для следующего запуска)")
    func stopIsBounded() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        await layer.hold()

        // Само свойство — выход вернулся, пока слой ещё висит (отпускаем его только ниже): ждал бы слоя — тест сюда не дошёл бы.
        // Настоящее время — лишь грубая граница: под нагрузкой таймер на 200 мс растягивался до 6 с (прогон на экономичных ядрах
        // с пределами GitHub, замер 08.12.2026), и прежняя граница 5 с роняла тест без поломки.
        let started = ContinuousClock.now
        await rig.model.stopPointerSpeed(limit: .milliseconds(200))
        let spent = ContinuousClock.now - started
        #expect(spent < .seconds(30), "ждали \(spent)")
        #expect(await layer.stopCount == 1, "слою «стоп» сказано")
        await layer.release()
        rig.model.stop()
    }

    @Test("Включили и сразу выключили, передача ещё в пути: выход обязан её дождаться (убирать есть что), а когда всё улеглось — нет")
    func cleanupWhileTransferInFlight() async {
        let layer = FakePointerSpeed()
        let rig = rig(layer: layer)
        await rig.start()
        _ = await waitForConfigurations(1, layer)
        #expect(!rig.model.pointerSpeedNeedsCleanup)

        await layer.hold()
        rig.model.setPointerSpeedEnabled(true)
        #expect(await waitForConfigurations(2, layer), "включающая передача застряла в слое")
        rig.model.setPointerSpeedEnabled(false)
        #expect(rig.model.pointerSpeedNeedsCleanup, "выбор уже «выключено», итог слоя ещё «выключено», но слой может ставить ступень прямо сейчас")

        await layer.release()
        #expect(await eventually { !rig.model.pointerSpeedNeedsCleanup && rig.model.pointerSpeedState == .off })
        #expect(await layer.configurations.last == PointerSpeedSetting(enabled: false, percent: 45), "последним слою ушло «выключено»")
        rig.model.stop()
    }

    @Test("Выход записывает недописанный ползунок (его бросили, не отпустив) и после «стоп» ступень обратно не ставится, как бы ни нажимали в окне")
    func stopPersistsAndFreezes() async {
        let layer = FakePointerSpeed()
        let rig = rig(PointerSpeedSetting(enabled: true, percent: 45), layer: layer)
        await rig.start()
        #expect(await eventually { rig.model.pointerSpeedState == .active })
        rig.model.setPointerSpeedPercent(80, persist: false)
        #expect(rig.store.load().pointerSpeed.percent == 45)

        await rig.model.stopPointerSpeed()
        #expect(rig.store.load().pointerSpeed.percent == 80, "выбор владельца не потерян")
        #expect(rig.model.pointerSpeedState == .off)

        let calls = await layer.configurations.count
        rig.model.setPointerSpeedEnabled(false)
        rig.model.setPointerSpeedEnabled(true)
        rig.model.retryPointerSpeed()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await layer.configurations.count == calls, "окно ещё отзывается, пока система ждёт ответа, но ступень назад не вернуть")
        #expect(await layer.stopCount == 1)
        rig.model.stop()
    }

    @Test("Нужно ли что-то убирать при выходе: ничего, если ступень выключена и в системе её нет; иначе да")
    func needsCleanup() async {
        let none = ModelRig(pointerSpeed: nil)
        none.model.settings.pointerSpeed.enabled = true
        #expect(!none.model.pointerSpeedNeedsCleanup, "слоя нет — убирать нечем")

        let rig = rig(layer: FakePointerSpeed())
        #expect(!rig.model.pointerSpeedNeedsCleanup)
        rig.model.pointerSpeedState = .legacyHelperRunning
        #expect(!rig.model.pointerSpeedNeedsCleanup, "прежняя программа живёт сама по себе")
        for state in [PointerSpeedState.active, .needsMaximum, .failed("x")] {
            rig.model.pointerSpeedState = state
            #expect(rig.model.pointerSpeedNeedsCleanup, "\(state)")
        }
        rig.model.pointerSpeedState = .off
        rig.model.settings.pointerSpeed.enabled = true
        #expect(rig.model.pointerSpeedNeedsCleanup, "включено — слой уже мог поставить ступень")
    }

    @Test("Без слоя (листы состояний, тесты других частей) переключатель и ползунок только запоминают выбор и ничего не ломают")
    func noLayer() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setPointerSpeedEnabled(true)
        rig.model.setPointerSpeedPercent(70)
        rig.model.retryPointerSpeed()
        await rig.model.stopPointerSpeed()
        #expect(rig.store.load().pointerSpeed == PointerSpeedSetting(enabled: true, percent: 70))
        #expect(rig.model.pointerSpeedState == .off)
        rig.model.stop()
    }
}
