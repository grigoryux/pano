import Foundation
import Testing
@testable import MonitorDisplays

// Установщик DisplayLink Manager с сайта производителя: какой выпуск на странице загрузок самый новый, по какому адресу лежит его
// установщик и как выглядит настоящий. Страница — урезанная копия настоящей (замер 22.10.2026, разметка как есть): выпуски 17.0 (новый),
// 16.2, 13.0, 1.12.4 и прежняя программа «DisplayLink USB Graphics Software for macOS5.2.6». Сети в тестах нет.

/// Урезанная страница загрузок https://www.synaptics.com/products/displaylink-graphics/downloads/macos.
enum DisplayLinkPage {
    static let latestHeader = """
          <div class="view-header">
          <h2>DisplayLink Manager</h2>
        </div>
          <div class="view-content">

        """

    static let legacyHeader = """
          <div class="view-header">
          <h2>Legacy Releases</h2>
        </div>
          <div class="view-content">

        """

    static let release170 = """
              <div class="views-row"><div class="views-field views-field-nothing"><span class="field-content">
        <div class="latest-official-drivers">
        <div class="left-driver">
        <h4>DisplayLink Manager Graphics Connectivity</h4>
        <p>Golden Gate 27, Tahoe 26, Sequoia 15, Sonoma 14</p>
        <p>Release: 17.0 | <time datetime="2026-09-18T12:00:00Z">Sep 18, 2026</time>
        </p>
        </div>
        <div class="right-driver">
                <a href="/products/displaylink-manager-graphics-connectivity-170?filetype=exe" class="download-link">Download</a><br>
             <a href="/sites/default/files/release_notes/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        </div>
        </div></span></div></div>

        """

    static let release162 = """
            <div class="views-row"><div class="views-field views-field-nothing"><span class="field-content">
            <div class="legacy-official-drivers">
        <div class="left-driver">
        <h4>DisplayLink Manager Graphics Connectivity</h4>
        <p>Golden Gate 27, Tahoe 26, Sequoia 15, Sonoma 14</p>
        <p>Release: 16.2 | <time datetime="2026-07-17T12:00:00Z">Jul 17, 2026</time>
        </p>
        </div>
        <div class="right-driver">
                <a href="/products/displaylink-manager-graphics-connectivity-162?filetype=exe" class="download-link">Download</a><br>
             <a href="/sites/default/files/release_notes/2026-07/DisplayLink%20Manager%20Graphics%20Connectivity16.2-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        </div>
        </div></span></div></div>

        """

    static let release130 = """
            <div class="views-row"><div class="views-field views-field-nothing"><span class="field-content">
            <div class="legacy-official-drivers">
        <div class="left-driver">
        <h4>DisplayLink Manager Graphics Connectivity</h4>
        <p>Sequoia 15, Sonoma 14, Ventura 13</p>
        <p>Release: 13.0 | <time datetime="2025-07-29T12:00:00Z">Jul 29, 2025</time>
        </p>
        </div>
        <div class="right-driver">
                <a href="/products/displaylink-manager-graphics-connectivity-130?filetype=exe" class="download-link">Download</a><br>
             <a href="/sites/default/files/release_notes/2025-07/DisplayLink%20Manager%20Graphics%20Connectivity13.0-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        </div>
        </div></span></div></div>

        """

    static let release1124 = """
            <div class="views-row"><div class="views-field views-field-nothing"><span class="field-content">
            <div class="legacy-official-drivers">
        <div class="left-driver">
        <h4>DisplayLink Manager Graphics Connectivity</h4>
        <p>Sequoia 15, Sonoma 14, Ventura 13</p>
        <p>Release: 1.12.4 | <time datetime="2025-06-12T12:00:00Z">Jun 12, 2025</time>
        </p>
        </div>
        <div class="right-driver">
                <a href="/products/displaylink-manager-graphics-connectivity-1124?filetype=exe" class="download-link">Download</a><br>
             <a href="/sites/default/files/release_notes/2025-06/DisplayLink%20Manager%20Graphics%20Connectivity1.12.4-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        </div>
        </div></span></div></div>

        """

    /// Прежняя программа DisplayLink (до DisplayLink Manager): её заметки на той же странице, но это не тот установщик.
    static let usbGraphics526 = """
            <div class="views-row"><div class="views-field views-field-nothing"><span class="field-content">
            <div class="legacy-official-drivers">
        <div class="left-driver">
        <h4>DisplayLink USB Graphics Software for macOS</h4>
        <p>Catalina 10.15, Mojave 10.14</p>
        <p>Release: 5.2.6 | <time datetime="2021-05-21T12:00:00Z">May 21, 2021</time>
        </p>
        </div>
        <div class="right-driver">
                <a href="/products/displaylink-graphics/downloads/macos-5.2.6?filetype=exe" class="download-link">Download</a><br>
             <a href="/sites/default/files/release_notes/2021-05/DisplayLink%20USB%20Graphics%20Software%20for%20macOS5.2.6-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        </div>
        </div></span></div></div>

        """

