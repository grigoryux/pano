import AppKit
import Darwin
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

@Suite("Чек-лист прав: тексты и кнопки по состояниям")
struct PermissionChecklistTests {
    @Test("Четыре состояния «Универсального доступа»: слово состояния, отметка, кнопки, главная кнопка")
    func fourStates() {
        func row(_ state: PermissionState, checking: Bool = false) -> PermissionRow {
            PermissionChecklist.rows(for: state, isChecking: checking)[0]
        }
        let unknown = row(.unknown)
        #expect(unknown.value == "Не проверено" && unknown.mark == .checking)
        #expect(unknown.actions == [.recheck] && unknown.primary == .recheck)

        let granted = row(.granted)
        #expect(granted.value == "Выдано" && granted.mark == .granted)
        #expect(granted.actions == [.recheck] && granted.primary == nil)

        let missing = row(.notGranted)
        #expect(missing.value == "Не выдано" && missing.mark == .missing)
        #expect(missing.actions == [.request, .openSettings] && missing.primary == .request)
        #expect(missing.detail.contains("«Выдать доступ…»"))

        let earlier = row(.grantedToEarlierBuild)
        #expect(earlier.value == "Выдано прежней сборке" && earlier.mark == .earlierBuild)
        #expect(earlier.actions == [.openSettings, .recheck] && earlier.primary == .openSettings)
        #expect(!earlier.actions.contains(.request), "залипшее право запросом не лечится: запрос не появится")
        #expect(earlier.detail.contains("выключите и включите снова"), "совет для залипшего права")
        #expect(earlier.detail.contains("Раньше право было выдано"), "не утверждает, будто переключатель включён: это может быть и не так")

        let checking = row(.notGranted, checking: true)
        #expect(checking.value == "Проверяю…" && checking.mark == .checking && checking.actions.isEmpty)
    }

    @Test("Вторая строка — «Запись экрана»: не нужна, без кнопок; идентификаторы строк различаются")
    func screenRecordingRow() {
        let rows = PermissionChecklist.rows(for: .granted)
        #expect(rows.count == 2)
        #expect(rows[1].id == PermissionChecklist.screenRecordingID && rows[1].mark == .notNeeded && rows[1].actions.isEmpty)
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test("Кнопка → команда: только «Выдать доступ…» ведёт к системному запросу")
    func actionsMapToCommands() {
        #expect(PermissionAction.request.command == .requestPermission)
        #expect(PermissionAction.openSettings.command == .openAccessibilitySettings)
        #expect(PermissionAction.recheck.command == .recheckPermission)
        #expect(PermissionAction.request.title == "Выдать доступ…")
        // Ни у одного состояния, кроме «не выдано», кнопки запроса нет.
        for state in PermissionState.allCases where state != .notGranted {
            #expect(!PermissionChecklist.rows(for: state)[0].actions.contains(.request), "\(state)")
        }
    }

    @Test("Ссылка на панель «Универсальный доступ» — настоящая системная")
    func settingsLink() {
        #expect(PermissionLinks.accessibilityPane.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        #expect(NSImage(systemSymbolName: "accessibility", accessibilityDescription: nil) != nil)
        #expect(NSImage(systemSymbolName: "rectangle.dashed.badge.record", accessibilityDescription: nil) != nil)
    }
}

@Suite("Тексты итогов действий")
struct ActionMessagesTests {
    @Test("Служба прислала свой текст — берём его, иначе обычная фраза с числом")
    func defaultsAndOverrides() {
        #expect(ActionMessages.text(for: .done(count: 4), subject: .layout).text == "Раскладка сохранена · 4 экрана")
        #expect(ActionMessages.text(for: .done(), subject: .layout).text == "Раскладка сохранена")
        #expect(ActionMessages.text(for: .done(count: 9), subject: .windows).text == "Окна сохранены · 9 окон")
        #expect(ActionMessages.text(for: .done(count: 1), subject: .undo).text == "Отменено · 1 окно")
        #expect(ActionMessages.text(for: .done(message: "сохранено в 15:30"), subject: .layout).text == "Сохранено в 15:30")
        #expect(ActionMessages.text(for: .nothingToDo, subject: .undo).text == "Отменять нечего")
        #expect(ActionMessages.text(for: .refused("набор неполный"), subject: .layout) == ("Набор неполный", .attention))
        #expect(ActionMessages.text(for: .failed("диск полон"), subject: .windows) == ("Не получилось с окнами: диск полон", .bad))
        #expect(ActionMessages.text(for: ActionResult(.failed), subject: .profile).text == "Не получилось удалить профиль")
    }

