import CoreFoundation
import CoreGraphics
import Foundation
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// Запасной источник рабочих столов — открытый: файл настроек системы `com.apple.spaces`
// (`CFPreferencesAppSynchronize` + `CFPreferencesCopyAppValue("SpacesDisplayConfiguration")`, ключ `spans-displays`).
// ТОЛЬКО ДЛЯ ПОКАЗА: номера столов и приложения по столам. Файл отстаёт (замер 20.10: не обновлялся 14+ минут, нового окна
// в нём не было, после перехода на другой стол продолжал считать открытым прежний), поэтому:
//   • открытый стол — по окнам, которые СЕЙЧАС на экране (их пересечение с окнами столов в файле); не различилось — поле файла;
//   • новых окон в файле нет — для слоя окон они «стол неизвестен», а видимые относятся к открытому столу своего экрана;
//   • никаких решений по файлу (сопоставление окон, «Запомнить» по столам, «на столе N») слой окон не принимает.
// Главный экран файл зовёт словом «Main», остальные — UUID экрана; отключённые экраны лежат записью «Collapsed Space».
// ═══════════════════════════════════════════════════════════════════════════════

public final class SpacesFileReader: DesktopSource {
    /// Почему файл не годится.
    public enum Failure: String, Error, Sendable, Equatable {
        /// Ключа в настройках нет.
        case missing
        /// Значение не того вида.
        case badShape
        /// Ни один экран файла не сошёлся с подключёнными.
        case noDisplays
    }

    private static var domain: CFString { "com.apple.spaces" as CFString }

    public init() {}

    /// Файл целиком.
    public func contents() -> Result<SpacesFile, Failure> {
        CFPreferencesAppSynchronize(Self.domain)
        guard let configuration = CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString, Self.domain) else {
            return .failure(.missing)
        }
        let spans = CFPreferencesCopyAppValue("spans-displays" as CFString, Self.domain)
        guard let file = SpacesConfigParser.file(PropertyListTree.tree(configuration), spansDisplays: spans.map { PropertyListTree.tree($0) }) else {
            return .failure(.badShape)
        }
        return .success(file)
    }

    /// Раскладка по файлу: открытый стол — по окнам на экране.
    public func read() -> Result<DesktopReading, Failure> {
        switch contents() {
        case .failure(let failure):
            return .failure(failure)
        case .success(let file):
            let visible = Set(CGInventory.onScreenWindows().map(\.number))
            let screens = OnlineDisplays.read()
            guard let reading = SpacesDisplayMatcher.reading(
                source: .file, monitors: file.currentByVisibleWindows(visible), displays: screens.displays, mainID: screens.mainID,
                sharedAcrossScreens: file.spansDisplays)
            else { return .failure(.noDisplays) }
            return .success(reading)
        }
    }

    public func reading() async -> DesktopReading {
        (try? read().get()) ?? .none
    }

    public func desktops(of windows: [Int]) async -> [Int: [String]] {
        guard !windows.isEmpty, case .success(let file) = contents() else { return [:] }
        return file.desktops(of: windows)
    }
}