    static let legacy = [release162, release130, release1124, usbGraphics526]

    /// Страница как на сайте: новый выпуск в своём блоке, остальные — в «Legacy Releases».
    static var page: String {
        latestHeader + release170 + "</div>\n" + legacyHeader + legacy.joined() + "</div>\n"
    }

    /// Ссылка на заметки к выпуску, как на сайте.
    static func notes(_ folder: String, _ version: String) -> String {
        "<a href=\"/sites/default/files/release_notes/\(folder)/DisplayLink%20Manager%20Graphics%20Connectivity\(version)-Release%20Notes.txt\" class=\"release-notes-link\" download>Release Notes</a>\n"
    }
}

/// Что ответил `pkgutil --check-signature` на настоящий установщик 17.0 (замер 22.10.2026; отпечатки сертификатов урезаны).
enum PkgutilReports {
    static let genuine = """
        Package "dlm.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Signed with a trusted timestamp on: 2026-09-14 14:20:11 +0000
           Certificate Chain:
            1. Developer ID Installer: DisplayLink Corp (73YQY62QM3)
               Expires: 2027-12-17 08:30:26 +0000
               SHA256 Fingerprint:
                   5A F6 23 27 40 D8 10 8B 72 1A C8 D1 7B 41 3D 10 94 90 53 8F 36 26
               ------------------------------------------------------------------------
            2. Developer ID Certification Authority
               Expires: 2031-09-17 00:00:00 +0000
               ------------------------------------------------------------------------
            3. Apple Root CA
               Expires: 2035-02-09 21:40:36 +0000

        """

    /// Мусор и HTML вместо установщика (код 1).
    static let notAPackage = "Could not open package: page.download\n"
    /// Неподписанный пакет (код 1).
    static let unsigned = "Package \"unsigned.pkg\":\n   Status: no signature\n"
}

