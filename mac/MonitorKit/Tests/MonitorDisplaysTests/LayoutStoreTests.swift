import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

@Suite("Хранилище раскладок")
struct LayoutStoreTests {
    private func makeStore(_ dir: TempDirectory, sink: any EventSink = NullEventSink()) -> LayoutStore {
        LayoutStore(url: dir.file("layouts.json"), sink: sink, now: { Date(timeIntervalSince1970: 1_760_000_000) })
    }

    @Test("Первый запуск: файла нет, профилей нет, автоприменение выключено")
    func freshStart() async {
        let dir = TempDirectory()
        let store = makeStore(dir)
        let state = await store.load()
        #expect(state == .fresh)
        let document = await store.document
        #expect(document.profiles.isEmpty && !document.autoApply && !document.isReadOnly)
    }

    @Test("«Сохранить текущую раскладку» заводит места, профиль и переживает перезапуск")
    func saveCreatesSlotsAndProfile() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let profile = try await store.saveCurrent(snapshot: Fixture.good())
        #expect(profile.name == "Набор: 4 экр.")
        #expect(profile.layouts.map(\.slot) == ["левая", "ноутбук", "правая", "средняя"])
        #expect(profile.layouts.first { $0.slot == "ноутбук" }?.isMain == true)
        #expect(profile.layouts.first { $0.slot == "правая" }?.origin == CGPoint(x: 2056, y: -1421))
        #expect(profile.fingerprint == DisplaySetFingerprint.make(for: Fixture.good().displays))

