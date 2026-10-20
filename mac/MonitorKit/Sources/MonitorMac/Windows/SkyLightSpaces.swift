import CoreFoundation
import CoreGraphics
import Darwin
import Foundation
import MonitorWindows
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Точный источник рабочих столов. Решение владельца 20.10.2026: три ЗАКРЫТЫЕ функции системы, ТОЛЬКО НА ЧТЕНИЕ, и только
// в этом файле (за этим следит scripts/lint.sh: имена библиотеки и функций, `dlopen`/`dlsym` — только здесь, строки с именами
// функций — только эти три). Ничего пишущего (перенос окон между столами, переключение столов) нет и не будет.
//
//   SLSMainConnectionID()                        → номер соединения процесса с оконным сервером (≠ 0);
//   SLSCopyManagedDisplaySpaces(соединение)      → столы каждого экрана: тот же вид, что у файла настроек (разбор общий);
//   SLSCopySpacesForWindows(соединение, 7, [окно]) → номера столов ОДНОГО окна (по одному окну: пачкой система отдаёт
//                                                  объединение, а не столы каждого). Обычное окно — один стол, служебные — все
//                                                  столы экрана, закрытое, но живое окно и несуществующий номер — `[]`.
//
// Библиотека не загружается: она уже в процессе (её грузит AppKit), `dlopen` с `RTLD_NOLOAD` лишь находит её. Нет её или
// любой из трёх функций (после обновления macOS) — источника нет, и программа сама переходит на открытый файл настроек.
// Ответ проверяется по виду каждого элемента (`PropertyListTree`): чужой вид — «нет данных», без падения. Номер стола
// системы переводится в его ключ (uuid) по раскладке и дальше этого файла не выходит.
// ═══════════════════════════════════════════════════════════════════════════════

/// Три функции чтения, найденные в уже загруженной библиотеке.
private struct SpacesFunctions: @unchecked Sendable {
    typealias MainConnectionID = @convention(c) () -> Int32
    typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    let mainConnectionID: MainConnectionID
    let copyManagedDisplaySpaces: CopyManagedDisplaySpaces
    let copySpacesForWindows: CopySpacesForWindows

    /// Ищутся один раз за запуск.
    static let shared: SpacesFunctions? = load()

    private static func load() -> SpacesFunctions? {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOLOAD | RTLD_NOW),
              let main = dlsym(library, "SLSMainConnectionID"),
              let managed = dlsym(library, "SLSCopyManagedDisplaySpaces"),
              let forWindows = dlsym(library, "SLSCopySpacesForWindows")
        else { return nil }
        return SpacesFunctions(
            mainConnectionID: unsafeBitCast(main, to: MainConnectionID.self),
            copyManagedDisplaySpaces: unsafeBitCast(managed, to: CopyManagedDisplaySpaces.self),
            copySpacesForWindows: unsafeBitCast(forWindows, to: CopySpacesForWindows.self))
    }
}

/// Точный источник столов: отвечает сразу (раскладка — доли миллисекунды, стол одного окна — сотые доли).
public final class ExactSpaces: DesktopSource {
    /// Почему точный источник не ответил.
    public enum Failure: String, Error, Sendable, Equatable {
        /// Библиотеки или одной из трёх функций нет.
        case noSymbols
        /// Соединения с оконным сервером нет (процесс без сессии пользователя).
        case noConnection
        /// Ответ не того вида.
        case badShape
        /// Ни один экран ответа не сошёлся с подключёнными.
        case noDisplays
    }

    /// Маска «все столы окна» для `SLSCopySpacesForWindows`.
    static let allSpacesMask: Int32 = 7

    /// Наши обращения к библиотеке идут по одному.
    private let lock = Mutex(())

    public init() {}

    /// Все три функции найдены.
    public static var functionsFound: Bool { SpacesFunctions.shared != nil }

    /// Раскладка столов или причина, почему её нет.
    public func read() -> Result<DesktopReading, Failure> {
        guard let functions = SpacesFunctions.shared else { return .failure(.noSymbols) }
        let monitors: Result<[ParsedMonitor], Failure> = lock.withLock { _ in Self.layout(functions) }
        switch monitors {
        case .failure(let failure):
            return .failure(failure)
        case .success(let parsed):
            let screens = OnlineDisplays.read()
            let shared = SpacesConfigParser.sharedAcrossScreens(monitorCount: parsed.count, activeDisplays: screens.activeCount)
            guard let reading = SpacesDisplayMatcher.reading(
                source: .exact, monitors: parsed, displays: screens.displays, mainID: screens.mainID, sharedAcrossScreens: shared)
            else { return .failure(.noDisplays) }
            return .success(reading)
        }
    }

    public func reading() async -> DesktopReading {
        (try? read().get()) ?? .none
    }

    /// Столы окон по номерам: по одному окну за вызов. Номер стола, которого нет в раскладке, или ответ не того вида — об этом окне
    /// «не знаю» (его нет в ответе).
    public func desktops(of windows: [Int]) async -> [Int: [String]] {
        guard !windows.isEmpty, let functions = SpacesFunctions.shared else { return [:] }
        return lock.withLock { _ -> [Int: [String]] in
            guard case .success(let monitors) = Self.layout(functions) else { return [:] }
            var keyBySystemID: [Int64: String] = [:]
            for monitor in monitors {
                for space in monitor.spaces { keyBySystemID[space.systemID] = space.uuid }
            }
            let connection = functions.mainConnectionID()
            var result: [Int: [String]] = [:]
            for number in windows {
                let query = [NSNumber(value: number)] as CFArray
                guard let answer = functions.copySpacesForWindows(connection, Self.allSpacesMask, query)?.takeRetainedValue(),
                      let items = PropertyListTree.tree(answer).arrayValue else { continue }
                let systemIDs = items.compactMap(\.integerValue)
                guard systemIDs.count == items.count else { continue }
                let keys = systemIDs.compactMap { keyBySystemID[$0] }
                guard keys.count == systemIDs.count else { continue }
                result[number] = keys
            }
            return result
        }
    }

    /// Столы экранов из ответа системы (вызывать под замком).
    private static func layout(_ functions: SpacesFunctions) -> Result<[ParsedMonitor], Failure> {
        let connection = functions.mainConnectionID()
        guard connection != 0 else { return .failure(.noConnection) }
        guard let answer = functions.copyManagedDisplaySpaces(connection)?.takeRetainedValue(),
              let monitors = SpacesConfigParser.monitors(PropertyListTree.tree(answer)) else { return .failure(.badShape) }
        return .success(monitors)
    }
}
