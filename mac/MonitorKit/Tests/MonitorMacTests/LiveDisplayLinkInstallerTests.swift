import Foundation
import MonitorCore
import MonitorDisplays
import Synchronization
import Testing
@testable import MonitorMac

// ═══════════════════════════════════════════════════════════════════════════════
// Живая служба установки DisplayLink Manager — на подставном мире: страница, скачивание, ответ `pkgutil` и открытие — в памяти и во
// временной папке. Проверяется путь целиком: что скачано, где лежит, что удалено, что открыто, что сказано окну и записано в журнал.
// ⛔ Настоящий мир (`World.live`: сеть, pkgutil, NSWorkspace) здесь не создаётся — он открыл бы установщик на экране владельца.
// Настоящие скачивание файла и чтение страницы проверяются отдельно — на сайте в памяти (`StubSite`, подставной протокол сессии), без сети.
// ═══════════════════════════════════════════════════════════════════════════════

/// Значение под замком в виде класса: в замыкание нужна ссылка.
private final class Box<Value: Sendable>: @unchecked Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { mutex.withLock { body(&$0) } }
}

/// Ворота для скачивания: пока закрыты, «скачивается».
private actor Latch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

/// Ждать условия не дольше `seconds` НАСТОЯЩЕГО времени: не дождались — провал, а не вечное ожидание под замком гейта.
private func waitUntil(seconds: Double = 10, _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    if !condition() { Issue.record("не дождались за \(Int(seconds)) с") }
}

private enum InstallFixture {
    /// Заметки к выпускам со страницы загрузок: 17.0 — самый новый.
    static let page = """
        <a href="/sites/default/files/release_notes/2026-07/DisplayLink%20Manager%20Graphics%20Connectivity16.2-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        <a href="/sites/default/files/release_notes/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-Release%20Notes.txt" class="release-notes-link" download>Release Notes</a>
        """
    static let installer = URL(string: "https://www.synaptics.com/sites/default/files/exe_files/2026-09/DisplayLink%20Manager%20Graphics%20Connectivity17.0-EXE.pkg")!
    /// Скачанное «как настоящий установщик»: архив xar.
    static let package = Data("xar!".utf8) + Data(repeating: 0x2A, count: 256)
    /// Ответ `pkgutil --check-signature` на настоящий (урезан до нужных строк, замер 22.10.2026).
    static let genuine = """
        Package "x.download":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Certificate Chain:
            1. Developer ID Installer: DisplayLink Corp (73YQY62QM3)
            2. Developer ID Certification Authority
            3. Apple Root CA

        """
}

/// Подставной мир службы: что скачано, проверено и открыто — записано.
private final class FakeWorld: @unchecked Sendable {
    struct Inner {
        var page: Result<String, any Error> = .success(InstallFixture.page)
        var payload: Result<Data, any Error> = .success(InstallFixture.package)
        var signature: LiveDisplayLinkInstaller.SignatureReport? = .init(exitCode: 0, output: InstallFixture.genuine)
        var fileOpens = true
        var pageOpens = true
        /// Скачивание «идёт», пока это не вернётся (ворота, долгий сон).
        var hold: (@Sendable () async throws -> Void)?
        var downloads: [URL] = []
        var checked: [URL] = []
        var opened: [URL] = []
    }

    private let inner = Mutex(Inner())

    func change(_ body: (inout Inner) -> Void) { inner.withLock { body(&$0) } }
    var downloads: [URL] { inner.withLock { $0.downloads } }
    var checked: [URL] { inner.withLock { $0.checked } }
    var opened: [URL] { inner.withLock { $0.opened } }

    var world: LiveDisplayLinkInstaller.World {
        LiveDisplayLinkInstaller.World(
            fetchPage: { _ in try self.inner.withLock { $0.page }.get() },
            download: { from, to, progress in
                let (payload, hold) = self.inner.withLock { inner in
                    inner.downloads.append(from)
                    return (inner.payload, inner.hold)
                }
                progress(0.3)
                progress(0.6)
                try await hold?()
                try payload.get().write(to: to)
                progress(1)
            },
            checkSignature: { file in
                self.inner.withLock { inner in
                    inner.checked.append(file)
                    return inner.signature
                }
            },
            open: { url in
                self.inner.withLock { inner in
                    inner.opened.append(url)
                    return url.isFileURL ? inner.fileOpens : inner.pageOpens
                }
            })
    }
}

