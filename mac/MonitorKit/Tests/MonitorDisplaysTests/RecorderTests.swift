import CoreGraphics
import Foundation
import MonitorCore
import Synchronization
import Testing
@testable import MonitorDisplays

/// Подставная проба: на каждом сроке ручных часов отдаёт свой снимок; считает обращения.
private final class ClockedProbe: DisplayProbe, @unchecked Sendable {
    private let clock: ManualClock
    private let steps: [(at: Duration, snapshot: DisplaySnapshot)]
    private let counter = Mutex(0)

    init(clock: ManualClock, steps: [(at: Duration, snapshot: DisplaySnapshot)]) {
        self.clock = clock
        self.steps = steps.sorted { $0.at < $1.at }
    }

    var calls: Int { counter.withLock { $0 } }

    func snapshot() async -> DisplaySnapshot {
        counter.withLock { $0 += 1 }
        let now = clock.now.offset
        return (steps.last { $0.at <= now } ?? steps[0]).snapshot
    }
}

/// Двигает ручные часы шагами по полсекунды, пока наблюдение за набором идёт. Перед каждым шагом ждёт настоящим
/// временем, пока наблюдение уснёт на часах (иначе `advance` мог бы опередить задачу, которая ещё не легла спать).
private func drive(_ core: DisplayRecorderCore<ManualClock>, _ clock: ManualClock, maxSteps: Int = 200) async {
    for _ in 0..<maxSteps {
        for _ in 0..<2_000 {
            if clock.sleeperCount >= 1 { break }
            if !(await core.isWatching) { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        guard clock.sleeperCount >= 1 else { return }
        await clock.advance(by: .milliseconds(500))
    }
}

@Suite("Запись событий экранов", .timeLimit(.minutes(1)))
struct RecorderTests {
    @Test("Подпись состояния меняется и от прихода имени монитора: NSScreen может отдать имя позже границ")
    func signatureIncludesNames() {
        let nameless = ObservedDisplay(
            runtimeID: 8,
            evidence: DisplayEvidence(name: "", vendor: 0x9E5, model: 0x1D34, serial: 156, unit: 5, isBuiltin: false),
            isActive: true, bounds: Fixture.right().bounds, mode: Fixture.right().mode)
        let before = DisplaySnapshot(capturedAt: Date(), displays: [nameless], mainID: 8)
        let after = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.right(id: 8)], mainID: 8)
        #expect(before.signature != after.signature)
    }

    @Test("Биты колбэка CoreGraphics получают имена")
    func flagNames() {
        #expect(ReconfigFlags.names((1 << 4) | (1 << 8)) == ["add", "enabled"])
        #expect(ReconfigFlags.names(1 << 0) == ["begin"])
        #expect(ReconfigFlags.names((1 << 5) | (1 << 9)) == ["remove", "disabled"])
        #expect(ReconfigFlags.names(0).isEmpty)
    }

    @Test("Запись набора компактна и не содержит имён приложений: имя|номер|id|положение")
    func compactKeys() {
        let text = DisplayEventFormat.keys(of: Fixture.good())
        #expect(text.contains("builtin|0|1|0,0,2056x1329@120.0"))
        #expect(text.contains("TriFold-L|0|2|-2048,-1280,2048x1280@60.0"))
        #expect(text.contains("TriFold-R|0|10|2056,-1421,2560x1600@60.0"), "хвост пробелов обрезан")
        #expect(!text.contains("    "))
    }

    @Test("Видеоповтор считается отдельно: в «экранах» он есть, на рабочем столе и в записи набора — нет")
    func mirrorCountedSeparately() {
        let hidden = Fixture.newTripleSnapshot(phantomMirrorOf: Fixture.newMiddle().runtimeID, phantomNamed: false)
        let event = DisplayEventFormat.setEvent(snapshot: hidden, reason: "poll", sinceHintMs: nil, at: Date(timeIntervalSince1970: 1_760_000_000))
        #expect(event.fields["count"] == .int(5))
        #expect(event.fields["active"] == .int(4))
        #expect(event.fields["mirrored"] == .int(1))
        guard case .string(let keys)? = event.fields["keys"] else {
            Issue.record("в записи набора нет поля keys")
            return
        }
        #expect(!keys.contains("|5|"), "повтора в записи набора нет: \(keys)")
        #expect(keys.split(separator: ";").count == 4)
        let visible = DisplayEventFormat.setEvent(snapshot: Fixture.newTripleSnapshot(), reason: "poll", sinceHintMs: nil, at: Date())
        #expect(visible.fields["mirrored"] == .int(0) && visible.fields["active"] == .int(5))
        #expect(visible.fields["fp"] != event.fields["fp"], "второй вход на столе — другой набор")
    }

    @Test("Колбэк пишется сразу, набор перечитывается сам, пока он меняется; ждать колбэков не нужно")
    func pollsWhileSetChangesAndStopsWhenQuiet() async {
        let clock = ManualClock()
        let log = MemoryEventLog()
        let two = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.left(), Fixture.middle()], mainID: 2)
        let three = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1)
        let probe = ClockedProbe(clock: clock, steps: [
            (.zero, two),
            (.seconds(3), three),
            (.seconds(7), Fixture.good()),
        ])
        let core = DisplayRecorderCore(probe: probe, sink: log, clock: clock, wallTime: { Date(timeIntervalSince1970: 1_760_000_000) })
        await core.start()
        #expect(log.kinds() == ["display.set"], "начало журнала — снимок при запуске")

        await core.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: 4))
        #expect(log.kinds() == ["display.set", "display.reconfig"])
        #expect(log.events[1].fields["flags"] == .string("add,enabled"))

        // Колбэков больше нет, но набор меняется на 3-й и 7-й секундах: опрос раз в полсекунды это видит.
        await drive(core, clock)
        let sets = log.events.filter { $0.kind == "display.set" }
        #expect(sets.count == 3, "две перемены набора после первого снимка: \(sets.count)")
        #expect(sets.map { $0.fields["active"] } == [.int(2), .int(3), .int(4)])
        #expect(sets.last?.fields["fp"] == .string(DisplaySetFingerprint.short(DisplaySetFingerprint.make(for: Fixture.good().displays))))

        await core.waitUntilIdle()
        let callsAfterQuiet = probe.calls
        await clock.advance(by: .seconds(30))
        #expect(probe.calls == callsAfterQuiet, "в тишине опрос остановился")
        await core.stop()
    }

    @Test("Живая оболочка может дописать в запись набора свои числа (например, окна по экранам)")
    func annotatorFieldsAreAdded() async {
        let clock = ManualClock()
        let log = MemoryEventLog()
        let probe = ClockedProbe(clock: clock, steps: [(.zero, Fixture.good())])
        let core = DisplayRecorderCore(
            probe: probe, sink: log, clock: clock, annotator: { snapshot in ["win": .string("1:2;10:4"), "n": .int(snapshot.active.count)] })
        await core.start()
        #expect(log.events.first?.fields["win"] == .string("1:2;10:4"))
        #expect(log.events.first?.fields["n"] == .int(4))
        await core.stop()
    }

    @Test("Один и тот же набор подряд не пишется повторно")
    func unchangedSetIsNotDuplicated() async {
        let clock = ManualClock()
        let log = MemoryEventLog()
        let probe = ClockedProbe(clock: clock, steps: [(.zero, Fixture.good())])
        let core = DisplayRecorderCore(probe: probe, sink: log, clock: clock)
        await core.start()
        await core.ingest(.reconfigure(flags: 1, displayID: 1))
        await core.ingest(.reconfigure(flags: 2, displayID: 1))
        await drive(core, clock)
        await core.waitUntilIdle()
        #expect(log.kinds().filter { $0 == "display.set" }.count == 1)
        #expect(log.kinds().filter { $0 == "display.reconfig" }.count == 2)
        await core.stop()
    }

    @Test("Сон и пробуждение пишутся; пробуждение запускает наблюдение за набором")
    func powerEvents() async {
        let clock = ManualClock()
        let log = MemoryEventLog()
        let probe = ClockedProbe(clock: clock, steps: [
            (.zero, DisplaySnapshot(capturedAt: Date(), displays: [Fixture.left()], mainID: 2)),
            (.seconds(2), Fixture.good()),
        ])
        let core = DisplayRecorderCore(probe: probe, sink: log, clock: clock)
        await core.start()
        await core.ingest(.power(.sleep))
        await core.ingest(.power(.wake))
        await drive(core, clock)
        await core.waitUntilIdle()
        #expect(log.kinds().first == "display.set")
        #expect(log.kinds().contains("power.sleep") && log.kinds().contains("power.wake"))
        #expect(log.events.filter { $0.kind == "display.set" }.count == 2, "после пробуждения набор дособрался")
        await core.stop()
    }
}