        let reopened = makeStore(dir)
        #expect(await reopened.load() == .loaded)
        let document = await reopened.document
        #expect(document.profiles == [profile])
        #expect(Set(document.assignments.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"])
        #expect(!document.autoApply, "автоприменение по умолчанию выключено")
    }

    @Test("Повторное сохранение для того же набора обновляет профиль: тот же номер и имя, новые положения; места не меняются")
    func saveAgainUpdatesSameProfile() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let first = try await store.saveCurrent(name: "Дом", snapshot: Fixture.good(rightID: 10))
        // Другой номер у DisplayLink-панели и сдвинутая средняя: тот же набор по отпечатку.
        let changed = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(), Fixture.middle(origin: CGPoint(x: 100, y: -1280)), Fixture.right(id: 22)],
            mainID: 1)
        let second = try await store.saveCurrent(snapshot: changed)
        #expect(second.id == first.id && second.name == "Дом")
        #expect(second.layouts.first { $0.slot == "средняя" }?.origin == CGPoint(x: 100, y: -1280))
        let document = await store.document
        #expect(document.profiles.count == 1)
        #expect(document.assignments.count == 4, "реестр мест не размножился")
    }

    @Test("Другой набор экранов — отдельный профиль; ноутбук опознаётся тем же местом")
    func anotherSetIsAnotherProfile() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        try await store.saveCurrent(name: "Дом", snapshot: Fixture.good())
        let laptopAndLeft = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left()], mainID: 1)
        let second = try await store.saveCurrent(name: "Поездка", snapshot: laptopAndLeft)
        let document = await store.document
        #expect(document.profiles.count == 2)
        #expect(second.layouts.map(\.slot) == ["левая", "ноутбук"])
        #expect(document.assignments.count == 4)
    }

    @Test("Нет активных экранов — сохранять нечего")
    func nothingToSave() async {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(active: false)], mainID: nil)
        await #expect(throws: LayoutStore.StoreError.noDisplays) { try await store.saveCurrent(snapshot: snapshot) }
    }

    @Test("Переименование и удаление профиля; неизвестный профиль — ошибка")
    func renameAndDelete() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let profile = try await store.saveCurrent(snapshot: Fixture.good())
        try await store.rename(profile: profile.id, to: "Рабочий стол")
        #expect(await store.document.profiles.first?.name == "Рабочий стол")
        await #expect(throws: LayoutStore.StoreError.unknownProfile) { try await store.rename(profile: UUID(), to: "x") }
        try await store.delete(profile: profile.id)
        #expect(await store.document.profiles.isEmpty)
        let reopened = makeStore(dir)
        await reopened.load()
        #expect(await reopened.document.profiles.isEmpty)
    }

    @Test("Автоприменение включается явно и сохраняется")
    func autoApplyToggle() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        try await store.setAutoApply(true)
        let reopened = makeStore(dir)
        await reopened.load()
        #expect(await reopened.document.autoApply)
    }

    @Test("Битый файл откладывается в сторону, начало с чистого листа с выключенным автоприменением; дальше пишется чисто")
    func corruptFileIsMovedAside() async throws {
        let dir = TempDirectory()
        try Data("{ не json".utf8).write(to: dir.file("layouts.json"))
        let store = makeStore(dir)
        guard case .corruptMovedAside(let moved) = await store.load() else {
            Issue.record("ожидалось .corruptMovedAside")
            return
        }
        #expect(moved != nil)
        let document = await store.document
        #expect(document.profiles.isEmpty && !document.autoApply)
        try await store.saveCurrent(snapshot: Fixture.good())
        let reopened = makeStore(dir)
        await reopened.load()
        #expect(await reopened.document.profiles.count == 1, "после битого файла запись легла чисто")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names.contains { $0.hasPrefix("layouts.json.bad-") })
    }

    @Test("Битый основной файл при целой копии .bak — берётся копия")
    func recoversFromBackup() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let first = try await store.saveCurrent(name: "Дом", snapshot: Fixture.good())
        try await store.setAutoApply(true)  // вторая запись (значение меняется): прежнее содержимое уходит в .bak
        try Data("мусор".utf8).write(to: dir.file("layouts.json"))
        let reopened = makeStore(dir)
        #expect(await reopened.load() == .recoveredFromBackup)
        #expect(await reopened.document.profiles == [first])
    }

    @Test("Файл от более новой версии читается, но не пишется и не откладывается")
    func newerSchemaIsReadOnly() async throws {
        let dir = TempDirectory()
        let url = dir.file("layouts.json")
        let future = Data(#"{"schemaVersion": 99, "profiles": [], "assignments": [], "overrides": [], "autoApply": true, "новое": 1}"#.utf8)
        try future.write(to: url)
        let store = makeStore(dir)
        #expect(await store.load() == .readOnlyNewerSchema(99))
        let document = await store.document
        #expect(document.isReadOnly)
        await #expect(throws: LayoutStore.StoreError.readOnly) { try await store.saveCurrent(snapshot: Fixture.good()) }
        await #expect(throws: LayoutStore.StoreError.readOnly) { try await store.setAutoApply(false) }
        #expect(try Data(contentsOf: url) == future, "чужой файл не тронут")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names == ["layouts.json"])
    }

    @Test("Загрузка и сохранение попадают в журнал без имён приложений")
    func eventsAreLogged() async throws {
        let dir = TempDirectory()
        let log = MemoryEventLog()
        let store = makeStore(dir, sink: log)
        await store.load()
        try await store.saveCurrent(snapshot: Fixture.good())
        #expect(log.kinds() == ["layout.load", "layout.saved"])
        #expect(log.events.last?.fields["displays"] == .int(4))
        #expect(log.events.last?.fields["new_slots"] == .int(4))
    }

    @Test("Ручная правка близнецов запоминается: одна запись на место")
    func overrideIsStored() async throws {
        let dir = TempDirectory()
        let store = makeStore(dir)
        await store.load()
        let key = Fixture.left().key
        try await store.setOverride(DisplayOverride(slot: "левая", key: key, unit: 1))
        try await store.setOverride(DisplayOverride(slot: "левая", key: key, unit: 2))
        let reopened = makeStore(dir)
        await reopened.load()
        #expect(await reopened.document.overrides == [DisplayOverride(slot: "левая", key: key, unit: 2)])
    }

    @Test("Настройка раньше первого чтения файла не затирает сохранённые раскладки пустым документом")
    func settingBeforeLoadKeepsProfiles() async throws {
        let dir = TempDirectory()
        let first = makeStore(dir)
        await first.load()
        let saved = try await first.saveCurrent(name: "Дом", snapshot: Fixture.good())
        // Новый запуск: окно успело прислать «автовосстановление», пока слой экранов ещё не читал файл.
        let second = makeStore(dir)
        try await second.setAutoApply(true)
        let live = await second.current()
        #expect(live.profiles == [saved] && live.autoApply)
        let reopened = makeStore(dir)
        await reopened.load()
        let onDisk = await reopened.document
        #expect(onDisk.profiles == [saved], "профиль на месте")
        #expect(onDisk.assignments.count == 4, "реестр мест на месте")
        #expect(onDisk.autoApply)
    }

    @Test("Сохранение раньше первого чтения тоже не теряет прежние профили")
    func savingBeforeLoadKeepsProfiles() async throws {
        let dir = TempDirectory()
        let first = makeStore(dir)
        await first.load()
        try await first.saveCurrent(name: "Дом", snapshot: Fixture.good())
        let second = makeStore(dir)
        let laptopAndLeft = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left()], mainID: 1)
        try await second.saveCurrent(name: "Поездка", snapshot: laptopAndLeft)
        #expect(await second.document.profiles.map(\.name).sorted() == ["Дом", "Поездка"])
    }

    @Test("То же значение автоприменения файл не переписывает и в журнал не пишется")
    func sameAutoApplyIsNotWritten() async throws {
        let dir = TempDirectory()
        let log = MemoryEventLog()
        let store = makeStore(dir, sink: log)
        try await store.setAutoApply(false)
        #expect(!log.kinds().contains("layout.auto_apply"))
        #expect(!FileManager.default.fileExists(atPath: dir.file("layouts.json").path), "значение не менялось — файл не создан")
        try await store.setAutoApply(true)
        #expect(log.kinds().contains("layout.auto_apply"))
        #expect(FileManager.default.fileExists(atPath: dir.file("layouts.json").path))
    }

    @Test("Повреждённый файл, прочитанный раньше запуска слоя, остаётся отмеченным повреждённым")
    func corruptStateSurvivesEarlyRead() async throws {
        let dir = TempDirectory()
        try Data("{не json".utf8).write(to: dir.file("layouts.json"))
        let store = makeStore(dir)
        try await store.setAutoApply(true)  // первое чтение случилось здесь: файл отложен в сторону
        guard case .corruptMovedAside = await store.loadState else {
            Issue.record("ожидалось .corruptMovedAside, а вышло \(await store.loadState)")
            return
        }
        _ = await store.current()
        guard case .corruptMovedAside = await store.loadState else {
            Issue.record("второе обращение не должно перечитывать файл и терять след повреждения")
            return
        }
    }
}

