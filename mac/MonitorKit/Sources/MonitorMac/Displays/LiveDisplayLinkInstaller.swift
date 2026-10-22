import AppKit
import Darwin
import Foundation
import MonitorCore
import MonitorDisplays
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Установка DisplayLink Manager по нажатию владельца. Страница загрузок Synaptics → самый новый выпуск (`DisplayLinkDownloads`) → его
// установщик целиком в папку кэша программы (`~/Library/Caches/agency.uxcode.monitor[.dev]/DisplayLink/`, прежний файл заменяется) →
// проверка: архив xar и `pkgutil --check-signature` (код 0, подписан DisplayLink Corp, заверен Apple) → открыть «Установщиком» macOS.
// Вперёд «Установщик» выводит система — это ответ на нажатие владельца, своего `activate` нет. Дальше человек проходит шаги установщика
// сам (лицензия и пароль администратора — там же): сами ничего не ставим и прав администратора не просим. Карантина на файле нет (его
// ставят браузеры), поэтому проверку, которую сделал бы Gatekeeper (подпись Developer ID, нотаризация), служба делает сама и строже:
// подписать должна именно DisplayLink Corp.
//
// Не вышло на любом шаге — страница загрузок в браузере (человек скачает оттуда); скачанное, но не проверенное, удаляется. Нет
// интернета — страница не поможет: так и говорим, ничего не открывая. Задачу отменили — ничего не открываем. Одна установка за раз.
// Журнал — `displaylink.download`: где закончили (`step`), короткая метка причины (`failure`), номер выпуска и код ответа сайта; без
// адресов и путей (итог для окна пишет мост — `displaylink.install`).
//
// ⛔ Тесты подставляют свой «мир» (`World`): сеть, `pkgutil` и NSWorkspace в них не зовутся — иначе установщик открылся бы на экране
// владельца. Настоящий мир (`World.live`) создаёт только `init(folder:sink:)`, а его зовёт оболочка программы.
// ═══════════════════════════════════════════════════════════════════════════════

public final class LiveDisplayLinkInstaller: DisplayLinkInstalling, Sendable {
    /// Что служба делает с миром: в программе — сеть, `pkgutil` и NSWorkspace (`World.live`), в тестах — подставное.
    struct World: Sendable {
        /// Текст страницы. Ответ не 200 — `HTTPStatus`; нет сети, срок вышел — `URLError`.
        var fetchPage: @Sendable (URL) async throws -> String
        /// Скачать файл целиком в `to` (папка есть, файла нет); доля 0…1 — в третий аргумент.
        var download: @Sendable (_ from: URL, _ to: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
        /// Код и вывод `pkgutil --check-signature`; `nil` — не запустился или не ответил за минуту.
        var checkSignature: @Sendable (URL) async -> SignatureReport?
        /// Открыть файл установщика («Установщиком» macOS) или страницу (браузером). `false` — система не открыла.
        var open: @Sendable (URL) async -> Bool
    }

    /// Что сказал `pkgutil --check-signature`.
    struct SignatureReport: Sendable, Equatable {
        var exitCode: Int32
        var output: String
    }

    /// Сайт ответил не 200.
    struct HTTPStatus: Error, Equatable {
        var code: Int
    }

    /// Имя установщика в папке кэша: новый заменяет прежний.
    static let fileName = "DisplayLink Manager.pkg"
    static let offlineText = "нет подключения к интернету"
    static let cancelledText = "скачивание прервано"
    static let busyText = "установщик DisplayLink уже скачивается"
    static let pageFailedText = "не получилось открыть страницу DisplayLink"

    private let folder: URL
    private let sink: any EventSink
    private let world: World
    private let running = Mutex(false)

    /// - Parameters:
    ///   - folder: куда класть установщик (`cacheFolder(for:)`).
    ///   - sink: журнал (`displaylink.download`).
    public convenience init(folder: URL, sink: any EventSink = NullEventSink()) {
        self.init(folder: folder, sink: sink, world: .live)
    }

    init(folder: URL, sink: any EventSink, world: World) {
        self.folder = folder
        self.sink = sink
        self.world = world
    }

    /// `~/Library/Caches/<идентификатор программы>/DisplayLink/`: идентификатор тот же, что у папки данных (у отладочной сборки — свой).
    public static func cacheFolder(for paths: MonitorPaths) -> URL {
        paths.home.appending(path: "Library/Caches/\(paths.dataRoot.lastPathComponent)/DisplayLink", directoryHint: .isDirectory)
    }

    // MARK: Установка

    public func install(progress: @escaping @Sendable (Double) -> Void) async -> DisplayLinkInstallOutcome {
        let free = running.withLock { running -> Bool in
            guard !running else { return false }
            running = true
            return true
        }
        // Второе нажатие, пока идёт первое, не качает тот же файл ещё раз (окно таких нажатий и не пропускает).
        guard free else { return .failed(Self.busyText) }
        defer { running.withLock { $0 = false } }
        let relay = ProgressRelay(progress)
        relay.report(0)
        var note = Note()
        let outcome = await attempt(relay, &note)
        sink.record(note.event)
        return outcome
    }

