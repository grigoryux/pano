import Foundation
import MonitorCore
import Testing
@testable import MonitorMac

// ═══════════════════════════════════════════════════════════════════════════════
// Замена прежней фоновой программы «10 из 9» — во ВРЕМЕННОЙ «домашней» папке и с подставным launchctl. Настоящая задача владельца
// (`~/Library/LaunchAgents/agency.uxcode.pointer-speed.plist`) и настоящая служба launchd здесь не трогаются: тесты ничего не
// останавливают и не переносят на этом Mac.
// ═══════════════════════════════════════════════════════════════════════════════

/// Временный «дом» и папка данных PANO, подставной launchctl: что ему сказали и что он отвечает.
private final class LegacyWorld: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appending(path: "monitor-legacy-agent-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    var home: URL { root.appending(path: "home", directoryHint: .isDirectory) }
    var folder: URL { root.appending(path: "data", directoryHint: .isDirectory) }
    var plist: URL { home.appending(path: "Library/LaunchAgents/\(LegacyPointerAgent.label).plist") }
    var backup: URL { folder.appending(path: "pointer-legacy-agent.plist.disabled") }
    var executable: String { home.appending(path: "Library/Application Support/\(LegacyPointerAgent.label)/ptrtool").path }
    var service: String { "gui/\(getuid())/\(LegacyPointerAgent.label)" }

    /// Что сказали launchctl, по порядку (аргументы одной строкой).
    var calls: [String] = []
    /// Ответы по порядку; кончились — `fallback`. Ошибка — launchctl не запустился.
    var answers: [Result<Int32, any Error>] = []
    var fallback: Int32 = 113

    init() { try? FileManager.default.createDirectory(at: home.appending(path: "Library/LaunchAgents"), withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func writePlist(label: String = LegacyPointerAgent.label, arguments: [String]? = nil, to url: URL? = nil) throws {
        let object: [String: Any] = ["Label": label, "ProgramArguments": arguments ?? [executable, "sync"], "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0).write(to: url ?? plist)
    }

    func agent() -> LegacyPointerAgent {
        LegacyPointerAgent(home: home, folder: folder) { [self] arguments in
            calls.append(arguments.joined(separator: " "))
            guard !answers.isEmpty else { return fallback }
            return try answers.removeFirst().get()
        }
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}

@Suite("Прежняя фоновая программа: замена")
struct LegacyPointerAgentTests {
    private let world = LegacyWorld()

    @Test("Ничего не стоит — замена ничего не делает и launchctl не зовёт")
    func nothingInstalled() throws {
        let agent = world.agent()
        #expect(!agent.isInstalled)
        try agent.retire()
        #expect(world.calls.isEmpty && !world.exists(world.backup))
    }

    @Test("Наша задача загружена: файл уходит в папку данных PANO, задача выгружается, проверка подтверждает")
    func retireLoaded() throws {
        try world.writePlist()
        world.answers = [.success(0), .success(0), .success(113)]  // print: загружена; bootout; print: уже нет
        let agent = world.agent()
        #expect(agent.isInstalled)
        try agent.retire()
        #expect(world.calls == ["print \(world.service)", "bootout \(world.service)", "print \(world.service)"])
        #expect(!agent.isInstalled && !world.exists(world.plist), "во «Входе» её больше нет — при следующем входе не запустится")
        #expect(world.exists(world.backup), "копия лежит в папке данных PANO: вернуть можно")
    }

    @Test("Задача не загружена (print говорит «нет»): файл переносится, выгружать нечего")
    func retireNotLoaded() throws {
        try world.writePlist()
        let agent = world.agent()  // ответ по умолчанию 113 — службы нет
        try agent.retire()
        #expect(world.calls == ["print \(world.service)"])
        #expect(!world.exists(world.plist) && world.exists(world.backup))
    }

    @Test("Чужая задача под тем же именем (другая команда) — отказ, файл и launchd не тронуты")
    func foreignPlist() throws {
        try world.writePlist(arguments: ["/usr/local/bin/other", "run"])
        let agent = world.agent()
        #expect(throws: PointerSpeedFailure.legacyForeign) { try agent.retire() }
        #expect(world.exists(world.plist) && !world.exists(world.backup) && world.calls.isEmpty)
    }

    @Test("Файл с чужой меткой и не файл списка свойств — тоже отказ")
    func foreignLabelAndGarbage() throws {
        try world.writePlist(label: "com.example.other")
        #expect(throws: PointerSpeedFailure.legacyForeign) { try world.agent().retire() }
        try Data("не plist".utf8).write(to: world.plist)
        #expect(throws: PointerSpeedFailure.legacyForeign) { try world.agent().retire() }
        #expect(world.exists(world.plist) && world.calls.isEmpty)
    }

    @Test("Выгрузка не подействовала (после неё задача всё ещё есть) — файл возвращается на место, отказ словами")
    func bootoutDoesNotStick() throws {
        try world.writePlist()
        world.answers = [.success(0), .success(0), .success(0)]
        let agent = world.agent()
        #expect(throws: PointerSpeedFailure.legacyStuck) { try agent.retire() }
        #expect(world.exists(world.plist) && !world.exists(world.backup), "всё как было")
    }

    @Test("launchctl не запустился или завис — файл возвращается на место")
    func launchctlFails() throws {
        try world.writePlist()
        world.answers = [.failure(PointerSpeedFailure.legacyStuck)]
        #expect(throws: PointerSpeedFailure.legacyStuck) { try world.agent().retire() }
        #expect(world.exists(world.plist) && !world.exists(world.backup))
    }

    @Test("Файл убирается ПОСЛЕ выгрузки: не вышло убрать файл (в папке данных нельзя писать) — задача уже выгружена, а файл на месте, и PANO её по-прежнему «видит»")
    func moveFailsAfterUnload() throws {
        try world.writePlist()
        // Вместо папки данных — файл: переносить некуда.
        FileManager.default.createFile(atPath: world.folder.path, contents: Data())
        world.answers = [.success(0), .success(0), .success(113)]
        let agent = world.agent()
        #expect(throws: PointerSpeedFailure.legacyStuck) { try agent.retire() }
        #expect(world.calls == ["print \(world.service)", "bootout \(world.service)", "print \(world.service)"], "выгрузка прошла до переноса")
        #expect(agent.isInstalled, "файл на месте: следующий проход довершит, а не потеряет задачу из виду")
    }

    @Test("Настоящий файл прежней программы (текст как у владельца, дом подставлен) узнаётся, переносится и выгружается")
    func ownersActualFile() throws {
        let text = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
            \t<key>Label</key>
            \t<string>agency.uxcode.pointer-speed</string>
            \t<key>ProgramArguments</key>
            \t<array>
            \t\t<string>__HOME__/Library/Application Support/agency.uxcode.pointer-speed/ptrtool</string>
            \t\t<string>sync</string>
            \t</array>
            \t<key>RunAtLoad</key>
            \t<true/>
            \t<key>StartInterval</key>
            \t<integer>900</integer>
            \t<key>WatchPaths</key>
            \t<array>
            \t\t<string>__HOME__/Library/Preferences/.GlobalPreferences.plist</string>
            \t</array>
            \t<key>StandardOutPath</key>
            \t<string>__HOME__/Library/Logs/agency.uxcode.pointer-speed.log</string>
            \t<key>StandardErrorPath</key>
            \t<string>__HOME__/Library/Logs/agency.uxcode.pointer-speed.log</string>
            </dict>
            </plist>
            """
        try Data(text.replacingOccurrences(of: "__HOME__", with: world.home.path).utf8).write(to: world.plist)
        world.answers = [.success(0), .success(0), .success(113)]
        try world.agent().retire()
        #expect(!world.exists(world.plist) && world.exists(world.backup))
        #expect(world.calls.count == 3)
    }

    @Test("Задачу поставили заново после прежней замены: старая копия в папке данных уступает свежему файлу")
    func staleBackupIsReplaced() throws {
        try FileManager.default.createDirectory(at: world.folder, withIntermediateDirectories: true)
        try Data("старая копия".utf8).write(to: world.backup)
        try world.writePlist()
        try world.agent().retire()
        #expect(!world.exists(world.plist))
        let kept = try PropertyListSerialization.propertyList(from: Data(contentsOf: world.backup), format: nil) as? [String: Any]
        #expect(kept?["Label"] as? String == LegacyPointerAgent.label, "в копии — свежий файл")
    }

    @Test("Уже заменена раньше (есть только копия), а служба ещё загружена — выгружается, файл во «Вход» не возвращается")
    func onlyBackupStillLoaded() throws {
        try FileManager.default.createDirectory(at: world.folder, withIntermediateDirectories: true)
        try world.writePlist(to: world.backup)
        world.answers = [.success(0), .success(0), .success(113)]
        let agent = world.agent()
        #expect(!agent.isInstalled)
        try agent.retire()
        #expect(world.calls.count == 3 && world.calls[1] == "bootout \(world.service)")
        #expect(!world.exists(world.plist) && world.exists(world.backup))
    }

    @Test("Есть только копия и службы нет — ничего не делать, без отказа")
    func onlyBackupNotLoaded() throws {
        try FileManager.default.createDirectory(at: world.folder, withIntermediateDirectories: true)
        try world.writePlist(to: world.backup)
        try world.agent().retire()
        #expect(world.calls == ["print \(world.service)"] && world.exists(world.backup) && !world.exists(world.plist))
    }
}

@Suite("Скорость курсора: запись о вмешательстве на диске")
struct PointerRecoveryFileTests {
    private let world = LegacyWorld()

    @Test("Запись кладётся в папку данных, читается и снимается; снять несуществующую — не ошибка")
    func roundTrip() throws {
        let system = HIDPointerSystem(folder: world.folder, home: world.home)
        #expect(try system.loadRecovery() == nil)
        let recovery = PointerRecovery(acceleration: ["HIDTrackpadAcceleration": 3.0, "HIDMouseAcceleration": 0.6875])
        try system.saveRecovery(recovery)
        #expect(world.exists(world.folder.appending(path: "pointer-recovery.json")))
        #expect(try HIDPointerSystem(folder: world.folder, home: world.home).loadRecovery() == recovery, "и новая копия программы её видит")
        try system.saveRecovery(nil)
        #expect(try system.loadRecovery() == nil)
        try system.saveRecovery(nil)
    }

    @Test("Повреждённый файл — всё равно запись («PANO меняла систему, что было раньше — неизвестно»): читается как пустая, а не роняет и не теряется")
    func corruptFileIsStillARecovery() throws {
        try FileManager.default.createDirectory(at: world.folder, withIntermediateDirectories: true)
        try Data("{ битый".utf8).write(to: world.folder.appending(path: "pointer-recovery.json"))
        let system = HIDPointerSystem(folder: world.folder, home: world.home)
        #expect(try system.loadRecovery() == PointerRecovery(acceleration: [:]))
    }

    @Test("Запись у разных копий программы разная: папка данных отладочной сборки чужую ступень не видит")
    func separateFoldersSeparateRecoveries() throws {
        let release = HIDPointerSystem(folder: world.folder.appending(path: "release"), home: world.home)
        let debug = HIDPointerSystem(folder: world.folder.appending(path: "debug"), home: world.home)
        try release.saveRecovery(PointerRecovery(acceleration: ["HIDTrackpadAcceleration": 3.0]))
        #expect(try debug.loadRecovery() == nil, "у отладочной копии записи нет — её выключенная ступень ничего не снимет")
    }

    @Test("Прежняя фоновая программа: «стоит» — значит файл задачи во «Входе»; в пустом доме её нет")
    func legacyPresence() throws {
        let system = HIDPointerSystem(folder: world.folder, home: world.home)
        #expect(!system.hasLegacyAgent)
        try world.writePlist()
        #expect(system.hasLegacyAgent)
    }
}

@Suite("Вызов launchctl: потолок ожидания (подставные безобидные процессы, launchd не трогается)")
struct LaunchctlRunnerTests {
    @Test("Код возврата отдаётся как есть")
    func exitCodes() throws {
        #expect(try LegacyPointerAgent.launchctl([], executable: "/usr/bin/true") == 0)
        #expect(try LegacyPointerAgent.launchctl([], executable: "/usr/bin/false") == 1)
    }

    @Test("Процесс, который не заканчивается, обрывается по сроку: отказ словами, а не зависание")
    func timeoutKillsProcess() {
        let started = ContinuousClock.now
        #expect(throws: PointerSpeedFailure.legacyStuck) { try LegacyPointerAgent.launchctl(["30"], executable: "/bin/sleep", timeout: 0.3) }
        #expect(ContinuousClock.now - started < .seconds(10), "ждали не 30 секунд")
    }

    @Test("Нет такого файла — ошибка запуска, а не зависание")
    func missingExecutable() {
        #expect(throws: (any Error).self) { try LegacyPointerAgent.launchctl([], executable: "/nonexistent/launchctl-probe") }
    }
}

@Suite("Скорость курсора: разбор ответов системы")
struct PointerIOKitParsingTests {
    @Test("Числа любого размера и вида разбираются в целые; пустой список — пустой")
    func numbers() {
        let raw: [[String: Any]] = [[
            "HIDAccelIndex": NSNumber(value: Int32(65_536)), "HIDAccelGainLinear": NSNumber(value: Int64(95_027)),
            "HIDAccelGainCubic": NSNumber(value: 26_704.0), "Служебное": "не число",
        ]]
        let curves = HIDPointerSystem.curves(from: raw as Any)
        #expect(curves == [["HIDAccelIndex": 65_536, "HIDAccelGainLinear": 95_027, "HIDAccelGainCubic": 26_704]], "строка выброшена, числа целые")
        #expect(HIDPointerSystem.curves(from: [Any]() as Any) == [])
    }

    @Test("Не тот вид — nil: строка, число, массив чисел")
    func wrongShapes() {
        #expect(HIDPointerSystem.curves(from: "кривые") == nil)
        #expect(HIDPointerSystem.curves(from: NSNumber(value: 1)) == nil)
        #expect(HIDPointerSystem.curves(from: ["a", "b"] as [Any]) == nil)
    }
}