/// Папка кэша на один тест (её создаёт сама служба); убирается сама.
private final class CacheFolder: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appending(path: "monitor-displaylink-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    var url: URL { root.appending(path: "DisplayLink", directoryHint: .isDirectory) }
    var installer: URL { url.appending(path: LiveDisplayLinkInstaller.fileName) }

    deinit { try? FileManager.default.removeItem(at: root) }

    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

    func contains(_ file: URL) -> Bool {
        file.deletingLastPathComponent().resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
    }
}

/// Стенд: служба на подставном мире, папка во временной папке, журнал в памяти.
private final class Rig: @unchecked Sendable {
    let world: FakeWorld
    let folder: CacheFolder
    let log: MemoryEventLog
    let service: LiveDisplayLinkInstaller

    init() {
        let world = FakeWorld()
        let folder = CacheFolder()
        let log = MemoryEventLog()
        self.world = world
        self.folder = folder
        self.log = log
        service = LiveDisplayLinkInstaller(folder: folder.url, sink: log, world: world.world)
    }

    func install(_ seen: Box<[Double]>? = nil) async -> DisplayLinkInstallOutcome {
        await service.install(progress: { value in seen?.withLock { $0.append(value) } })
    }

    /// Поля последнего события службы в журнале.
    var note: [String: LogValue]? { log.events.last { $0.kind == "displaylink.download" }?.fields }
}

@Suite("Установка DisplayLink Manager: живая служба на подставном мире", .timeLimit(.minutes(1)))
struct LiveDisplayLinkInstallerTests {
    // MARK: Удача

    @Test("Всё вышло: скачан самый новый (17.0), подпись проверена до того, как файл встал на место, установщик в папке кэша и открыт")
    func happyPath() async throws {
        let rig = Rig()
        let seen = Box<[Double]>([])
        #expect(await rig.install(seen) == .openedInstaller)
        #expect(rig.world.downloads == [InstallFixture.installer])
        #expect(rig.world.opened == [rig.folder.installer], "открыт файл установщика, страница — нет")
        #expect(rig.folder.files == [LiveDisplayLinkInstaller.fileName], "папка создана, в ней только установщик — временного куска нет")
        #expect(try Data(contentsOf: rig.folder.installer) == InstallFixture.package)
        let checked = try #require(rig.world.checked.first)
        #expect(checked.pathExtension == "download" && rig.folder.contains(checked), "проверяется ещё временный файл: \(checked.lastPathComponent)")
        let values = seen.withLock { $0 }
        #expect(values.first == 0 && values.last == 1 && values == values.sorted() && values.filter { $0 == 1 }.count == 1, "\(values)")
        #expect(rig.note == ["step": "opened", "version": "17.0"])
    }

    @Test("Прежний установщик заменён новым, недокачанные куски прежних попыток убраны")
    func replacesPrevious() async throws {
        let rig = Rig()
        try FileManager.default.createDirectory(at: rig.folder.url, withIntermediateDirectories: true)
        try Data("xar!прежний".utf8).write(to: rig.folder.installer)
        try Data("половина".utf8).write(to: rig.folder.url.appending(path: "0000.download"))
        #expect(await rig.install() == .openedInstaller)
        #expect(rig.folder.files == [LiveDisplayLinkInstaller.fileName])
        #expect(try Data(contentsOf: rig.folder.installer) == InstallFixture.package)
    }

    // MARK: Сеть

    @Test("Нет интернета — страница не поможет: «нет подключения к интернету», ничего не открыто; посреди скачивания — то же, кусок удалён")
    func offline() async {
        let page = Rig()
        page.world.change { $0.page = .failure(URLError(.notConnectedToInternet)) }
        #expect(await page.install() == .failed("нет подключения к интернету"))
        #expect(page.world.opened.isEmpty && page.world.downloads.isEmpty)
        #expect(page.note == ["step": "page", "failure": "offline"])

        let download = Rig()
        download.world.change { $0.payload = .failure(URLError(.notConnectedToInternet)) }
        #expect(await download.install() == .failed("нет подключения к интернету"))
        #expect(download.world.opened.isEmpty && download.folder.files.isEmpty)
        #expect(download.note == ["step": "download", "failure": "offline", "version": "17.0"])
    }

