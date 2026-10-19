import Darwin
import Foundation

/// Файлы данных: атомарная запись (временный файл рядом → `rename`), права 0600 у файлов и 0700 у папок,
/// битый файл откладывается в сторону, а не роняет программу.
///
/// Перенесено из DeskOS (`LimitsCore/Store/StoreFile.swift`, коммит 0e5337c): открытый доступ, без ключа шифрования.
public enum StoreFile {
    public enum Failure: Error, Equatable {
        case io(Int32)
    }

    /// Сколько отложенных битых копий хранить на файл.
    public static let quarantineKeep = 3

    /// Папка с правами 0700 (создаётся со всеми недостающими родителями).
    public static func ensureDirectory(_ url: URL) throws {
        let path = url.path
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        if chmod(path, 0o700) != 0 { throw Failure.io(errno) }
    }

    /// Записывает файл целиком: либо новое содержимое, либо прежнее — половинчатого не бывает.
    public static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try ensureDirectory(directory)
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        let descriptor = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Failure.io(errno) }
        var finished = false
        defer {
            if !finished { unlink(temp.path) }
        }
        do {
            try writeAll(data, to: descriptor)
            _ = fsync(descriptor)
        } catch {
            close(descriptor)
            throw error
        }
        guard close(descriptor) == 0 else { throw Failure.io(errno) }
        guard rename(temp.path, url.path) == 0 else { throw Failure.io(errno) }
        finished = true
    }

    /// Дописывает строку в конец файла (история): файл создаётся с правами 0600.
    public static func append(_ line: Data, to url: URL) throws {
        try ensureDirectory(url.deletingLastPathComponent())
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Failure.io(errno) }
        defer { close(descriptor) }
        try writeAll(line, to: descriptor)
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard var pointer = buffer.baseAddress else { return }
            var left = buffer.count
            while left > 0 {
                let written = Darwin.write(descriptor, pointer, left)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw Failure.io(errno)
                }
                left -= written
                pointer += written
            }
        }
    }

    /// Битый файл → `<имя>.bad-<время UTC>`; рядом может лежать несколько таких.
    @discardableResult
    public static func quarantine(_ url: URL, now: Date) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var target = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).bad-\(formatter.string(from: now))")
        var attempt = 1
        while FileManager.default.fileExists(atPath: target.path) {
            attempt += 1
            target = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).bad-\(formatter.string(from: now))-\(attempt)")
        }
        guard rename(url.path, target.path) == 0 else {
            // Отложить не вышло — файл всё равно не читается; убрать, чтобы следующая запись легла чисто.
            unlink(url.path)
            return nil
        }
        // Битые копии не копятся без предела: остаются три последние (имя с временем — порядок по имени).
        let prefix = "\(url.lastPathComponent).bad-"
        let directory = url.deletingLastPathComponent()
        let copies = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix(prefix) }
            .sorted()
        for name in copies.dropLast(quarantineKeep) {
            unlink(directory.appendingPathComponent(name).path)
        }
        return target
    }

    /// Права файла или папки (для проверок).
    public static func permissions(_ url: URL) -> Int? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Int(info.st_mode & 0o777)
    }

    /// Размер файла в байтах; нет файла — 0.
    public static func size(_ url: URL) -> Int {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return 0 }
        return Int(info.st_size)
    }
}
