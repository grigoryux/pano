import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

@Suite("Опознание экранов")
struct IdentityTests {
    @Test("Левая и средняя панели с одним паспортом различаются именем и опознаются как разные места")
    func panelsWithSameHardwareAreToldApartByName() {
        let results = IdentityResolver.resolve(displays: [Fixture.left(), Fixture.middle()], assignments: Fixture.slots)
        #expect(results.map(\.slot) == ["левая", "средняя"])
        #expect(results.allSatisfy { $0.tier == .uniqueKey && $0.confidence == .high })
    }

    @Test("Имя с хвостом из пробелов обрезается: TriFold-R опознаётся")
    func nameIsTrimmed() {
        #expect(Fixture.right().evidence.name == "TriFold-R")
        #expect(Fixture.right().key.description == "2533:7476:156:TriFold-R")
        let resolution = IdentityResolver.resolve(displays: [Fixture.right()], assignments: Fixture.slots)
        #expect(resolution.first?.slot == "правая")
    }

    @Test("Имя встроенного экрана не входит в ключ: оно зависит от языка системы")
    func builtinNameIgnored() {
        let russian = DisplayEvidence(name: "Встроенный дисплей Retina", vendor: 0x610, model: 0xA051, serial: 4_251_086_178, unit: 0, isBuiltin: true)
        #expect(DisplayKey(russian) == DisplayKey(Fixture.builtinEvidence))
        #expect(russian.name.isEmpty)
    }

    @Test("Номера DisplayLink-панели 22, 23, 8, 10 меняются, а место и токен остаются")
    func runtimeIDsChangeButIdentityStays() {
        var tokens: Set<String> = []
        for id in [UInt32(22), 23, 8, 10] {
            let resolution = IdentityResolver.resolve(displays: [Fixture.right(id: id)], assignments: Fixture.slots)
            #expect(resolution.first?.slot == "правая", "номер \(id)")
            #expect(resolution.first?.runtimeID == id)
            tokens.insert(resolution.first?.token ?? "")
        }
        #expect(tokens.count == 1)
    }

    @Test("Настоящие близнецы различаются номером блока; уверенность низкая")
    func twinsByUnit() {
        let key = DisplayKey(Fixture.twin(id: 5, unit: 1, origin: .zero).evidence)
        let assignments = [
            SlotAssignment(slot: "слева", key: key, ordinal: 0),
            SlotAssignment(slot: "справа", key: key, ordinal: 1),
        ]
        let a = Fixture.twin(id: 5, unit: 1, origin: CGPoint(x: 0, y: 0))
        let b = Fixture.twin(id: 6, unit: 2, origin: CGPoint(x: 2560, y: 0))
        let results = IdentityResolver.resolve(displays: [a, b], assignments: assignments)
        #expect(results.map(\.slot) == ["слева", "справа"])
        #expect(results.allSatisfy { $0.tier == .ordinalAmongTwins && $0.confidence == .low })

        // Система поменяла номера блоков местами — эвристика поменяет места; поэтому уверенность низкая.
        let swapped = IdentityResolver.resolve(
            displays: [Fixture.twin(id: 5, unit: 2, origin: .zero), Fixture.twin(id: 6, unit: 1, origin: CGPoint(x: 2560, y: 0))],
            assignments: assignments)
        #expect(swapped.map(\.slot) == ["справа", "слева"])
        #expect(swapped.allSatisfy { $0.confidence == .low })
    }

    @Test("Ручная правка владельца побеждает эвристику близнецов")
    func overrideBeatsHeuristic() {
        let key = DisplayKey(Fixture.twin(id: 5, unit: 1, origin: .zero).evidence)
        let assignments = [
            SlotAssignment(slot: "слева", key: key, ordinal: 0),
            SlotAssignment(slot: "справа", key: key, ordinal: 1),
        ]
        // Блок №2 по правке владельца — это «слева», хотя по порядку он был бы «справа».
        let overrides = [DisplayOverride(slot: "слева", key: key, unit: 2)]
        let results = IdentityResolver.resolve(
            displays: [Fixture.twin(id: 5, unit: 1, origin: .zero), Fixture.twin(id: 6, unit: 2, origin: CGPoint(x: 2560, y: 0))],
            assignments: assignments, overrides: overrides)
        #expect(results[1].slot == "слева")
        #expect(results[1].tier == .override)
        #expect(results[1].confidence == .high)
        // Первый экран на «слева» уже не претендует: место одно. Он не получает чужого места.
        #expect(results[0].slot != "слева")
    }

