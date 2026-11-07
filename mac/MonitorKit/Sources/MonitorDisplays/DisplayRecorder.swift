import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Запись реальности (ступень L0 плана). Пока работает программа, в журнал `events.jsonl` ложится всё, что происходит
// с экранами при пробуждении и переподключении: когда пришёл колбэк, какой набор экранов в какую секунду. Это единственный
// способ узнать, как экраны собираются ПРИ ВСТАВКЕ КАБЕЛЯ: замер 19.10 снят после пробуждения из гибернации.
//
// Ничего не применяет и не меняет. В журнал не попадают имена приложений и заголовки окон (только имена мониторов
// из паспорта).
// ═══════════════════════════════════════════════════════════════════════════════

public enum PowerEvent: String, Sendable, Equatable {
    case sleep
    case wake
    case screensSleep = "screens.sleep"
    case screensWake = "screens.wake"
}

/// «Намёк», что что-то изменилось. Сам по себе ничего не значит: состояние всегда перечитывается заново.
public enum DisplayHint: Sendable, Equatable {
    case reconfigure(flags: UInt32, displayID: UInt32)
    case power(PowerEvent)
}

public enum ReconfigFlags {
    /// Имена битов `CGDisplayChangeSummaryFlags`.
    public static func names(_ raw: UInt32) -> [String] {
        let table: [(UInt32, String)] = [
            (1 << 0, "begin"), (1 << 1, "moved"), (1 << 2, "set_main"), (1 << 3, "set_mode"),
            (1 << 4, "add"), (1 << 5, "remove"), (1 << 8, "enabled"), (1 << 9, "disabled"),
            (1 << 10, "mirror"), (1 << 11, "unmirror"), (1 << 12, "desktop_shape"),
        ]
        return table.filter { raw & $0.0 != 0 }.map(\.1)
    }
}

/// Как набор экранов записывается в журнал.
public enum DisplayEventFormat {
    /// Компактная запись экранов рабочего стола: `имя|номер|id|x,y,WxH@hz`, через `;`. Встроенный — `builtin`.
    public static func keys(of snapshot: DisplaySnapshot) -> String {
        let active = snapshot.active
        let ordinals = Ordinals.assign(active)
        return active
            .sorted { ($0.evidence.unit, $0.runtimeID) < ($1.evidence.unit, $1.runtimeID) }
            .map { display in
                let name = display.evidence.isBuiltin ? "builtin" : display.evidence.name
                let b = display.bounds
                return "\(name)|\(ordinals[display.runtimeID] ?? 0)|\(display.runtimeID)|\(Int(b.origin.x)),\(Int(b.origin.y)),\(Int(b.width))x\(Int(b.height))@\(display.mode.hz)"
            }
            .joined(separator: ";")
    }

    public static func setEvent(snapshot: DisplaySnapshot, reason: String, sinceHintMs: Int?, at time: Date) -> LogEvent {
        var fields: [String: LogValue] = [
            "reason": .string(reason),
            "count": .int(snapshot.displays.count),
            "active": .int(snapshot.active.count),
            // Видеоповторы — отдельным числом: подключены, но на рабочем столе их нет, и в `keys` они не попадают.
            "mirrored": .int(snapshot.mirrored.count),
            "fp": .string(DisplaySetFingerprint.short(DisplaySetFingerprint.make(for: snapshot.displays))),
            "keys": .string(keys(of: snapshot)),
        ]
        if let main = snapshot.mainID { fields["main"] = .int(Int(main)) }
        if let sinceHintMs { fields["since_hint_ms"] = .int(sinceHintMs) }
        return LogEvent("display.set", fields, at: time)
    }
}