    @Test("Страница загрузок не прочиталась (ответ не 200, срок вышел) — страница в браузере, ничего не скачано")
    func pageFails() async {
        let cases: [(any Error, [String: LogValue])] = [
            (LiveDisplayLinkInstaller.HTTPStatus(code: 503), ["step": "page", "failure": "http", "http": 503]),
            (URLError(.timedOut), ["step": "page", "failure": "timeout"]),
        ]
        for (error, note) in cases {
            let rig = Rig()
            rig.world.change { $0.page = .failure(error) }
            #expect(await rig.install() == .openedDownloadPage)
            #expect(rig.world.opened == [DisplayLinkDownloads.page] && rig.world.downloads.isEmpty)
            #expect(rig.note == note)
        }
    }

    @Test("На странице нет ссылки на DisplayLink Manager — страница в браузере")
    func noLink() async {
        let rig = Rig()
        rig.world.change { $0.page = .success("<html><body>Access Denied</body></html>") }
        #expect(await rig.install() == .openedDownloadPage)
        #expect(rig.world.opened == [DisplayLinkDownloads.page] && rig.world.downloads.isEmpty)
        #expect(rig.note == ["step": "link", "failure": "not_found"])
    }

    @Test("Установщика по адресу нет (404) — страница в браузере, в папке ничего; в журнале — код ответа и выпуск")
    func downloadMissing() async {
        let rig = Rig()
        rig.world.change { $0.payload = .failure(LiveDisplayLinkInstaller.HTTPStatus(code: 404)) }
        #expect(await rig.install() == .openedDownloadPage)
        #expect(rig.world.opened == [DisplayLinkDownloads.page] && rig.world.checked.isEmpty)
        #expect(rig.folder.files.isEmpty)
        #expect(rig.note == ["step": "download", "failure": "http", "http": 404, "version": "17.0"])
    }

    // MARK: Проверка

    @Test("Скачалась страница вместо установщика (не xar) — удалено, подпись не спрашивали, страница в браузере")
    func notAPackage() async {
        let rig = Rig()
        rig.world.change { $0.payload = .success(Data("<!DOCTYPE html><html>Download</html>".utf8)) }
        #expect(await rig.install() == .openedDownloadPage)
        #expect(rig.world.checked.isEmpty && rig.folder.files.isEmpty)
        #expect(rig.world.opened == [DisplayLinkDownloads.page])
        #expect(rig.note?["failure"] == .string("not_package"))
    }

    @Test("Подпись не та (чужая, без нотаризации, код не 0) или pkgutil не ответил — файл удалён, установщик не открыт, страница в браузере")
    func badSignature() async {
        let stranger = InstallFixture.genuine.replacingOccurrences(of: "DisplayLink Corp (73YQY62QM3)", with: "Someone Else (ABCDE12345)")
        let notNotarized = InstallFixture.genuine.replacingOccurrences(of: "   Notarization: trusted by the Apple notary service\n", with: "")
        let cases: [(LiveDisplayLinkInstaller.SignatureReport?, String)] = [
            (.init(exitCode: 0, output: stranger), "signature"),
            (.init(exitCode: 0, output: notNotarized), "signature"),
            (.init(exitCode: 1, output: InstallFixture.genuine), "signature"),
            (nil, "pkgutil"),
        ]
        for (report, failure) in cases {
            let rig = Rig()
            rig.world.change { $0.signature = report }
            #expect(await rig.install() == .openedDownloadPage, "\(failure)")
            #expect(rig.world.checked.count == 1)
            #expect(rig.folder.files.isEmpty, "непроверенное удалено: \(rig.folder.files)")
            #expect(rig.world.opened == [DisplayLinkDownloads.page], "установщик не открывали")
            #expect(rig.note == ["step": "check", "failure": .string(failure), "version": "17.0"])
        }
    }

    // MARK: Открытие

    @Test("Установщик не открылся — страница в браузере (проверенный файл остаётся); не открылась и она — отказ словами")
    func openFails() async {
        let rig = Rig()
        rig.world.change { $0.fileOpens = false }
        #expect(await rig.install() == .openedDownloadPage)
        #expect(rig.world.opened == [rig.folder.installer, DisplayLinkDownloads.page])
        #expect(rig.folder.files == [LiveDisplayLinkInstaller.fileName])
        #expect(rig.note == ["step": "open", "failure": "workspace", "version": "17.0"])

        let nothing = Rig()
        nothing.world.change {
            $0.page = .failure(URLError(.timedOut))
            $0.pageOpens = false
        }
        #expect(await nothing.install() == .failed("не получилось открыть страницу DisplayLink"))
    }