    @Test("Применение окон: настоящий и сухой прогон, все вернулись и не все")
    func applyWindows() {
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: true, planned: 9, moved: 0)) == ("Сдвинула бы 9 окон", .progress))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: true, planned: 0, moved: 0)).tone == .neutral)
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 9)) == ("Окна возвращены · 9 окон", .good))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 7, reasons: [PartialReason(.otherSpace, 2)]))
            == ("Вернула 7 окон из 9", .attention))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 0, moved: 0)).text == "Окна уже на местах")
    }

    @Test("Применение раскладки: готово, уже верна, отказ, ошибка")
    func applyLayout() {
        #expect(ActionMessages.applyLayout(.done()) == ("Раскладка применена", .good))
        #expect(ActionMessages.applyLayout(.nothingToDo) == ("Раскладка уже верна — менять нечего", .neutral))
        #expect(ActionMessages.applyLayout(.refused("нет правой панели")) == ("Нет правой панели", .attention))
        #expect(ActionMessages.applyLayout(.failed("macOS вернула своё")) == ("Не получилось применить: macOS вернула своё", .bad))
    }

    @Test("Надписи на кнопках, пока действие идёт")
    func activityTitles() {
        #expect(Activity.savingLayout.title == "Сохраняю…" && Activity.applyingWindows.title == "Применяю…")
        #expect(Activity.undoing.title == "Отменяю…" && Activity.previewing.title == "Считаю…" && Activity.deleting.title == "Удаляю…")
    }
}

@Suite("Профили: раскладка плюс окна по отпечатку набора")
struct ProfileRowTests {
    let now = MonitorFixtures.referenceNow
    let zone = MonitorFixtures.timeZone

    @Test("Склейка: профиль в работе первым, дальше от свежих к старым; окна подставляются по отпечатку")
    func merge() {
        let rows = ProfileRow.merge(display: Array(MonitorFixtures.profiles().reversed()), windows: MonitorFixtures.windowProfiles())
        #expect(rows.map(\.id) == ["9f3ac01b27d4", "2be8d5a90c11", "c4417e6d9a03"])
        #expect(rows[0].isCurrent && !rows[1].isCurrent)
        #expect(rows[0].windows?.pinnedCount == 9 && rows[2].windows?.lastGoodCount == 4)
        #expect(ProfileRow.merge(display: [], windows: MonitorFixtures.windowProfiles()).isEmpty, "окна без раскладки в список не попадают")
    }

    @Test("Подписи: число экранов, когда сохранено, что с окнами")
    func lines() {
        let rows = ProfileRow.merge(display: MonitorFixtures.profiles(), windows: MonitorFixtures.windowProfiles())
        #expect(rows[0].title == "4 экрана")
        #expect(rows[0].layoutLine(now: now, timeZone: zone) == "Раскладка сохранена сегодня в 15:30")
        #expect(rows[0].windowsLine(now: now, timeZone: zone) == "Окна: 9, закреплены сегодня в 15:31")
        #expect(rows[1].layoutLine(now: now, timeZone: zone) == "Раскладка сохранена вчера в 11:32")
        #expect(rows[2].title == "1 экран")
        #expect(rows[2].windowsLine(now: now, timeZone: zone) == "Окна: 4 (последний удачный снимок), 17.10 в 08:32")
        let bare = ProfileRow(id: "x", screens: [], savedAt: nil, isCurrent: false, windows: nil)
        #expect(bare.layoutLine(now: now, timeZone: zone) == "Раскладка сохранена")
        #expect(bare.windowsLine(now: now, timeZone: zone) == "Окон нет")
    }
}

@Suite("Настройки окна: в памяти и в файле")
struct SettingsStoreTests {
    @Test("По умолчанию автовосстановление выключено, паузы — стандартные")
    func defaults() {
        let values = AppSettingsValues()
        #expect(!values.autoRestore)
        #expect(values.tuning == RestoreTuning(settleSeconds: 3, settleAfterWakeSeconds: 6, unknownSetSeconds: 10, partialSetSeconds: 45))
    }