@Suite("Хранилище раскладок: новый тройной монитор и общие места")
struct SharedSlotStoreTests {
    private func makeStore(_ dir: TempDirectory) -> LayoutStore {
        LayoutStore(url: dir.file("layouts.json"), now: { Date(timeIntervalSince1970: 1_760_000_000) })
    }

    /// Файл владельца до 07.11.2026: реестр «ноутбук / левая / средняя / правая» прежних панелей и одна раскладка (она же — вторым).
    private func ownersStore(_ dir: TempDirectory) throws -> (LayoutStore, DisplayProfile) {
        let old = Fixture.profile()
        try JSONStore<LayoutDocument>(url: dir.file("layouts.json")).save(LayoutDocument(assignments: Fixture.slots, profiles: [old]))
        return (makeStore(dir), old)
    }

    private let links = DisplayConnections.classify(Fixture.newTriple(), outputs: Fixture.newTripleOutputs)

    @Test("«Запомнить» на новом тройном: места прежние — ноутбук, левая, средняя, правая; второй вход — «средняя 2»; старое не тронуто")
    func newTripleSharesPlaceNames() async throws {
        let dir = TempDirectory()
        let (store, old) = try ownersStore(dir)
        let profile = try await store.saveCurrent(snapshot: Fixture.newTripleSnapshot(), connections: links)
        let byID = Dictionary(uniqueKeysWithValues: Fixture.newTriple().map { display in
            (display.runtimeID, profile.layouts.first { $0.key == display.key }?.slot)
        })
        #expect(byID[1] == "ноутбук" && byID[3] == "левая" && byID[2] == "средняя" && byID[6] == "правая", "\(byID)")
        #expect(byID[5] == "средняя 2", "второй вход средней через DisplayLink — с номером")
        let document = await store.document
        #expect(document.profiles.count == 2)
        #expect(document.profiles.first == old, "прежняя раскладка как была")
        #expect(Array(document.assignments.prefix(4)) == Fixture.slots, "прежние записи реестра не переименованы")
        #expect(document.assignments.count == 8)
    }