@Suite("Установщик DisplayLink с сайта производителя: самый новый выпуск, адрес, подлинность")
struct DisplayLinkDownloadsTests {
    @Test("Страница загрузок: самый новый — 17.0 из папки 2026-09; адрес установщика по образцу сайта, с %20")
    func latestFromThePage() throws {
        let release = try #require(DisplayLinkDownloads.latestRelease(in: DisplayLinkPage.page))
        #expect(release.version == "17.0" && release.folder == "2026-09", "\(release)")
        #expect(
            DisplayLinkDownloads.latestInstaller(in: DisplayLinkPage.page)?.absoluteString
                == "https://www.synaptics.com/sites/default/files/exe_files/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-EXE.pkg")
        #expect(release.installer == DisplayLinkDownloads.latestInstaller(in: DisplayLinkPage.page))
    }

    @Test("Порядок на странице не важен: новый выпуск последним или посередине — всё равно 17.0")
    func orderDoesNotMatter() {
        let last = DisplayLinkPage.legacyHeader + DisplayLinkPage.legacy.reversed().joined() + DisplayLinkPage.release170
        #expect(DisplayLinkDownloads.latestRelease(in: last)?.version == "17.0")
        let middle = DisplayLinkPage.release1124 + DisplayLinkPage.release170 + DisplayLinkPage.release162 + DisplayLinkPage.release130
        #expect(DisplayLinkDownloads.latestRelease(in: middle)?.version == "17.0")
        // Без 17.0 самый новый — 16.2 (не 13.0 и не 1.12.4).
        #expect(DisplayLinkDownloads.latestRelease(in: DisplayLinkPage.legacy.joined())?.version == "16.2")
    }

    @Test("Номера сравниваются численно по частям: 13.0 новее 1.12.4, 1.10 новее 1.9, 17 и 17.0 — один выпуск")
    func numericVersions() {
        #expect(DisplayLinkDownloads.isNewer([13, 0], than: [1, 12, 4]))
        #expect(!DisplayLinkDownloads.isNewer([1, 12, 4], than: [13, 0]))
        #expect(DisplayLinkDownloads.isNewer([17, 0], than: [16, 2]))
        #expect(DisplayLinkDownloads.isNewer([1, 10], than: [1, 9]), "строкой «1.10» меньше «1.9» — а выпуск новее")
        #expect(DisplayLinkDownloads.isNewer([1, 12, 4], than: [1, 12]))
        #expect(!DisplayLinkDownloads.isNewer([17], than: [17, 0]) && !DisplayLinkDownloads.isNewer([17, 0], than: [17]))
        #expect(DisplayLinkDownloads.versionParts("1.12.4") == [1, 12, 4])
        #expect(DisplayLinkDownloads.versionParts("17.0") == [17, 0])
        for junk in ["", "1..2", "1.x", "+1", "-1", ".5", "1.", "1234567", "١٧"] {
            #expect(DisplayLinkDownloads.versionParts(junk) == nil, "«\(junk)» — не номер")
        }
        // На странице — так же: 1.10 позже 1.9.
        let page = DisplayLinkPage.notes("2023-10", "1.10") + DisplayLinkPage.notes("2023-09", "1.9")
        #expect(DisplayLinkDownloads.latestRelease(in: page)?.version == "1.10")
    }

    @Test("Только прежняя программа (USB Graphics Software 5.2.6), пусто или мусор — адреса нет")
    func nothingUsable() {
        #expect(DisplayLinkDownloads.latestInstaller(in: "") == nil)
        #expect(DisplayLinkDownloads.latestInstaller(in: "<html><body>Access Denied</body></html>") == nil)
        #expect(DisplayLinkDownloads.latestInstaller(in: DisplayLinkPage.legacyHeader + DisplayLinkPage.usbGraphics526) == nil)
        // Месяца 13 не бывает; номер с буквой — не номер; ссылка «Download» (на страницу с лицензией) — не заметки.
        #expect(DisplayLinkDownloads.latestInstaller(in: DisplayLinkPage.notes("2026-13", "18.0")) == nil)
        #expect(DisplayLinkDownloads.latestInstaller(in: DisplayLinkPage.notes("2026-10", "18.0b")) == nil)
        #expect(DisplayLinkDownloads.latestInstaller(in: "<a href=\"/products/displaylink-manager-graphics-connectivity-170?filetype=exe\">Download</a>") == nil)
    }

    @Test("Один номер в двух папках — более поздняя папка; пробелы в ссылке как есть — тоже узнаются, адрес всё равно с %20")
    func folderAndSpaces() {
        let twice = DisplayLinkPage.notes("2026-09", "17.0") + DisplayLinkPage.notes("2026-10", "17.0") + DisplayLinkPage.notes("2026-08", "17.0")
        #expect(DisplayLinkDownloads.latestRelease(in: twice)?.folder == "2026-10")
        let plain = "<a href=\"https://www.synaptics.com/sites/default/files/release_notes/2026-09/DisplayLink Manager Graphics Connectivity17.0-Release Notes.txt\">"
        #expect(
            DisplayLinkDownloads.latestInstaller(in: plain)?.absoluteString
                == "https://www.synaptics.com/sites/default/files/exe_files/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-EXE.pkg")
    }

    @Test("Настоящий установщик начинается с xar! (тип ответа сайта — text/plain, ему не верим); страница или пустой ответ — нет")
    func packageHeader() {
        #expect(DisplayLinkDownloads.looksLikeInstaller(Data("xar!".utf8) + Data([0x00, 0x1C, 0x00, 0x01])))
        #expect(!DisplayLinkDownloads.looksLikeInstaller(Data("<!DOCTYPE html>".utf8)))
        #expect(!DisplayLinkDownloads.looksLikeInstaller(Data()))
        #expect(!DisplayLinkDownloads.looksLikeInstaller(Data("xar".utf8)))
    }

    @Test("Подпись: настоящий ответ pkgutil — да; код не 0, чужая подпись, нет нотаризации, DisplayLink не первым — нет")
    func signature() {
        let genuine = PkgutilReports.genuine
        #expect(DisplayLinkDownloads.isGenuine(signatureReport: genuine, exitCode: 0))
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: genuine, exitCode: 1), "код не 0 — не верим и тексту")
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: PkgutilReports.notAPackage, exitCode: 1))
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: PkgutilReports.unsigned, exitCode: 1))

        let stranger = genuine.replacingOccurrences(of: "DisplayLink Corp (73YQY62QM3)", with: "Someone Else (ABCDE12345)")
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: stranger, exitCode: 0), "подписан не DisplayLink")
        let otherTeam = genuine.replacingOccurrences(of: "(73YQY62QM3)", with: "(ZZZZZZZZZZ)")
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: otherTeam, exitCode: 0), "то же имя, другая команда")
        let notNotarized = genuine.replacingOccurrences(of: "   Notarization: trusted by the Apple notary service\n", with: "")
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: notNotarized, exitCode: 0), "не заверен Apple")
        let notFirst = genuine
            .replacingOccurrences(of: "1. Developer ID Installer: DisplayLink Corp (73YQY62QM3)", with: "1. Developer ID Installer: Someone Else (ABCDE12345)")
            .replacingOccurrences(of: "2. Developer ID Certification Authority", with: "2. Developer ID Installer: DisplayLink Corp (73YQY62QM3)")
        #expect(!DisplayLinkDownloads.isGenuine(signatureReport: notFirst, exitCode: 0), "файл подписан первым в цепочке — не DisplayLink")
    }
}