    // MARK: Нажатия и отмена

    @Test("Второе нажатие, пока скачивается первое, не качает ещё раз — «уже скачивается»; первое доходит до конца, потом можно снова")
    func oneAtATime() async {
        let rig = Rig()
        let latch = Latch()
        rig.world.change { $0.hold = { await latch.wait() } }
        let first = Task { await rig.install() }
        await waitUntil { rig.world.downloads.count == 1 }
        #expect(await rig.install() == .failed("установщик DisplayLink уже скачивается"))
        #expect(rig.world.downloads.count == 1)
        await latch.open()
        #expect(await first.value == .openedInstaller)
        #expect(await rig.install() == .openedInstaller, "после конца — снова можно")
        #expect(rig.world.downloads.count == 2)
    }

    @Test("Скачивание отменили — ничего не открыто и не оставлено: «скачивание прервано»")
    func cancelled() async {
        let rig = Rig()
        rig.world.change { $0.hold = { try await Task.sleep(for: .seconds(30)) } }
        let task = Task { await rig.install() }
        await waitUntil { rig.world.downloads.count == 1 }
        task.cancel()
        #expect(await task.value == .failed("скачивание прервано"))
        #expect(rig.world.opened.isEmpty && rig.folder.files.isEmpty)
        #expect(rig.note == ["step": "download", "failure": "cancelled", "version": "17.0"])
    }

    // MARK: Журнал, доля, метки, папка

    @Test("Журнал службы: где закончили и почему — метками; ни адресов, ни путей")
    func journalHasNoAddresses() async throws {
        let ok = Rig()
        _ = await ok.install()
        let missing = Rig()
        missing.world.change { $0.payload = .failure(LiveDisplayLinkInstaller.HTTPStatus(code: 404)) }
        _ = await missing.install()
        let forged = Rig()
        forged.world.change { $0.signature = .init(exitCode: 1, output: "Status: no signature") }
        _ = await forged.install()

        let encoder = JSONLEventLog.encoder()
        let events = (ok.log.events + missing.log.events + forged.log.events).filter { $0.kind == "displaylink.download" }
        #expect(events.count == 3, "одно событие на нажатие")
        for event in events {
            let line = String(decoding: try encoder.encode(event), as: UTF8.self)
            for secret in ["/", "://", "synaptics", ".pkg", "Caches", "monitor-displaylink-tests"] {
                #expect(!line.contains(secret), "в журнале «\(secret)»: \(line)")
            }
        }
    }

    @Test("Доля для окна: только вперёд, не чаще 10 раз в секунду; первое значение и 1 — всегда, 1 — один раз")
    func progressRelay() {
        let start = ContinuousClock.now
        let clock = Box(start)
        let seen = Box<[Double]>([])
        let relay = ProgressRelay({ value in seen.withLock { $0.append(value) } }, now: { clock.withLock { $0 } })
        func at(_ milliseconds: Int, _ value: Double) {
            clock.withLock { $0 = start.advanced(by: .milliseconds(milliseconds)) }
            relay.report(value)
        }
        at(0, 0)  // первое — всегда
        at(10, 0.05)  // чаще 10 раз в секунду — нет
        at(90, 0.1)  // 90 мс после прошлого — нет
        at(120, 0.2)  // 120 мс — да
        at(400, 0.15)  // назад — нет
        at(410, 0.9)  // вперёд, 290 мс после прошлого — да
        at(420, 1)  // 1 — всегда, даже сразу
        at(900, 1)  // повтор 1 — нет
        at(950, .nan)  // не число — 0, назад — нет
        at(990, 7)  // больше 1 — это 1, повтор — нет
        #expect(seen.withLock { $0 } == [0, 0.2, 0.9, 1])
    }