    @Test("Файл: записали — прочитали то же; версия схемы стоит в файле; права файла только владельцу")
    func fileRoundTrip() throws {
        let dir = TempDir()
        let store = JSONSettingsStore(url: dir.file("settings.json"))
        #expect(store.load() == AppSettingsValues(), "файла нет — умолчания")
        let values = AppSettingsValues(autoRestore: true, tuning: RestoreTuning(settleSeconds: 5, settleAfterWakeSeconds: 8, unknownSetSeconds: 12, partialSetSeconds: 60))
        store.save(values)
        #expect(JSONSettingsStore(url: dir.file("settings.json")).load() == values)
        let text = try String(contentsOf: dir.file("settings.json"), encoding: .utf8)
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(StoreFile.permissions(dir.file("settings.json")) == 0o600)
    }

    @Test("Битый файл откладывается в сторону, настройки возвращаются к умолчанию, а следующая запись ложится чисто")
    func corruptFile() throws {
        let dir = TempDir()
        try Data("{не json".utf8).write(to: dir.file("settings.json"))
        let store = JSONSettingsStore(url: dir.file("settings.json"))
        #expect(store.load() == AppSettingsValues())
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path)
        #expect(names.contains { $0.hasPrefix("settings.json.bad-") }, "битый файл отложен: \(names)")
        store.save(AppSettingsValues(autoRestore: true))
        #expect(JSONSettingsStore(url: dir.file("settings.json")).load().autoRestore)
    }

    @Test("Файл более новой версии читается, но не затирается")
    func newerSchemaIsReadOnly() throws {
        let dir = TempDir()
        let newer = #"{"schemaVersion": 7, "autoRestore": true, "tuning": {"settleSeconds": 9}, "future": [1, 2]}"#
        try Data(newer.utf8).write(to: dir.file("settings.json"))
        let store = JSONSettingsStore(url: dir.file("settings.json"))
        let loaded = store.load()
        #expect(loaded.autoRestore && loaded.tuning.settleSeconds == 9, "значения, которые знаем, прочитаны")
        store.save(AppSettingsValues(autoRestore: false))
        #expect(try String(contentsOf: dir.file("settings.json"), encoding: .utf8) == newer, "чужая версия не перезаписана")
    }

    @Test("Лишнего и недостающего в файле не боимся; значения за пределами полей подгоняются")
    func tolerantDecoding() throws {
        let partial = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"autoRestore": true}"#.utf8))
        #expect(partial.autoRestore && partial.tuning == .standard)
        let crazy = try JSONDecoder().decode(RestoreTuning.self, from: Data(#"{"settleSeconds": 9999, "partialSetSeconds": -4}"#.utf8))
        #expect(crazy.settleSeconds == 30 && crazy.partialSetSeconds == 10 && crazy.unknownSetSeconds == 10)
    }

    @Test("Паузы: у каждого поля подпись, пояснение, пределы и шаг")
    func tuningFields() {
        for field in RestoreTuning.Field.allCases {
            #expect(!field.title.isEmpty && !field.hint.isEmpty && field.step >= 1)
            #expect(field.range.contains(RestoreTuning.standard.value(field)), "стандартное значение внутри пределов: \(field)")
        }
        var tuning = RestoreTuning.standard
        tuning.set(.settleAfterWake, to: 1)
        #expect(tuning.settleAfterWakeSeconds == 2)
    }

    @Test("Настройки в памяти: что записали, то и читается")
    func memoryStore() {
        let store = MemorySettingsStore()
        store.save(AppSettingsValues(autoRestore: true))
        #expect(store.load().autoRestore)
    }
}

@Suite("Журнал из файла events.jsonl")
struct FileEventJournalTests {
    func write(_ count: Int, to url: URL, from start: Int = 0) {
        let log = JSONLEventLog(url: url, maxBytes: 5_000_000)
        for index in start..<(start + count) {
            log.record(LogEvent("display.reconfig", ["n": .int(index)], at: Date(timeIntervalSince1970: 1_760_000_000 + Double(index))))
        }
    }

