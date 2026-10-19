import Foundation
import Testing
@testable import MonitorCore

@Suite("Журнал событий")
struct EventLogTests {
    @Test("Событие пишется одной строкой JSON и читается обратно")
    func lineRoundTrip() throws {
        let dir = TempDir()
        let log = JSONLEventLog(url: dir.file("events.jsonl"))
        let when = Date(timeIntervalSince1970: 1_760_000_000.123)
        log.record(LogEvent("display.reconfig", ["count": 4, "flags": "add", "complete": true, "ratio": 0.5], at: when))
        let text = try String(contentsOf: dir.file("events.jsonl"), encoding: .utf8)
        let lines = text.split(separator: "\n")
        #expect(lines.count == 1)
        let back = try JSONLEventLog.decoder().decode(LogEvent.self, from: Data(lines[0].utf8))
        #expect(back.kind == "display.reconfig")
        #expect(back.fields["count"] == .int(4))
        #expect(back.fields["flags"] == .string("add"))
        #expect(back.fields["complete"] == .bool(true))
        #expect(back.fields["ratio"] == .double(0.5))
        #expect(abs(back.time.timeIntervalSince(when)) < 0.001, "миллисекунды сохраняются")
        #expect(StoreFile.permissions(dir.file("events.jsonl")) == 0o600)
    }

    @Test("При превышении размера файл сдвигается, хранится заданное число копий")
    func rotation() throws {
        let dir = TempDir()
        let url = dir.file("events.jsonl")
        let log = JSONLEventLog(url: url, maxBytes: 1_000, keep: 2)
        for index in 0..<60 {
            log.record(LogEvent("tick", ["n": .int(index), "pad": "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"]))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).sorted()
        #expect(names == ["events.jsonl", "events.jsonl.1", "events.jsonl.2"], "\(names)")
        #expect(StoreFile.size(url) <= 1_000)
        #expect(log.failures == 0)
    }

    @Test("Журнал в памяти для тестов хранит порядок событий")
    func memoryLog() {
        let log = MemoryEventLog()
        log.record(LogEvent("a"))
        log.record(LogEvent("b"))
        #expect(log.kinds() == ["a", "b"])
    }

    @Test("Запись в недоступное место не роняет, а считается ошибкой")
    func failureIsCounted() {
        let log = JSONLEventLog(url: URL(fileURLWithPath: "/dev/null/events.jsonl"))
        log.record(LogEvent("x"))
        #expect(log.failures == 1)
    }
}

@Suite("Общие значения: место экрана и фазы")
struct SharedValueTests {
    @Test("Словарь с ключом SlotID пишется в JSON объектом, а не списком пар")
    func slotDictionaryIsObject() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode([SlotID("левая"): 1, SlotID("правая"): 2])
        #expect(String(decoding: data, as: UTF8.self) == #"{"левая":1,"правая":2}"#)
        let back = try JSONDecoder().decode([SlotID: Int].self, from: data)
        #expect(back[SlotID("левая")] == 1)
    }

    @Test("SlotID сравнивается и пишется как строка")
    func slotIDBasics() throws {
        let slot: SlotID = "средняя"
        #expect(slot.description == "средняя")
        #expect(try JSONDecoder().decode(SlotID.self, from: JSONEncoder().encode(slot)) == slot)
        #expect(SlotID("а") < SlotID("б"))
    }

    @Test("Пути: выпускная и отладочная сборки живут в разных папках; чужой идентификатор считается выпускным")
    func pathsByBundleIdentifier() {
        let release = MonitorPaths.live(bundleIdentifier: "agency.uxcode.monitor")
        let dev = MonitorPaths.live(bundleIdentifier: "agency.uxcode.monitor.dev")
        let foreign = MonitorPaths.live(bundleIdentifier: "com.apple.dt.xctest.tool")
        #expect(release.dataRoot.lastPathComponent == "agency.uxcode.monitor")
        #expect(dev.dataRoot.lastPathComponent == "agency.uxcode.monitor.dev")
        #expect(release.logsRoot.lastPathComponent == "Monitor")
        #expect(dev.logsRoot.lastPathComponent == "Monitor-dev")
        #expect(foreign == release)
    }

    @Test("Временные пути лежат внутри одной папки")
    func temporaryPaths() {
        let root = URL(fileURLWithPath: "/tmp/monitor-x", isDirectory: true)
        let paths = MonitorPaths.temporary(root: root)
        for url in [paths.layoutsFile, paths.windowsFile, paths.settingsFile, paths.eventsFile] {
            #expect(url.path.hasPrefix(root.path))
        }
    }

    @Test("Эпоха и фазы сравниваются по значению")
    func phaseEquality() {
        let geometry = DisplayGeometry(runtimeID: 4, bounds: CGRect(x: 0, y: -1280, width: 2048, height: 1280))
        let epoch = DisplayEpoch(number: 1, fingerprint: "abc", isComplete: true, slots: ["средняя": geometry])
        #expect(DisplayPhase.verified(epoch) == .verified(epoch))
        #expect(DisplayPhase.unstable(since: Date(timeIntervalSince1970: 1)) != .degraded(reason: "x"))
    }
}
