import CoreGraphics
import Foundation
@testable import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Testing
@testable import MonitorDisplays

// Слой экранов для окна на настоящих координаторе и хранилище, подставной мир и ручные часы. Проверяется то, что видит и
// нажимает владелец: состояния, сохранить, применить, удалить, переключатель, паузы, повреждённый файл, проверка записи.

@Suite("Слой экранов для окна: сквозные сценарии", .timeLimit(.hangGuard(minutes: 2)))
struct DisplayControlAdapterTests {
    private func savedHarness(_ displays: [ObservedDisplay] = Screens.good()) async throws -> BridgeHarness {
        let h = BridgeHarness(displays: displays)
        await h.start()
        await h.drive(12)
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done, "\(saved)")
        await h.drive(8)
        return h
    }

    @Test("Запуск без раскладки: сначала «экраны меняются», потом «раскладка не сохранена»; профиля нет, набор полон")
    func startWithoutProfile() async throws {
        let h = BridgeHarness()
        await h.start()
        let first = try #require(h.states.first)
        guard case .settling = first.status else {
            Issue.record("первым окно получает текущее состояние — «экраны меняются», а вышло \(first.status)")
            return
        }
        await h.drive(12)
        let last = try #require(h.last)
        #expect(last.status == .noProfile, "\(last.status)")
        #expect(!last.hasProfile && last.setIsComplete)
    }

    @Test("Сохранить текущую раскладку: «сохранено, 4 экрана»; слой видит раскладку; список показывает её текущей")
    func saveCurrentLayout() async throws {
        let h = try await savedHarness()
        let last = try #require(h.last)
        #expect(last.hasProfile && last.setIsComplete)
        #expect(last.status == .idle, "после сохранения экраны уже как в раскладке: \(last.status)")
        let profiles = await h.adapter.profiles()
        #expect(profiles.count == 1 && profiles[0].isCurrent && profiles[0].screens.count == 4)
        #expect(profiles[0].screens.map(\.name).sorted() == ["TriFold-L", "TriFold-M", "TriFold-R", "Экран ноутбука"])
        let canvas = await h.adapter.currentMonitors()
        #expect(canvas.connectedCount == 4 && canvas.monitors.count == 4)
    }

    @Test("Монитор без имени: сохранить нельзя (ключ был бы пустым и раскладка не нашла бы своих экранов); отказ говорит, что сделать руками")
    func saveRefusedWithoutName() async throws {
        let h = BridgeHarness(displays: Screens.good() + [Screens.unnamed()])
        await h.start()
        await h.drive(12)  // набор разобран («раскладки нет»): причина отказа — именно пустое имя
        let result = await h.adapter.saveCurrentLayout()
        #expect(result.kind == .refused, "\(result)")
        #expect(result.message == "не запомнила — монитор не узнан, выньте и снова вставьте его кабель")
        #expect(await h.store.current().profiles.isEmpty)
    }

    @Test("Прежняя и новая средняя подключены разом (место «средняя» у обеих): «Запомнить» отказывает словами, файл не тронут")
    func saveRefusedOnSharedSlotCollision() async throws {
        // Файл после «Запомнить» на прежнем наборе и на новом тройном: место «средняя» записано за обеими средними.
        let dir = TempDir()
        let store = LayoutStore(url: dir.file("layouts.json"), now: { Date(timeIntervalSince1970: 1_760_000_000) })
        try await store.saveCurrent(snapshot: Screens.snapshot(Screens.good()))
        try await store.saveCurrent(
            snapshot: Screens.snapshot(Screens.newTriple()),
            connections: DisplayConnections.classify(Screens.newTriple(), outputs: Screens.newTripleOutputs))
        let layouts = try String(contentsOf: dir.file("layouts.json"), encoding: .utf8)

        let h = BridgeHarness(displays: Screens.good() + [Screens.newMiddle(id: 12)], layoutsFile: layouts)
        await h.start()
        await h.drive(12)
        let result = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(result == .failed("два монитора претендуют на место «средняя» — отключите лишний и нажмите «Запомнить»"), "\(result)")
        #expect(try String(contentsOf: h.dir.file("layouts.json"), encoding: .utf8) == layouts, "файл не тронут")
    }

    @Test("Пока набор собирается, сохранить нельзя: в раскладку попал бы наполовину собранный набор")
    func saveRefusedWhileAssembling() async throws {
        let h = BridgeHarness()
        await h.start()  // слой только что начал собирать набор
        let early = await h.adapter.saveCurrentLayout()
        #expect(early.kind == .refused, "\(early)")
        #expect(await h.store.current().profiles.isEmpty)
        await h.drive(12)
        let later = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(later.kind == .done, "\(later)")
    }

    @Test("Пока идёт проверка записи, «Сохранить» отказывает: экраны сдвинуты нарочно, сохранить их как раскладку нельзя")
    func saveRefusedDuringWriteCheck() async throws {
        let h = try await savedHarness()
        let check = Task { await h.adapter.checkWrite(.swapNeighbors) }
        await h.drive(3)  // сдвиг записан, идёт выдержка
        let early = await h.adapter.saveCurrentLayout()
        #expect(early.kind == .refused && early.message?.contains("проверка мониторов") == true, "\(early)")
        #expect(await h.store.current().profiles.count == 1, "раскладка осталась прежней")
        await h.drive(30)
        let result = await check.value
        #expect(result.kind == .done, "\(result)")
        await h.drive(8)
        let later = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(later.kind == .done, "после проверки сохранять можно: \(later)")
    }

    @Test("Время «расстановка возвращена» не ползёт вперёд, когда окно просит перечитать то же состояние (после «Сохранить», «Удалить»)")
    func appliedTimeDoesNotCreep() async throws {
        let h = try await savedHarness()
        h.world.set(Screens.swapped())
        await h.reconfigure()
        await h.drive(10)
        let result = await h.call { await h.adapter.applyNow() }
        #expect(result.kind == .done, "\(result)")
        guard case .applied(let at?)? = h.last?.status else {
            Issue.record("после применения ждали «применено»: \(h.last as Any)")
            return
        }
        h.advanceWall(by: 600)
        let saved = await h.call { await h.adapter.saveCurrentLayout() }  // перечитывает состояние слоя
        #expect(saved.kind == .done, "\(saved)")
        guard case .applied(let later?)? = h.last?.status else {
            Issue.record("после «Сохранить» состояние должно остаться «применено»: \(h.last as Any)")
            return
        }
        #expect(later == at, "время подтверждения то же: было \(at), стало \(later)")
    }

    @Test("«Применить сейчас» после того, как macOS сбила расстановку: экраны возвращены, итог «2 экрана», окно видит «применено»")
    func applyNowRestoresLayout() async throws {
        let h = try await savedHarness()
        h.world.set(Screens.swapped())
        await h.reconfigure()
        await h.drive(10)
        #expect(h.world.commits.isEmpty, "автовосстановление выключено: только «сдвинула бы»")
        let result = await h.call { await h.adapter.applyNow() }
        #expect(result.kind == .done && result.count == 2, "\(result)")
        #expect(h.world.origin(of: "TriFold-L") == CGPoint(x: -2048, y: -1280))
        #expect(h.world.origin(of: "TriFold-M") == CGPoint(x: 0, y: -1280))
        await h.drive(1)
        #expect(h.last?.status == .applied(at: Date(timeIntervalSince1970: 1_760_000_000)), "\(h.last as Any)")
    }

    @Test("«Применить сейчас», когда всё уже на местах: «менять нечего»")
    func applyNowWhenCorrect() async throws {
        let h = try await savedHarness()
        let result = await h.call { await h.adapter.applyNow() }
        #expect(result == .nothingToDo, "\(result)")
        #expect(h.world.commits.isEmpty)
    }

    @Test("«Применить сейчас» без раскладки: отказ с объяснением, ничего не записано")
    func applyNowWithoutProfile() async throws {
        let h = BridgeHarness()
        await h.start()
        let result = await h.call { await h.adapter.applyNow() }
        #expect(result.kind == .refused, "\(result)")
        #expect(h.world.commits.isEmpty)
    }

    @Test("«Показать, что изменится»: пока набор переставлен — две правки; после применения — пусто")
    func previewDiff() async throws {
        let h = try await savedHarness()
        h.world.set(Screens.swapped())
        let diff = try #require(await h.adapter.previewDiff())
        #expect(diff.changes.count == 2)
        h.world.set(Screens.good())
        #expect(await h.adapter.previewDiff()?.isEmpty == true)
    }

    @Test("Удалить раскладку набора: список пуст, у слоя больше нет раскладки; второй раз — «уже нет»")
    func deleteProfile() async throws {
        let h = try await savedHarness()
        let id = try #require(await h.adapter.profiles().first?.id)
        let first = await h.call { await h.adapter.deleteProfile(id) }
        #expect(first.kind == .done, "\(first)")
        #expect(await h.adapter.profiles().isEmpty)
        await h.drive(12)
        #expect(h.last?.hasProfile == false)
        #expect(h.last?.status == .noProfile, "\(h.last as Any)")
        let second = await h.adapter.deleteProfile(id)
        #expect(second == .nothingToDo)
    }

    @Test("Переключатель автовосстановления доходит и до координатора, и до слоя окон; хранится в файле раскладок")
    func autoApplyReachesBothLayers() async throws {
        let h = BridgeHarness()
        await h.start()
        await h.adapter.setAutoApply(true)
        #expect(await h.coordinator.currentState.autoApply)
        #expect(h.autoApplyCalls.withLock { $0 } == [true])
        #expect(await h.store.current().autoApply)
        await h.adapter.setAutoApply(false)
        #expect(h.autoApplyCalls.withLock { $0 } == [true, false])
        #expect(await h.coordinator.currentState.autoApply == false)
    }

    @Test("Паузы из настроек доходят до координатора: «3 → 6 → 12 → 30» растягиваются вместе с первой")
    func tuningReachesCoordinator() async throws {
        let h = BridgeHarness()
        await h.adapter.setTuning(RestoreTuning(settleSeconds: 5, settleAfterWakeSeconds: 9, unknownSetSeconds: 20, partialSetSeconds: 60))
        let config = await h.coordinator.config
        #expect(config.quietLevels == [.seconds(5), .seconds(10), .seconds(20), .seconds(50)])
        #expect(config.quietAfterWake == .seconds(9))
        #expect(config.unknownSetTimeout == .seconds(20))
        #expect(config.partialTimeout == .seconds(60))
        await h.adapter.setTuning(.standard)
        let standard = await h.coordinator.config
        #expect(standard.quietLevels == StabilizerConfig().quietLevels, "стандартные паузы совпадают с прежними значениями слоя")
        #expect(standard.quietAfterWake == StabilizerConfig().quietAfterWake)
        #expect(standard.unknownSetTimeout == StabilizerConfig().unknownSetTimeout)
        #expect(standard.partialTimeout == StabilizerConfig().partialTimeout)
    }

    @Test("Повреждённый файл раскладок: окно видит «файл повреждён», после сохранения — уже нет")
    func corruptFileIsShownUntilSaved() async throws {
        let h = BridgeHarness(layoutsFile: "{ не json")
        await h.start()
        await h.drive(12)
        #expect(h.last?.status == .storeCorrupt, "\(h.last as Any)")
        let result = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(result.kind == .done, "\(result)")
        await h.drive(8)
        #expect(h.last?.status != .storeCorrupt)
        #expect(h.last?.hasProfile == true)
    }

    @Test("Файл положений от более новой версии: окно говорит это словами окна — «положение мониторов», а не «раскладка»")
    func newerFileIsExplained() async throws {
        let h = BridgeHarness(layoutsFile: #"{"schemaVersion": 99}"#)
        await h.start()
        await h.drive(12)
        #expect(h.last?.status == .unavailable(reason: "файл с положением мониторов записан более новой версией PANO"), "\(h.last as Any)")
        let result = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(result.kind == .failed && result.message == "файл с положением мониторов записан более новой версией PANO", "\(result)")
    }

    @Test("Правая панель пропала: слой видит неполный набор («ждём 3 из 4»), на холсте — призрак с отсчётом")
    func missingPanelIsAwaited() async throws {
        let h = try await savedHarness()
        h.world.set([Screens.builtin(), Screens.left(), Screens.middle()])
        await h.coordinator.ingest(.power(.wake))
        await h.drive(8)
        let last = try #require(h.last)
        guard case .assembling(let have, let want, _) = last.status else {
            Issue.record("ожидалось ожидание экранов, а вышло \(last.status)")
            return
        }
        #expect(have == 3 && want == 4)
        #expect(!last.setIsComplete, "набор неполный: применять раскладку и записывать окна рано")
        let canvas = await h.adapter.currentMonitors()
        guard case .ghost(let waiting)? = canvas.monitor(for: "правая")?.presence else {
            Issue.record("правая должна быть призраком")
            return
        }
        #expect(waiting != nil, "пока набор собирается, у призрака есть отсчёт")
    }

    @Test("Недостающий экран не пришёл за срок: окно видит «набор неполный» (не «ждём 3 из 4» бесконечно); «Сохранить» для этого набора работает")
    func incompleteSetCanBeSaved() async throws {
        let h = try await savedHarness()
        h.world.set([Screens.builtin(), Screens.left(), Screens.middle()])
        await h.coordinator.ingest(.power(.wake))
        await h.drive(50)
        let last = try #require(h.last)
        #expect(last.status == .incomplete(have: 3, want: 4), "\(last.status)")
        let canvas = await h.adapter.currentMonitors()
        #expect(canvas.monitor(for: "правая")?.presence == .ghost(waitingSince: nil), "пунктир без отсчёта")
        let saved = await h.call { await h.adapter.saveCurrentLayout() }
        #expect(saved.kind == .done && saved.count == 3, "\(saved)")
        await h.drive(1)
        #expect(h.last?.status == .idle, "\(h.last as Any)")
        #expect(h.last?.hasProfile == true && h.last?.setIsComplete == true)
        #expect((await h.adapter.profiles()).count == 2, "раскладка набора из четырёх осталась, добавлена раскладка из трёх")
    }

    @Test("Режим тени: экраны переставлены — окно видит «стоят не так, сдвинула бы 2»; включили автовосстановление — применено само")
    func shadowThenAutoApply() async throws {
        let h = try await savedHarness()
        h.world.set(Screens.swapped())
        await h.reconfigure()
        await h.drive(10)
        #expect(h.last?.status == .differs(changes: 2), "\(h.last as Any)")
        await h.adapter.setAutoApply(true)
        await h.drive(6)
        #expect(h.world.origin(of: "TriFold-L") == CGPoint(x: -2048, y: -1280))
        #expect(h.world.origin(of: "TriFold-M") == CGPoint(x: 0, y: -1280))
        guard case .applied? = h.last?.status else {
            Issue.record("ожидалось «применено», а вышло \(h.last as Any)")
            return
        }
    }

    @Test("Проверка записи: экраны сдвинулись, продержались и вернулись; итог «работает», положения как были")
    func writeCheckWorks() async throws {
        let h = try await savedHarness()
        let result = await h.call { await h.adapter.runWriteCheck(.swap("левая", "средняя"), hold: .seconds(5)) }
        #expect(result.kind == .done, "\(result)")
        #expect(h.world.origin(of: "TriFold-L") == CGPoint(x: -2048, y: -1280))
        #expect(h.world.origin(of: "TriFold-M") == CGPoint(x: 0, y: -1280))
        #expect(h.world.commits.count == 2, "сдвиг и возврат")
        #expect(h.world.commits.allSatisfy { $0.option == .forSession }, "только на сеанс: постоянная раскладка системы не трогается")
    }

    @Test("Проверка записи без нужного экрана: отказ до записи, экраны не тронуты")
    func writeCheckPrecondition() async throws {
        let h = try await savedHarness([Screens.builtin(), Screens.left()])
        let result = await h.call { await h.adapter.runWriteCheck(.nudge("правая", dy: 24), hold: .seconds(5)) }
        #expect(result.kind == .failed, "\(result)")
        #expect(h.world.commits.isEmpty)
    }

    @Test("Кнопка «Поменять две панели местами» выбирает левую и среднюю и возвращает их; «Сдвинуть правую» — правую на 24 точки")
    func writeCheckByChoice() async throws {
        let h = try await savedHarness()
        let swap = await h.call { await h.adapter.checkWrite(.swapNeighbors) }
        #expect(swap.kind == .done, "\(swap)")
        #expect(h.world.commits.count == 2)
        #expect(h.world.commits.first?.originSteps.contains { $0.slot == "левая" && $0.to == CGPoint(x: 0, y: -1280) } == true)
        await h.drive(8)
        let nudge = await h.call { await h.adapter.checkWrite(.nudgeRightmost) }
        #expect(nudge.kind == .done, "\(nudge)")
        #expect(h.world.commits.count == 4)
        #expect(h.world.commits[2].originSteps.contains { $0.slot == "правая" && $0.to == CGPoint(x: 2056, y: -1397) })
        #expect(h.world.origin(of: "TriFold-R") == CGPoint(x: 2056, y: -1421), "вернули на место")
    }

    @Test("Подходящих панелей нет: отказ до записи со словами, что нужно")
    func writeCheckChoiceRefusals() async throws {
        let h = try await savedHarness([Screens.builtin()])
        let swap = await h.adapter.checkWrite(.swapNeighbors)
        #expect(swap.kind == .refused, "\(swap)")
        let nudge = await h.adapter.checkWrite(.nudgeRightmost)
        #expect(nudge.kind == .refused, "\(nudge)")
        #expect(h.world.commits.isEmpty)
    }

    @Test("Поток состояний отдаёт новому подписчику текущее значение первым")
    func streamStartsWithCurrent() async throws {
        let h = try await savedHarness()
        var iterator = h.adapter.stateUpdates().makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == h.last)
        #expect(first?.hasProfile == true)
    }
}