    private func attempt(_ relay: ProgressRelay, _ note: inout Note) async -> DisplayLinkInstallOutcome {
        // 1. Страница загрузок и самый новый выпуск на ней.
        let html: String
        do {
            html = try await world.fetchPage(DisplayLinkDownloads.page)
        } catch {
            note.stop("page", error)
            return await recover(from: error)
        }
        guard let release = DisplayLinkDownloads.latestRelease(in: html) else {
            note.stop("link", "not_found")
            return await openPage()
        }
        note.version = release.version

        // 2. Установщик целиком — под временным именем: недокачанное и непроверенное не встаёт на место установщика.
        let part = folder.appending(path: "\(UUID().uuidString).download")
        do {
            try prepareFolder()
            try await world.download(release.installer, part) { relay.report($0) }
        } catch {
            remove(part)
            note.stop("download", error)
            return await recover(from: error)
        }
        relay.report(1)

        // 3. Тот ли это файл: архив xar, подпись DisplayLink Corp, заверен Apple. Проверенный встаёт на место прежнего одним
        // переименованием: открытый «Установщиком» прежний файл не пропадает у него из-под рук посреди шагов.
        if let failure = await check(part) {
            remove(part)
            note.stop("check", failure)
            return await openPage()
        }
        let installer = folder.appending(path: Self.fileName)
        guard Darwin.rename(part.path(percentEncoded: false), installer.path(percentEncoded: false)) == 0 else {
            remove(part)
            note.stop("check", "file")
            return await openPage()
        }

        // 4. Открыть: запустится «Установщик» macOS.
        if Task.isCancelled {
            note.stop("open", "cancelled")
            return .failed(Self.cancelledText)
        }
        guard await world.open(installer) else {
            note.stop("open", "workspace")
            return await openPage()
        }
        note.step = "opened"
        return .openedInstaller
    }

    /// Почему файл — не настоящий установщик (метка для журнала); `nil` — настоящий.
    private func check(_ file: URL) async -> String? {
        guard DisplayLinkDownloads.looksLikeInstaller(Self.head(of: file)) else { return "not_package" }
        guard let report = await world.checkSignature(file) else { return "pkgutil" }
        return DisplayLinkDownloads.isGenuine(signatureReport: report.output, exitCode: report.exitCode) ? nil : "signature"
    }

    /// После сбоя сети: нет интернета или задачу отменили — ничего не открываем; иначе — страница загрузок.
    private func recover(from error: any Error) async -> DisplayLinkInstallOutcome {
        switch Self.label(error) {
        case "offline": return .failed(Self.offlineText)
        case "cancelled": return .failed(Self.cancelledText)
        default: return await openPage()
        }
    }

    /// Страница загрузок в браузере: человек скачает оттуда сам.
    private func openPage() async -> DisplayLinkInstallOutcome {
        if Task.isCancelled { return .failed(Self.cancelledText) }
        return await world.open(DisplayLinkDownloads.page) ? .openedDownloadPage : .failed(Self.pageFailedText)
    }

    /// Папка есть; недокачанные куски прежних попыток убраны (установка одна за раз, программа — в одной копии: чужих кусков тут нет).
    private func prepareFolder() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let leftovers = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for leftover in leftovers where leftover.pathExtension == "download" {
            try? manager.removeItem(at: leftover)
        }
    }

    private func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }

    /// Первые четыре байта файла: по ним видно, архив ли это xar.
    static func head(of file: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) ?? Data()
    }

    /// Короткая метка сбоя для журнала. `offline` — сети нет вовсе (страница в браузере тоже не откроется).
    static func label(_ error: any Error) -> String {
        if error is CancellationError { return "cancelled" }
        if error is HTTPStatus { return "http" }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive: return "offline"
            case .cancelled: return "cancelled"
            case .timedOut: return "timeout"
            default: return "network"
            }
        }
        if error is CocoaError { return "file" }
        return "other"
    }

    /// Что записать в журнал: где закончили и почему — метками, без адресов и путей.
    struct Note {
        var step = "page"
        var failure: String?
        var version: String?
        var http: Int?

        mutating func stop(_ step: String, _ failure: String) {
            self.step = step
            self.failure = failure
        }

        mutating func stop(_ step: String, _ error: any Error) {
            stop(step, LiveDisplayLinkInstaller.label(error))
            if let status = error as? HTTPStatus { http = status.code }
        }

        var event: LogEvent {
            var fields: [String: LogValue] = ["step": .string(step)]
            if let failure { fields["failure"] = .string(failure) }
            if let version { fields["version"] = .string(version) }
            if let http { fields["http"] = .int(http) }
            return LogEvent("displaylink.download", fields)
        }
    }
}

// MARK: - Настоящий мир