    @Test("Оба монитора одного места подключены — «Запомнить» отказывает с названием места, файл не тронут")
    func collisionRefusedFileUntouched() async throws {
        let dir = TempDirectory()
        let (store, _) = try ownersStore(dir)
        try await store.saveCurrent(snapshot: Fixture.newTripleSnapshot(), connections: links)
        let before = try Data(contentsOf: dir.file("layouts.json"))
        let documentBefore = await store.document
        // Прежняя средняя подключена вместе с новой: место «средняя» у более новой записи, у прежней его нет.
        let both = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(), Fixture.newMiddle(), Fixture.middle(id: 9, origin: CGPoint(x: 2248, y: -1280))],
            mainID: 1)
        await #expect(throws: LayoutStore.StoreError.slotCollision("средняя")) {
            try await store.saveCurrent(snapshot: both, connections: [1: .direct, 2: .direct, 9: .direct])
        }
        #expect(try Data(contentsOf: dir.file("layouts.json")) == before, "файл не тронут")
        #expect(await store.document == documentBefore)
        #expect(ModeChangeLog.storeLabel(.slotCollision("средняя")) == "slot_collision", "в журнал — метка, без имени места")
    }

    @Test("Один экран — одна запись реестра: повторные «Запомнить» и возврат прежнего набора записей не размножают")
    func noDuplicateKeyOrdinal() async throws {
        let dir = TempDirectory()
        let (store, old) = try ownersStore(dir)
        try await store.saveCurrent(snapshot: Fixture.newTripleSnapshot(), connections: links)
        try await store.saveCurrent(snapshot: Fixture.newTripleSnapshot(), connections: links)
        let oldAgain = try await store.saveCurrent(snapshot: Fixture.good())
        #expect(oldAgain.id == old.id, "прежний набор — прежняя раскладка")
        #expect(Set(oldAgain.layouts.map { "\($0.key)=\($0.slot)" }) == Set(old.layouts.map { "\($0.key)=\($0.slot)" }), "и прежние места")
        try await store.saveCurrent(snapshot: Fixture.newTripleSnapshot())
        let assignments = await store.document.assignments
        let pairs = assignments.map { "\($0.key)#\($0.ordinal)" }
        #expect(Set(pairs).count == pairs.count, "у каждого экрана одна запись: \(pairs)")
        #expect(assignments.count == 8)
    }

    @Test("Видеоповтор в раскладку и реестр не попадает: запомнены четыре экрана рабочего стола")
    func mirrorNotSaved() async throws {
        let dir = TempDirectory()
        let (store, _) = try ownersStore(dir)
        let hidden = Fixture.newTripleSnapshot(phantomMirrorOf: Fixture.newMiddle().runtimeID, phantomNamed: false)
        let profile = try await store.saveCurrent(snapshot: hidden, connections: DisplayConnections.classify(hidden.displays, outputs: Fixture.newTripleOutputs))
        #expect(Set(profile.layouts.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"])
        #expect(profile.fingerprint == DisplaySetFingerprint.make(for: hidden.active))
        let assignments = await store.document.assignments
        #expect(!assignments.contains { $0.key.sameHardware(as: Fixture.phantom().key) }, "у повтора записи нет")
    }
}

@Suite("Хранилище раскладок: схема 2 и решения о вторых входах")
struct DuplicateStoreTests {
    private func makeStore(_ dir: TempDirectory, sink: any EventSink = NullEventSink()) -> LayoutStore {
        LayoutStore(url: dir.file("layouts.json"), sink: sink, now: { Date(timeIntervalSince1970: 1_760_000_000) })
    }

