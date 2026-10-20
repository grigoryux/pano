import Foundation
import MonitorCore

/// Журнал из файла `events.jsonl` (его пишет `JSONLEventLog`): читает хвост файла, а если строк мало — хвост
/// прошлого файла (`events.jsonl.1`). Битые и обрезанные строки пропускает: журнал не роняет окно.
public struct FileEventJournal: EventJournal {
    public let url: URL
    /// Сколько байт с конца файла читать за раз.
    public let tailBytes: Int

    public init(url: URL, tailBytes: Int = 512 * 1024) {
        self.url = url
        self.tailBytes = max(4_096, tailBytes)
    }

    public func recent(limit: Int) async -> [LogEvent] {
        guard limit > 0 else { return [] }
        var events = Self.read(url, tailBytes: tailBytes)
        if events.count < limit {
            let previous = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".1")
            events = Self.read(previous, tailBytes: tailBytes) + events
        }
        return Array(events.suffix(limit))
    }

    /// События из хвоста одного файла; первая строка среза, если срез начался не с начала файла, обрезана — её пропускаем.
    static func read(_ url: URL, tailBytes: Int) -> [LogEvent] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        let decoder = JSONLEventLog.decoder()
        return lines.compactMap { try? decoder.decode(LogEvent.self, from: Data($0)) }
    }
}