    @Test("Последние N строк по порядку времени; битая и обрезанная строки пропускаются")
    func recentSkipsGarbage() async throws {
        let dir = TempDir()
        write(5, to: dir.file("events.jsonl"))
        let handle = try FileHandle(forWritingTo: dir.file("events.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("не json\n{\"kind\":\"обрезано".utf8))
        try handle.close()
        let journal = FileEventJournal(url: dir.file("events.jsonl"))
        let events = await journal.recent(limit: 3)
        #expect(events.map { $0.fields["n"] } == [.int(2), .int(3), .int(4)])
        #expect(await journal.recent(limit: 100).count == 5)
        #expect(await journal.recent(limit: 0).isEmpty)
    }

    @Test("Нет файла — пустой журнал, а не ошибка")
    func missingFile() async {
        let journal = FileEventJournal(url: TempDir().file("нет.jsonl"))
        #expect(await journal.recent(limit: 10).isEmpty)
    }

    @Test("Хвост большого файла: читается конец, обрезанная первая строка среза не мешает")
    func tailOfBigFile() async {
        let dir = TempDir()
        write(2_000, to: dir.file("events.jsonl"))
        let journal = FileEventJournal(url: dir.file("events.jsonl"), tailBytes: 8_192)
        let events = await journal.recent(limit: 50)
        #expect(events.count == 50)
        #expect(events.last?.fields["n"] == .int(1_999))
        #expect(events.first?.fields["n"] == .int(1_950))
    }

    @Test("Мало строк — добирает хвост прошлого файла (events.jsonl.1)")
    func readsRotatedFile() async {
        let dir = TempDir()
        write(5, to: dir.file("events.jsonl.1"))
        write(3, to: dir.file("events.jsonl"), from: 5)
        let events = await FileEventJournal(url: dir.file("events.jsonl")).recent(limit: 6)
        #expect(events.map { $0.fields["n"] } == [.int(2), .int(3), .int(4), .int(5), .int(6), .int(7)])
    }
}

@Suite("Новая версия поверх открытой программы (перенос из DeskOS)")
struct InstalledCopyTests {
    struct Fixture {
        let root: URL
        let bundle: URL
        let executable: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "monitor-copy-\(UUID().uuidString.prefix(8))")
            bundle = root.appending(path: "Monitor.app")
            executable = bundle.appending(path: "Contents/MacOS/Monitor")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("old".utf8).write(to: executable)
            try Self.info(version: "0.1.0", build: "73").write(to: bundle.appending(path: "Contents/Info.plist"))
        }

        static func info(version: String, build: String) throws -> Data {
            try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleShortVersionString": version, "CFBundleVersion": build], format: .xml, options: 0
            )
        }

        /// Как `install.sh`: новый пакет рядом и подмена одним переименованием.
        func swap(version: String, build: String) throws {
            let next = root.appending(path: ".next.app")
            let nextExecutable = next.appending(path: "Contents/MacOS/Monitor")
            try FileManager.default.createDirectory(at: nextExecutable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("new".utf8).write(to: nextExecutable)
            try Self.info(version: version, build: build).write(to: next.appending(path: "Contents/Info.plist"))
            let old = root.appending(path: ".old.app")
            #expect(rename(bundle.path, old.path) == 0)
            #expect(rename(next.path, bundle.path) == 0)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test("Тот же файл — обновления нет; подмена переименованием — есть, версия из Info.plist на диске")
    func swapIsSeen() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let held = open(fixture.executable.path, O_RDONLY)
        defer { close(held) }
        let copy = InstalledCopy(executable: fixture.executable, bundle: fixture.bundle)
        #expect(copy.update() == nil)
        try fixture.swap(version: "0.1.0", build: "75")
        #expect(copy.update() == InstalledUpdate(version: "0.1.0 (75)"))
    }

    @Test("Файла нет (перенесли, удалили, идёт подмена) — не «обновлено»: перезапуск открыл бы пустой путь")
    func missingFileIsNotUpdate() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let copy = InstalledCopy(executable: fixture.executable, bundle: fixture.bundle)
        try FileManager.default.moveItem(at: fixture.bundle, to: fixture.root.appending(path: "moved.app"))
        #expect(copy.update() == nil)
    }

    @Test("Info.plist не читается — подмена всё равно видна, версия неизвестна")
    func unreadableVersion() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let held = open(fixture.executable.path, O_RDONLY)
        defer { close(held) }
        let copy = InstalledCopy(executable: fixture.executable, bundle: fixture.bundle)
        try fixture.swap(version: "0.1.0", build: "76")
        try Data("не plist".utf8).write(to: fixture.bundle.appending(path: "Contents/Info.plist"))
        #expect(copy.update() == InstalledUpdate(version: nil))
    }
}

