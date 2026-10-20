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