/// Сердце записи: принимает «намёки», пишет события и, пока набор экранов меняется, опрашивает его через
/// заданный интервал. Колбэки CoreGraphics могут молчать секундами, пока экраны ещё собираются (замер 19.10: 7,5 с),
/// поэтому ждать колбэков нельзя — набор перечитывается сам, пока не станет тихо.
public actor DisplayRecorderCore<C: Clock> where C.Duration == Duration {
    private let probe: any DisplayProbe
    private let sink: any EventSink
    private let clock: C
    private let pollInterval: Duration
    private let quiet: Duration
    private let wallTime: @Sendable () -> Date
    private let annotator: (@Sendable (DisplaySnapshot) -> [String: LogValue])?

    private var lastSignature: String?
    private var lastHintAt: C.Instant
    private var watchTask: Task<Void, Never>?
    private var reconfigCount = 0

    public init(
        probe: any DisplayProbe,
        sink: any EventSink,
        clock: C,
        pollInterval: Duration = .milliseconds(500),
        quiet: Duration = .seconds(8),
        wallTime: @escaping @Sendable () -> Date = { Date() },
        annotator: (@Sendable (DisplaySnapshot) -> [String: LogValue])? = nil
    ) {
        self.probe = probe
        self.sink = sink
        self.clock = clock
        self.pollInterval = pollInterval
        self.quiet = quiet
        self.wallTime = wallTime
        self.annotator = annotator
        self.lastHintAt = clock.now
    }

    /// Первый снимок при запуске программы: с него начинается журнал.
    public func start() async {
        await probeAndRecord(reason: "start")
    }

    public func ingest(_ hint: DisplayHint) {
        lastHintAt = clock.now
        switch hint {
        case .reconfigure(let flags, let displayID):
            reconfigCount += 1
            sink.record(LogEvent("display.reconfig", [
                "flags": .string(ReconfigFlags.names(flags).joined(separator: ",")),
                "display": .int(Int(displayID)),
                "n": .int(reconfigCount),
            ], at: wallTime()))
            ensureWatching()
        case .power(let event):
            sink.record(LogEvent("power.\(event.rawValue)", [:], at: wallTime()))
            if event == .wake || event == .screensWake { ensureWatching() }
        }
    }

    /// Остановить опрос (при выходе из программы).
    public func stop() {
        watchTask?.cancel()
        watchTask = nil
    }

    /// Идёт ли сейчас наблюдение за набором (после колбэка или пробуждения, пока не стало тихо).
    public var isWatching: Bool { watchTask != nil }

    /// Для тестов: дождаться, пока опрос закончится сам.
    public func waitUntilIdle() async {
        await watchTask?.value
    }

    private func ensureWatching() {
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            await self?.watch()
        }
    }

    private func watch() async {
        var lastChangeAt = clock.now
        while !Task.isCancelled {
            if await probeAndRecord(reason: "poll") { lastChangeAt = clock.now }
            let now = clock.now
            let sinceHint = lastHintAt.duration(to: now)
            let sinceChange = lastChangeAt.duration(to: now)
            if min(sinceHint, sinceChange) >= quiet { break }
            do { try await clock.sleep(for: pollInterval) } catch { break }
        }
        watchTask = nil
        reconfigCount = 0
    }

    /// Читает набор и записывает событие, если он изменился. Возвращает «изменился».
    @discardableResult
    private func probeAndRecord(reason: String) async -> Bool {
        let snapshot = await probe.snapshot()
        let signature = snapshot.signature
        guard signature != lastSignature else { return false }
        lastSignature = signature
        let sinceHint = lastHintAt.duration(to: clock.now)
        let milliseconds = Int(sinceHint.components.seconds * 1_000 + sinceHint.components.attoseconds / 1_000_000_000_000_000)
        var event = DisplayEventFormat.setEvent(snapshot: snapshot, reason: reason, sinceHintMs: milliseconds, at: wallTime())
        // Дополнительные поля от живой оболочки (например, сколько окон лежит на каждом экране): только числа.
        if let extra = annotator?(snapshot) {
            for (key, value) in extra { event.fields[key] = value }
        }
        sink.record(event)
        return true
    }
}