    @Test("Метки сбоев для журнала: нет сети, срок, отмена, ответ не 200, файл, прочая сеть")
    func labels() {
        #expect(LiveDisplayLinkInstaller.label(URLError(.notConnectedToInternet)) == "offline")
        #expect(LiveDisplayLinkInstaller.label(URLError(.dataNotAllowed)) == "offline")
        #expect(LiveDisplayLinkInstaller.label(URLError(.timedOut)) == "timeout")
        #expect(LiveDisplayLinkInstaller.label(URLError(.cancelled)) == "cancelled")
        #expect(LiveDisplayLinkInstaller.label(CancellationError()) == "cancelled")
        #expect(LiveDisplayLinkInstaller.label(LiveDisplayLinkInstaller.HTTPStatus(code: 404)) == "http")
        #expect(LiveDisplayLinkInstaller.label(URLError(.cannotFindHost)) == "network", "имя сайта не нашлось — может, сайт закрыт: страница в браузере")
        #expect(LiveDisplayLinkInstaller.label(CocoaError(.fileWriteNoPermission)) == "file")
    }

    @Test("Папка установщика — в кэше программы, по идентификатору папки данных (у отладочной сборки — своя)")
    func cacheFolder() {
        let release = LiveDisplayLinkInstaller.cacheFolder(for: .live(bundleIdentifier: "agency.uxcode.monitor"))
        #expect(release.path.hasSuffix("/Library/Caches/agency.uxcode.monitor/DisplayLink"), "\(release.path)")
        #expect(release.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
        let dev = LiveDisplayLinkInstaller.cacheFolder(for: .live(bundleIdentifier: "agency.uxcode.monitor.dev"))
        #expect(dev.path.hasSuffix("/Library/Caches/agency.uxcode.monitor.dev/DisplayLink"), "\(dev.path)")
    }
}

// MARK: - Настоящие скачивание и чтение страницы — на сайте в памяти

/// Сайт в памяти: отвечает на адреса `https://stub.invalid/…` (домена `.invalid` не бывает), без сети. Тело отдаётся двумя кусками с
/// длиной в заголовке — как настоящий сайт, с типом `text/plain`.
private final class StubSite: URLProtocol {
    static let package = Data("xar!".utf8) + Data(repeating: 0x2A, count: 4_000)

    static var configuration: URLSessionConfiguration {
        let configuration = LiveDisplayLinkInstaller.sessionConfiguration(request: 5, resource: 10)
        configuration.protocolClasses = [StubSite.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let (status, body): (Int, Data) =
            switch url.path {
            case "/installer.pkg": (200, Self.package)
            case "/page": (200, Data("<html>страница</html>".utf8))
            default: (404, Data("<html>Not Found</html>".utf8))
            }
        let headers = ["Content-Length": "\(body.count)", "Content-Type": "text/plain"]
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let half = body.count / 2
        client.urlProtocol(self, didLoad: body.subdata(in: 0..<half))
        client.urlProtocol(self, didLoad: body.subdata(in: half..<body.count))
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Установка DisplayLink Manager: настоящие скачивание и чтение страницы на сайте в памяти", .timeLimit(.minutes(1)))
struct DisplayLinkTransferTests {
    @Test("Скачивание: файл целиком на месте, доля растёт до 1; ответ 404 — ошибка с кодом, файла нет")
    func download() async throws {
        let folder = CacheFolder()
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let target = folder.url.appending(path: "x.download")
        let seen = Box<[Double]>([])
        try await FileDownload.run(
            from: URL(string: "https://stub.invalid/installer.pkg")!, to: target, configuration: StubSite.configuration,
            progress: { value in seen.withLock { $0.append(value) } })
        #expect(try Data(contentsOf: target) == StubSite.package)
        let values = seen.withLock { $0 }
        #expect(values.last == 1 && values == values.sorted(), "\(values)")

        let missing = folder.url.appending(path: "y.download")
        await #expect(throws: LiveDisplayLinkInstaller.HTTPStatus(code: 404)) {
            try await FileDownload.run(
                from: URL(string: "https://stub.invalid/nothing")!, to: missing, configuration: StubSite.configuration, progress: { _ in })
        }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test("Страница: 200 — текст; не 200 — ошибка с кодом")
    func page() async throws {
        let text = try await LiveDisplayLinkInstaller.fetchPage(URL(string: "https://stub.invalid/page")!, configuration: StubSite.configuration)
        #expect(text == "<html>страница</html>")
        await #expect(throws: LiveDisplayLinkInstaller.HTTPStatus(code: 404)) {
            _ = try await LiveDisplayLinkInstaller.fetchPage(URL(string: "https://stub.invalid/gone")!, configuration: StubSite.configuration)
        }
    }
}
