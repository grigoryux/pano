import Foundation
import MonitorCore

/// Прежняя отдельная программа «10 из 9» (27.10.2026): фоновая задача входа `agency.uxcode.pointer-speed`, которая раз в 15 минут и при
/// каждой смене настроек возвращала ступень. Вдвоём с PANO они бы спорили о силе ступени, поэтому PANO при включении заменяет её.
///
/// Заменить — значит: убедиться, что задача именно та (метка и команда совпадают с известными), выгрузить её из launchd и убрать её
/// файл из «Входа» в папку данных PANO (оттуда её можно вернуть). Чужие фоновые ускорители не трогаются. Ни `init`, ни чтение
/// состояния ничего не останавливают: `retire` зовут только при включении ступени в PANO.
final class LegacyPointerAgent {
    static let label = "agency.uxcode.pointer-speed"
    private let home: URL
    private let folder: URL
    private let run: ([String]) throws -> Int32

    /// `run` — вызов `launchctl` с аргументами, код возврата; в тестах подставной.
    init(home: URL, folder: URL, run: @escaping ([String]) throws -> Int32 = { try LegacyPointerAgent.launchctl($0) }) {
        self.home = home
        self.folder = folder
        self.run = run
    }

    private var plist: URL { home.appending(path: "Library/LaunchAgents/\(Self.label).plist") }
    private var backup: URL { folder.appending(path: "pointer-legacy-agent.plist.disabled") }
    private var service: String { "gui/\(getuid())/\(Self.label)" }

    /// Стоит ли файл задачи во «Входе» (то, что система запустит при следующем входе).
    var isInstalled: Bool { FileManager.default.fileExists(atPath: plist.path) }

    func retire() throws {
        let files = FileManager.default
        guard isInstalled || files.fileExists(atPath: backup.path) else { return }
        let source = isInstalled ? plist : backup
        let object = try? PropertyListSerialization.propertyList(from: Data(contentsOf: source), format: nil) as? [String: Any]
        let executable = home.appending(path: "Library/Application Support/\(Self.label)/ptrtool").path
        guard object?["Label"] as? String == Self.label, object?["ProgramArguments"] as? [String] == [executable, "sync"] else {
            throw PointerSpeedFailure.legacyForeign
        }
        // Сначала задача выгружается из launchd, потом убирается файл. Пока файл во «Входе», `isInstalled` говорит «прежняя программа
        // может работать», и при любом сбое между шагами (выход, падение, отказ) следующий проход довершит замену; наоборот было бы
        // хуже: файла нет, а задача жива в launchd, и PANO её уже не видит.
        do {
            // `print` до выгрузки отличает «не загружена» от настоящего отказа: код возврата самой выгрузки не важен, важно, что задачи нет.
            if try run(["print", service]) == 0 {
                _ = try run(["bootout", service])
                guard try run(["print", service]) != 0 else { throw PointerSpeedFailure.legacyStuck }
            }
        } catch {
            throw PointerSpeedFailure.legacyStuck
        }
        guard isInstalled else { return }
        do {
            // Старая копия в папке данных (задачу ставили заново после прежней замены) уступает свежему файлу.
            if files.fileExists(atPath: backup.path) { try files.removeItem(at: backup) }
            try StoreFile.ensureDirectory(folder)
            try files.moveItem(at: plist, to: backup)
        } catch {
            throw PointerSpeedFailure.legacyStuck
        }
    }

    /// Вызов launchctl с потолком ожидания. `executable` и `timeout` — для тестов (подставной безобидный процесс); в программе — по умолчанию.
    static func launchctl(_ arguments: [String], executable: String = "/bin/launchctl", timeout: TimeInterval = 2) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            throw PointerSpeedFailure.legacyStuck
        }
        return process.terminationStatus
    }
}