    @Test("Другое имя при том же паспорте не опознаётся само: сообщается и предлагаются прежние места")
    func renamedDisplayIsReportedNotGuessed() {
        let renamed = ObservedDisplay(
            runtimeID: 2,
            evidence: DisplayEvidence(name: "TriFold-X", vendor: 0x9E5, model: 0x1D34, serial: 3, unit: 1, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(2048, 1280))
        let result = IdentityResolver.resolve(displays: [renamed], assignments: Fixture.slots).first
        #expect(result?.tier == .nameChanged)
        #expect(result?.slot == nil)
        #expect(Set(result?.candidates ?? []) == ["левая", "средняя"])
        #expect(result?.confidence == .low)
    }

    @Test("Новый экран без записи в реестре — «неизвестный»")
    func unknownDisplay() {
        let result = IdentityResolver.resolve(displays: [Fixture.television()], assignments: Fixture.slots).first
        #expect(result?.tier == .unknown)
        #expect(result?.slot == nil)
    }

    @Test("Одно место не достаётся двум экранам")
    func oneSlotOneDisplay() {
        // Два экрана претендуют на «левая»: один по ключу, второй по правке владельца на ту же запись.
        let left = Fixture.left()
        let impostor = ObservedDisplay(
            runtimeID: 9,
            evidence: DisplayEvidence(name: "Чужая", vendor: 1, model: 2, serial: 3, unit: 9, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        let overrides = [DisplayOverride(slot: "левая", key: impostor.key, unit: 9)]
        let results = IdentityResolver.resolve(displays: [left, impostor], assignments: Fixture.slots, overrides: overrides)
        let slots = results.compactMap(\.slot)
        #expect(Set(slots).count == slots.count, "места не повторяются: \(slots)")
        // Побеждает более надёжное опознание — правка владельца.
        #expect(results[1].slot == "левая")
        #expect(results[0].slot == nil)
    }

    @Test("Опознаются только активные экраны снимка")
    func onlyActiveDisplaysAreResolved() {
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(active: false), Fixture.left()], mainID: 2)
        let results = IdentityResolver.resolve(snapshot: snapshot, assignments: Fixture.slots)
        #expect(results.map(\.slot) == ["левая"])
    }
}

@Suite("Предложение мест")
struct SlotNamerTests {
    @Test("Встроенный — «ноутбук»; имена на -L/-M/-R — левая/средняя/правая")
    func proposalsForTheOwnersSetup() {
        let proposals = SlotNamer.proposals(for: Fixture.good().displays)
        #expect(proposals[1] == "ноутбук")
        #expect(proposals[2] == "левая")
        #expect(proposals[4] == "средняя")
        #expect(proposals[10] == "правая")
    }