    /// Файл владельца в том виде, в каком его пишут сборки до 07.11.2026 (схема 1, 22.10.2026): те же ключи и вид значений (положение —
    /// парой чисел, время — ISO 8601), ноутбук и прежние панели; решений о вторых входах в нём нет.
    private static let ownersSchemaOne = #"""
    {
      "assignments" : [
        { "key" : { "model" : 41041, "name" : "", "serial" : 4251086178, "vendor" : 1552 }, "ordinal" : 0, "slot" : "ноутбук" },
        { "key" : { "model" : 7476, "name" : "TriFold-L", "serial" : 3, "vendor" : 2533 }, "ordinal" : 0, "slot" : "левая" },
        { "key" : { "model" : 7476, "name" : "TriFold-M", "serial" : 3, "vendor" : 2533 }, "ordinal" : 0, "slot" : "средняя" },
        { "key" : { "model" : 7476, "name" : "TriFold-R", "serial" : 156, "vendor" : 2533 }, "ordinal" : 0, "slot" : "правая" }
      ],
      "autoApply" : true,
      "overrides" : [

      ],
      "profiles" : [
        {
          "fingerprint" : "6c7d6c77000b9f3ac01b27d42be8d5a90c11c4417e6d9a035a0c6f1e2b6d4f57",
          "id" : "5A0C6F1E-2B6D-4F57-9C51-7D9A2E4B8C10",
          "layouts" : [
            {
              "isMain" : false, "key" : { "model" : 7476, "name" : "TriFold-L", "serial" : 3, "vendor" : 2533 },
              "mode" : { "height" : 1280, "hz" : 60, "pixelHeight" : 1280, "pixelWidth" : 2048, "width" : 2048 },
              "ordinal" : 0, "origin" : [ -2048, -1280 ], "slot" : "левая"
            },
            {
              "isMain" : true, "key" : { "model" : 41041, "name" : "", "serial" : 4251086178, "vendor" : 1552 },
              "mode" : { "height" : 1329, "hz" : 120, "pixelHeight" : 2658, "pixelWidth" : 4112, "width" : 2056 },
              "ordinal" : 0, "origin" : [ 0, 0 ], "slot" : "ноутбук"
            },
            {
              "isMain" : false, "key" : { "model" : 7476, "name" : "TriFold-R", "serial" : 156, "vendor" : 2533 },
              "mode" : { "height" : 1600, "hz" : 60, "pixelHeight" : 1600, "pixelWidth" : 2560, "width" : 2560 },
              "ordinal" : 0, "origin" : [ 2056, -1421 ], "slot" : "правая"
            },
            {
              "isMain" : false, "key" : { "model" : 7476, "name" : "TriFold-M", "serial" : 3, "vendor" : 2533 },
              "mode" : { "height" : 1280, "hz" : 60, "pixelHeight" : 1280, "pixelWidth" : 2048, "width" : 2048 },
              "ordinal" : 0, "origin" : [ 0, -1280 ], "slot" : "средняя"
            }
          ],
          "name" : "Набор: 4 экр.",
          "savedAt" : "2026-10-22T07:21:14Z"
        }
      ],
      "schemaVersion" : 1
    }
    """#

    @Test("Файл владельца схемы 1 читается как есть (решений нет), не откладывается битым; следующая запись — схема 2 с «duplicates», прежнее на месте")
    func schemaOneFileLoadsAndUpgrades() async throws {
        let dir = TempDirectory()
        let url = dir.file("layouts.json")
        try Data(Self.ownersSchemaOne.utf8).write(to: url)
        let store = makeStore(dir)
        #expect(await store.load() == .loaded)
        let document = await store.document
        #expect(document.schemaVersion == 1 && !document.isReadOnly && document.duplicates.isEmpty)
        #expect(document.assignments.count == 4 && document.profiles.count == 1 && document.autoApply)
        let profile = try #require(document.profiles.first)
        #expect(ProfileMatcher.match(snapshot: Fixture.good(), document: document) == .complete(profile), "прежний набор узнаётся по-прежнему")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path) == ["layouts.json"], "ничего не отложено как битое")

        try await store.setDuplicateDecision(Fixture.hidePhantom())
        let written = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(written["schemaVersion"] as? Int == LayoutDocument.currentSchema && LayoutDocument.currentSchema == 2)
        #expect((written["duplicates"] as? [Any])?.count == 1)
        let reopened = makeStore(dir)
        #expect(await reopened.load() == .loaded)
        let after = await reopened.document
        #expect(after.duplicates == [Fixture.hidePhantom()])
        #expect(after.profiles == document.profiles && after.assignments == document.assignments && after.autoApply, "раскладка и реестр мест на месте")
        #expect(LayoutStore.peek(url: dir.file("layouts.json.bak"))?.schemaVersion == 1, "копия прежнего файла — как была")
    }

    @Test("Файл без поля схемы 1 — по-прежнему битый: откладывается в сторону, а не читается пустым листом")
    func missingSchemaOneFieldIsStillCorrupt() async throws {
        let dir = TempDirectory()
        try Data(#"{"schemaVersion": 1, "assignments": [], "overrides": [], "autoApply": true}"#.utf8).write(to: dir.file("layouts.json"))
        guard case .corruptMovedAside = await makeStore(dir).load() else {
            Issue.record("файл без «profiles» должен считаться битым")
            return
        }
    }

    @Test("Решение о втором входе запоминается и переживает перезапуск; новое о том же втором входе заменяет прежнее; в журнал — только метка")
    func decisionPersistsAndReplaces() async throws {
        let dir = TempDirectory()
        let log = MemoryEventLog()
        let store = makeStore(dir, sink: log)
        await store.load()
        try await store.setDuplicateDecision(Fixture.hidePhantom())
        try await store.setDuplicateDecision(Fixture.hidePhantom(false))
        let other = DuplicateDecision(duplicate: Fixture.newRight().key, original: Fixture.newLeft().key, hide: true, decidedAt: Date(timeIntervalSince1970: 5))
        try await store.setDuplicateDecision(other)
        let reopened = makeStore(dir)
        await reopened.load()
        #expect(await reopened.document.duplicates == [Fixture.hidePhantom(false), other], "по одному решению на второй вход")
        let decided = log.events.filter { $0.kind == "display.duplicate" }
        #expect(decided.map(\.fields) == [["decision": .string("hide")], ["decision": .string("other")], ["decision": .string("hide")]])

        // Файл от более новой версии — только чтение: решение не записать, файл не тронут.
        let future = TempDirectory()
        let newer = Data(#"{"schemaVersion": 3, "profiles": [], "assignments": [], "overrides": [], "autoApply": false, "duplicates": []}"#.utf8)
        try newer.write(to: future.file("layouts.json"))
        let readOnly = makeStore(future)
        await #expect(throws: LayoutStore.StoreError.readOnly) { try await readOnly.setDuplicateDecision(Fixture.hidePhantom()) }
        #expect(try Data(contentsOf: future.file("layouts.json")) == newer)
    }

    @Test("«Запомнить», когда macOS снова показала спрятанный второй вход: его в раскладке и реестре нет, отпечаток — как при спрятанном")
    func visibleRememberedDuplicateIsNotSaved() async throws {
        let dir = TempDirectory()
        try JSONStore<LayoutDocument>(url: dir.file("layouts.json")).save(LayoutDocument(assignments: Fixture.slots, duplicates: [Fixture.hidePhantom()]))
        let store = makeStore(dir)
        let profile = try await store.saveCurrent(
            snapshot: Fixture.newTripleSnapshot(), connections: DisplayConnections.classify(Fixture.newTriple(), outputs: Fixture.newTripleOutputs))
        #expect(Set(profile.layouts.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"], "\(profile.layouts.map(\.slot))")
        #expect(profile.fingerprint == DisplaySetFingerprint.make(for: Fixture.newTriple(phantomMirrorOf: 2, phantomNamed: false)))
        #expect(!(await store.document.assignments.contains { $0.key == Fixture.phantom().key }), "у второго входа места нет")
    }
}
