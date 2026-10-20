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