    @Test("Прочие имена остаются как есть, пустое — «экран»; повторы получают номер")
    func otherNamesAndCollisions() {
        let a = Fixture.twin(id: 5, unit: 1, origin: .zero)
        let b = Fixture.twin(id: 6, unit: 2, origin: .zero)
        let nameless = ObservedDisplay(
            runtimeID: 7,
            evidence: DisplayEvidence(name: "", vendor: 5, model: 6, serial: 7, unit: 8, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        let proposals = SlotNamer.proposals(for: [a, b, nameless])
        #expect(proposals[5] == "Dell U2723QE")
        #expect(proposals[6] == "Dell U2723QE 2")
        #expect(proposals[7] == "экран")
    }

    @Test("Занятые места реестра не предлагаются снова")
    func takenSlotsAreSkipped() {
        let proposals = SlotNamer.proposals(for: [Fixture.left(id: 2)], taken: ["левая"])
        #expect(proposals[2] == "левая 2")
    }

    @Test("Суффикс L/M/R распознаётся только после разделителя")
    func suffixNeedsSeparator() {
        let plain = ObservedDisplay(
            runtimeID: 3,
            evidence: DisplayEvidence(name: "ProArtM", vendor: 1, model: 1, serial: 1, unit: 1, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        #expect(SlotNamer.proposals(for: [plain])[3] == "ProArtM")
        let spaced = ObservedDisplay(
            runtimeID: 4,
            evidence: DisplayEvidence(name: "Панель r", vendor: 1, model: 1, serial: 2, unit: 2, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        #expect(SlotNamer.proposals(for: [spaced])[4] == "правая")
    }
}

@Suite("Общие места одноимённых мониторов")
struct SharedSlotTests {
    /// Подключение мониторов нового тройного: левая и средняя — напрямую, второй вход средней и правая — через драйвер.
    private let links: [UInt32: DisplayConnection] = DisplayConnections.classify(Fixture.newTriple(), outputs: Fixture.newTripleOutputs)

    @Test("Монитор с тем же именем, что у запомненного и не подключённого, получает его место: «левая / средняя / правая», без «2»")
    func registrySlotSharedBySameName() {
        let proposals = SlotNamer.proposals(
            for: [Fixture.newLeft(), Fixture.newMiddle(), Fixture.newRight()], registry: Fixture.slots, connections: links)
        #expect(proposals[3] == "левая" && proposals[2] == "средняя" && proposals[6] == "правая", "\(proposals)")
        // И без сведений о подключении: соперников с тем же именем нет — место его.
        #expect(SlotNamer.proposals(for: [Fixture.newLeft()], registry: Fixture.slots)[3] == "левая")
    }

    @Test("Место запомненного монитора с другим именем не делится: номер")
    func notSharedByOtherName() {
        let other = ObservedDisplay(
            runtimeID: 8,
            evidence: DisplayEvidence(name: "Панель r", vendor: 1, model: 1, serial: 2, unit: 2, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        #expect(SlotNamer.proposals(for: [other], registry: Fixture.slots)[8] == "правая 2")
    }

    @Test("Место занято подключённым монитором — номер, даже при том же имени")
    func occupiedSlotNumbered() {
        // Прежняя средняя подключена и опознана: её место не отдаётся новой.
        let proposals = SlotNamer.proposals(for: [Fixture.newMiddle()], taken: ["средняя"], registry: Fixture.slots, connections: links)
        #expect(proposals[2] == "средняя 2")
    }

    @Test("Два одноимённых: место достаётся подключённому напрямую, второй вход через DisplayLink — с номером; порядок экранов не важен")
    func directWinsSharedSlot() {
        let rivals = [Fixture.phantom(), Fixture.newMiddle()]
        for displays in [rivals, rivals.reversed()] {
            let proposals = SlotNamer.proposals(for: displays, registry: Fixture.slots, connections: links)
            #expect(proposals[2] == "средняя", "напрямую — средняя: \(proposals)")
            #expect(proposals[5] == "средняя 2", "второй вход (номер блока меньше) — с номером: \(proposals)")
        }
    }

    @Test("Кто из одноимённых настоящий, не понять — оба с номерами, общего места не получает никто")
    func undecidableRivalsNumbered() {
        let rivals = [Fixture.phantom(), Fixture.newMiddle()]
        let cases: [[UInt32: DisplayConnection]] = [
            [:],
            [2: .unknown, 5: .unknown],
            [2: .direct, 5: .direct],
            [2: .driver, 5: .driver],
            [2: .direct, 5: .unknown],
        ]
        for connections in cases {
            let proposals = SlotNamer.proposals(for: rivals, registry: Fixture.slots, connections: connections)
            #expect(Set([proposals[2], proposals[5]]) == ["средняя 2", "средняя 3"], "\(connections): \(proposals)")
        }
    }

    @Test("Безымянный внешний чужого места не берёт никогда")
    func namelessNeverShares() {
        let oldNameless = ObservedDisplay(
            runtimeID: 9, evidence: DisplayEvidence(name: "", vendor: 5, model: 6, serial: 7, unit: 8, isBuiltin: false),
            isActive: true, bounds: .zero, mode: Fixture.panelMode(1920, 1080))
        let registry = Fixture.slots + [SlotAssignment(slot: "экран", key: oldNameless.key, ordinal: 0)]
        #expect(SlotNamer.proposals(for: [Fixture.unnamed()], registry: registry)[40] == "экран 2")
        // Встроенный (у него имени нет всегда) — исключение: новый ноутбук встаёт на место «ноутбук».
        var newLaptop = Fixture.builtin(id: 11)
        newLaptop.evidence.serial = 1
        #expect(SlotNamer.proposals(for: [newLaptop], registry: Fixture.slots)[11] == "ноутбук")
    }

    @Test("Номер не повторяет место реестра: «средняя 2» уже записана за другим монитором — следующий номер")
    func numberedNeverReusesRegistry() {
        let registry = Fixture.slots + [SlotAssignment(slot: "средняя 2", key: Fixture.phantom().key, ordinal: 0)]
        let proposals = SlotNamer.proposals(for: [Fixture.newMiddle()], taken: ["средняя"], registry: registry, connections: links)
        #expect(proposals[2] == "средняя 3")
        let rivals = SlotNamer.proposals(for: [Fixture.phantom(id: 7), Fixture.newMiddle()], registry: registry)
        #expect(Set([rivals[2], rivals[7]]) == ["средняя 3", "средняя 4"], "\(rivals)")
    }

    @Test("Общее место опознаётся по ключу: и новая, и прежняя средняя — «средняя», уверенно")
    func sharedSlotResolvesByKey() {
        let fresh = IdentityResolver.resolve(
            displays: [Fixture.builtin(), Fixture.newMiddle(), Fixture.newLeft(), Fixture.newRight()], assignments: Fixture.sharedSlots)
        #expect(fresh.map(\.slot) == ["ноутбук", "средняя", "левая", "правая"])
        #expect(fresh.allSatisfy { $0.tier == .uniqueKey && $0.confidence == .high })
        let former = IdentityResolver.resolve(displays: [Fixture.middle()], assignments: Fixture.sharedSlots)
        #expect(former.first?.slot == "средняя" && former.first?.confidence == .high)
        #expect(IdentityResolver.resolve(displays: [Fixture.phantom()], assignments: Fixture.sharedSlots).first?.slot == "средняя 2")
    }

    @Test("Оба монитора одного общего места подключены — место у более новой записи, при любом порядке экранов")
    func sharedSlotCollisionNewestWins() {
        let pair = [Fixture.middle(), Fixture.newMiddle()]
        for displays in [pair, pair.reversed()] {
            let results = IdentityResolver.resolve(displays: displays, assignments: Fixture.sharedSlots)
            let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.runtimeID, $0) })
            #expect(byID[2]?.slot == "средняя", "новая запись реестра побеждает: \(results.map(\.slot))")
            #expect(byID[4]?.slot == nil && byID[4]?.tier == .unknown)
        }
        // Правки владельца: при равных — тоже более новая.
        let first = DisplayOverride(slot: "слева", key: Fixture.twin(id: 5, unit: 1, origin: .zero).key, unit: 1)
        let second = DisplayOverride(slot: "слева", key: Fixture.twin(id: 6, unit: 2, origin: .zero).key, unit: 2)
        let twins = [Fixture.twin(id: 5, unit: 1, origin: .zero), Fixture.twin(id: 6, unit: 2, origin: CGPoint(x: 2560, y: 0))]
        for displays in [twins, twins.reversed()] {
            let results = IdentityResolver.resolve(displays: displays, assignments: [], overrides: [first, second])
            #expect(results.first { $0.runtimeID == 6 }?.slot == "слева")
            #expect(results.first { $0.runtimeID == 5 }?.slot == nil)
        }
    }
}