extension LiveDisplayLinkInstaller.World {
    /// Сеть, `pkgutil`, NSWorkspace. Только для программы: в тестах не создаётся.
    static var live: Self {
        Self(
            fetchPage: { try await LiveDisplayLinkInstaller.fetchPage($0) },
            download: { try await FileDownload.run(from: $0, to: $1, progress: $2) },
            checkSignature: { await LiveDisplayLinkInstaller.pkgutilReport($0) },
            open: { await LiveDisplayLinkInstaller.open($0) })
    }
}

extension LiveDisplayLinkInstaller {
    /// Сессия без памяти (ни куки, ни кэша): страница всегда свежая, сайт нас не запоминает. Без сети — ошибка сразу, а не ожидание.
    static func sessionConfiguration(request: TimeInterval, resource: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = request
        configuration.timeoutIntervalForResource = resource
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return configuration
    }

    /// Текст страницы загрузок (~80 КБ): не дольше минуты, ответ не 200 — `HTTPStatus`. `configuration` — подставная только в тестах.
    static func fetchPage(_ url: URL, configuration: URLSessionConfiguration = sessionConfiguration(request: 20, resource: 60)) async throws -> String {
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw HTTPStatus(code: status) }
        return String(decoding: data, as: UTF8.self)
    }

    /// `pkgutil --check-signature <файл>`. Проверка нотаризации может сходить в сеть — ждём не дольше минуты, потом снимаем.
    static func pkgutilReport(_ file: URL) async -> SignatureReport? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: LiveDisplayLinkInstaller.runPkgutil(file))
            }
        }
    }

    private static func runPkgutil(_ file: URL) -> SignatureReport? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
        process.arguments = ["--check-signature", file.path(percentEncoded: false)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit else { return nil }
        return SignatureReport(exitCode: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
    }

    /// Открыть по нажатию владельца: файл — «Установщиком» macOS (а не тем, что назначено для .pkg), страницу — браузером. Вперёд они
    /// выходят сами — это ответ системы на нажатие; своего `activate` у PANO нет.
    @MainActor
    static func open(_ url: URL) async -> Bool {
        guard url.isFileURL, let installerApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.installer") else {
            return NSWorkspace.shared.open(url)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: installerApp, configuration: configuration)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Доля скачанного

/// Доля скачанного для окна: только вперёд, не чаще раза в `gap` (10 раз в секунду); первое значение и 1 — всегда.
final class ProgressRelay: Sendable {
    private struct State {
        var value = -1.0
        var last: ContinuousClock.Instant?
    }

    private let sink: @Sendable (Double) -> Void
    private let gap: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let state = Mutex(State())

    init(_ sink: @escaping @Sendable (Double) -> Void, gap: Duration = .milliseconds(100), now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.sink = sink
        self.gap = gap
        self.now = now
    }

    func report(_ raw: Double) {
        let value = raw.isFinite ? min(1, max(0, raw)) : 0
        let instant = now()
        let pass = state.withLock { state -> Bool in
            guard value > state.value else { return false }
            if value < 1, let last = state.last, instant - last < gap { return false }
            state.value = value
            state.last = instant
            return true
        }
        if pass { sink(value) }
    }
}

// MARK: - Скачивание файла

/// Скачивание одного файла задачей скачивания URLSession: у неё есть доля готовности (у `data(for:)` её нет), и файл ложится на диск
/// целиком, минуя память. Ответ не 200 — ошибка `HTTPStatus`, файл не кладётся. Отмена задачи Swift отменяет и скачивание.
final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, any Error>?
        var placed: Result<Void, any Error>?
    }

    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private let state = Mutex(State())

    private init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    /// Скачать `url` в `destination` (папка есть, файла нет): ждать отклика не дольше 30 с, всё скачивание — не дольше 10 минут
    /// (~11 МБ). `configuration` — подставная только в тестах.
    static func run(
        from url: URL,
        to destination: URL,
        configuration: URLSessionConfiguration = LiveDisplayLinkInstaller.sessionConfiguration(request: 30, resource: 600),
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let delegate = FileDownload(destination: destination, progress: progress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                delegate.state.withLock { $0.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        // Размер не сообщён — доли нет, будет только итог.
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Временный файл URLSession удаляет сразу после возврата отсюда: переносим здесь же.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let placed: Result<Void, any Error>
        if status == 200 {
            placed = Result { try FileManager.default.moveItem(at: location, to: destination) }
        } else {
            placed = .failure(LiveDisplayLinkInstaller.HTTPStatus(code: status))
        }
        state.withLock { $0.placed = placed }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result) = state.withLock { state -> (CheckedContinuation<Void, any Error>?, Result<Void, any Error>) in
            let continuation = state.continuation
            state.continuation = nil
            if let error { return (continuation, .failure(error)) }
            return (continuation, state.placed ?? .failure(URLError(.badServerResponse)))
        }
        continuation?.resume(with: result)
    }
}
