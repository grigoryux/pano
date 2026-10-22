import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Установка DisplayLink Manager по нажатию владельца — чистая часть: где страница загрузок, какой выпуск на ней самый новый, по какому
// адресу лежит его установщик и как выглядит настоящий (архив xar, подпись DisplayLink Corp, заверен Apple). Сеть, проверку подписи и
// открытие делает живая служба (`LiveDisplayLinkInstaller` в MonitorMac). Это не распространение чужого драйвера: файл берётся с сайта
// производителя в миг нажатия, лицензию человек принимает в самом «Установщике» macOS.
//
// Замер 22.10.2026. Страница загрузок — обычный GET, 200, ~80 КБ. Ссылок на сам установщик на ней нет (кнопка «Download» ведёт на
// страницу с лицензией), зато есть заметки к выпускам:
//   /sites/default/files/release_notes/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-Release%20Notes.txt
// Установщик лежит в папке того же месяца (так же его берёт Homebrew, cask `displaylink`):
//   /sites/default/files/exe_files/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-EXE.pkg
// Полный GET — 200, ~10,9 МБ, `content-type: text/plain` (типу не верим: настоящий файл начинается с `xar!`). Запрос с диапазоном
// (`Range`) отдаёт 206 и ПУСТОЕ тело — диапазоны не используем. Номера выпусков — 1.12.4, 13.0, 16.2, 17.0: сравниваются численно по
// частям («1.10» новее «1.9», «13.0» новее «1.12.4»). Прежняя программа «DisplayLink USB Graphics Software for macOS5.2.6» не берётся.
// `pkgutil --check-signature` у настоящего: код 0, «Notarization: trusted by the Apple notary service», первый в цепочке —
// «Developer ID Installer: DisplayLink Corp (73YQY62QM3)». У мусора и HTML — код 1 («Could not open package»), у неподписанного — код 1
// («Status: no signature»).
// ═══════════════════════════════════════════════════════════════════════════════

/// Чем кончилась установка DisplayLink Manager у службы.
public enum DisplayLinkInstallOutcome: Sendable, Equatable {
    /// Установщик скачан, подпись верна, открыт: дальше человек проходит шаги «Установщика» macOS.
    case openedInstaller
    /// Скачать или проверить не вышло — открыта страница загрузок в браузере.
    case openedDownloadPage
    /// Не вышло и это: короткая причина словами для человека, по-русски, с маленькой буквы («нет подключения к интернету»).
    case failed(String)
}

/// Установка DisplayLink Manager: официальный установщик с сайта производителя.
public protocol DisplayLinkInstalling: Sendable {
    /// Скачать официальный установщик, проверить подпись и открыть его. Только по нажатию владельца. `progress` — доля 0…1.
    func install(progress: @escaping @Sendable (Double) -> Void) async -> DisplayLinkInstallOutcome
}

public enum DisplayLinkDownloads {
    /// Страница загрузок DisplayLink для macOS: с неё берётся самый новый выпуск, она же открывается в браузере, когда скачать самим не вышло.
    public static let page = URL(string: "https://www.synaptics.com/products/displaylink-graphics/downloads/macos")!

    /// Кем подписан настоящий установщик: сертификат «Developer ID Installer» команды DisplayLink (выдан Apple).
    public static let signer = "Developer ID Installer: DisplayLink Corp (73YQY62QM3)"

    /// Выпуск DisplayLink Manager со страницы загрузок.
    public struct Release: Sendable, Equatable {
        /// Номер выпуска, как на сайте: «17.0».
        public var version: String
        /// Папка месяца на сайте: «2026-09».
        public var folder: String
        /// Адрес установщика.
        public var installer: URL
    }

    /// Адрес установщика самого нового DisplayLink Manager по ссылкам на заметки к выпускам; не нашлось — `nil`.
    public static func latestInstaller(in html: String) -> URL? {
        latestRelease(in: html)?.installer
    }

    /// Самый новый выпуск «DisplayLink Manager Graphics Connectivity» на странице — по номеру, численно по частям; один номер в двух
    /// папках — более поздняя папка. Ссылки на заметки прежней программы («USB Graphics Software») сюда не подходят.
    public static func latestRelease(in html: String) -> Release? {
        // Папка месяца и номер выпуска; пробел — `%20`, как на сайте, или как есть.
        let notes = #/release_notes/(\d{4}-(?:0[1-9]|1[0-2]))/DisplayLink(?:%20| )Manager(?:%20| )Graphics(?:%20| )Connectivity(\d{1,4}(?:\.\d{1,4}){0,3})-Release(?:%20| )Notes\.txt/#
        var best: (parts: [Int], version: String, folder: String)?
        for match in html.matches(of: notes) {
            let folder = String(match.output.1)
            let version = String(match.output.2)
            guard let parts = versionParts(version) else { continue }
            if let current = best {
                let newer = isNewer(parts, than: current.parts)
                let same = !newer && !isNewer(current.parts, than: parts)
                guard newer || (same && folder > current.folder) else { continue }
            }
            best = (parts, version, folder)
        }
        guard let best, let installer = installerURL(version: best.version, folder: best.folder) else { return nil }
        return Release(version: best.version, folder: best.folder, installer: installer)
    }

    /// Адрес установщика выпуска — по образцу сайта, с `%20`, как там.
    static func installerURL(version: String, folder: String) -> URL? {
        URL(string: "https://www.synaptics.com/sites/default/files/exe_files/\(folder)/DisplayLink%20Manager%20Graphics%20Connectivity\(version)-EXE.pkg")
    }

    /// «1.12.4» → [1, 12, 4]; не номер (пустая часть, не цифры, слишком длинная часть) — `nil`.
    static func versionParts(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    /// `a` новее `b`: по частям слева направо; недостающая часть — ноль (17 и 17.0 — один выпуск).
    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// Начало настоящего установщика — архив xar (`xar!`). Сайт отдаёт его с типом `text/plain`, поэтому смотрим на сами байты.
    public static func looksLikeInstaller(_ head: Data) -> Bool {
        head.starts(with: Data("xar!".utf8))
    }

    /// Ответ `pkgutil --check-signature` про настоящий установщик: код 0, заверен Apple («Notarization: trusted…») и подписан DisplayLink
    /// Corp — их сертификат первый в цепочке (тот, которым подписан сам файл; «Developer ID Installer» не подписывает другие сертификаты).
    public static func isGenuine(signatureReport output: String, exitCode: Int32) -> Bool {
        guard exitCode == 0 else { return false }
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let notarized = lines.contains { $0.hasPrefix("Notarization: trusted") }
        let leaf = lines.first { $0.hasPrefix("1. ") }.map { $0.dropFirst(3).trimmingCharacters(in: .whitespaces) }
        return notarized && leaf == signer
    }
}