/// Помощник перезапуска на подставном `open`, который записывает свои аргументы в файл, и подставной «программе» — `sleep`.
/// Настоящий `open` и настоящая программа не трогаются.
@Suite("Перезапуск после обновления (перенос из DeskOS)", .serialized, .timeLimit(.minutes(1)))
struct RelaunchTests {
    @Test("Путь пакета — отдельным аргументом, не в тексте скрипта")
    func argumentsKeepPathOutOfScript() {
        let bundle = "/Applications/Monitor Мой.app"
        let argv = Relaunch.arguments(pid: 42, bundle: bundle, ticks: 10, opener: "/usr/bin/open")
        #expect(argv[0] == "/bin/sh" && argv[1] == "-c")
        #expect(!argv[2].contains(bundle))
        #expect(Array(argv[3...]) == ["monitor-relaunch", "42", bundle, "10", "/usr/bin/open"])
    }

    /// Подставной `open` лежит в папке теста и пишет аргументы в `opened`.
    func opener(in dir: TempDir) throws -> String {
        let path = dir.file("open")
        try Data("#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(dir.file("opened").path)'\n".utf8).write(to: path)
        chmod(path.path, 0o755)
        return path.path
    }

    func program(seconds: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = [seconds]
        try process.run()
        return process
    }

    func wait(seconds: Double = 8, until done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test("Ждёт выхода копии и открывает ровно этот пакет — с кириллицей и пробелом в пути")
    func waitsThenOpens() async throws {
        let dir = TempDir()
        let opener = try opener(in: dir)
        let program = try program(seconds: "1")
        let bundle = dir.url.path + "/Монитор Тест.app"
        try Relaunch.start(bundle: bundle, pid: program.processIdentifier, ticks: 50, opener: opener)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!FileManager.default.fileExists(atPath: dir.file("opened").path), "пока копия жива — не открывать")
        try await wait { !program.isRunning }
        try await wait { FileManager.default.fileExists(atPath: dir.file("opened").path) }
        #expect((try? String(contentsOf: dir.file("opened"), encoding: .utf8)) == bundle + "\n")
    }

    @Test("Копия не закрылась за срок — помощник уходит и ничего не открывает")
    func givesUpWithoutOpening() async throws {
        let dir = TempDir()
        let opener = try opener(in: dir)
        let program = try program(seconds: "5")
        try Relaunch.start(bundle: dir.url.path + "/Монитор.app", pid: program.processIdentifier, ticks: 3, opener: opener)
        try await Task.sleep(for: .milliseconds(1500))
        program.terminate()
        try await wait { !program.isRunning }
        try await Task.sleep(for: .milliseconds(1200))
        #expect(!FileManager.default.fileExists(atPath: dir.file("opened").path))
    }
}

@Suite("Подставные службы: поток состояний", .timeLimit(.minutes(1)))
struct FakesTests {
    @Test("Подписчик первым получает текущее значение, дальше — каждое изменение по порядку")
    func currentFirstThenChanges() async {
        let fake = FakeDisplayControl(state: DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true))
        var iterator = fake.stateUpdates().makeAsyncIterator()
        #expect(await iterator.next()?.status == .idle)
        fake.emit(DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true))
        #expect(await iterator.next()?.status == .noProfile)
        // Новый подписчик после изменений получает уже свежее.
        var late = fake.stateUpdates().makeAsyncIterator()
        #expect(await late.next()?.status == .noProfile)
    }

    @Test("Ворота: пока закрыты — ждут, открыли — отпускают всех сразу")
    func gate() async {
        let gate = Gate()
        async let first: Void = gate.wait()
        async let second: Void = gate.wait()
        try? await Task.sleep(for: .milliseconds(20))
        await gate.open()
        await first
        await second
        await gate.wait()
    }
}
