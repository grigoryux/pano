import Foundation
@testable import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Synchronization
import Testing

// Установка DisplayLink Manager сквозь мост: уже установлен — служба не зовётся; три итога службы — три итога для окна; в журнал —
// только метка итога, без адресов, путей и причин словами. Служба подставная: ни сети, ни экрана.

/// Подставная служба установки: итог задаёт тест, доли скачанного — 0,4 и 1, вызовы считаются.
final class FakeDisplayLinkInstaller: DisplayLinkInstalling, @unchecked Sendable {
    private struct Inner {
        var outcome: DisplayLinkInstallOutcome
        var calls = 0
    }

    private let state: Mutex<Inner>

    init(_ outcome: DisplayLinkInstallOutcome) {
        state = Mutex(Inner(outcome: outcome))
    }

    var calls: Int { state.withLock { $0.calls } }
    func setOutcome(_ outcome: DisplayLinkInstallOutcome) { state.withLock { $0.outcome = outcome } }

    func install(progress: @escaping @Sendable (Double) -> Void) async -> DisplayLinkInstallOutcome {
        let outcome = state.withLock { inner -> DisplayLinkInstallOutcome in
            inner.calls += 1
            return inner.outcome
        }
        progress(0.4)
        progress(1)
        return outcome
    }
}

@Suite("Установка DisplayLink Manager сквозь мост", .timeLimit(.minutes(1)))
struct DisplayLinkInstallAdapterTests {
    /// Адаптер DisplayLink подключён, а DisplayLink Manager не установлен — тот случай, ради которого установка.
    private let notInstalled = DriverStatus(installed: false, running: false, adapterConnected: true)

    private func installs(_ h: BridgeHarness) -> [LogEvent] {
        h.log.events.filter { $0.kind == "displaylink.install" }
    }

    @Test("Уже установлен (запущен или нет) — «менять нечего»: служба не зовётся, в журнал ничего")
    func alreadyInstalled() async {
        for driver in [FakeConnectionProbe.off, FakeConnectionProbe.running] {
            let installer = FakeDisplayLinkInstaller(.openedInstaller)
            let h = BridgeHarness(connections: FakeConnectionProbe(driver: driver), installer: installer)
            #expect(await h.adapter.installDisplayLink(progress: { _ in }) == .nothingToDo, "\(driver)")
            #expect(installer.calls == 0)
            #expect(installs(h).isEmpty)
        }
    }

    @Test("Три итога службы — три итога для окна: установщик открыт; открыта страница — отказ словами; не вышло — причина службы")
    func outcomes() async {
        let cases: [(DisplayLinkInstallOutcome, ActionResult)] = [
            (.openedInstaller, .done()),
            (.openedDownloadPage, .refused("не получилось скачать — открыла страницу DisplayLink, скачайте оттуда")),
            (.failed("нет подключения к интернету"), .failed("нет подключения к интернету")),
        ]
        for (outcome, expected) in cases {
            let installer = FakeDisplayLinkInstaller(outcome)
            let h = BridgeHarness(connections: FakeConnectionProbe(driver: notInstalled), installer: installer)
            #expect(await h.adapter.installDisplayLink(progress: { _ in }) == expected, "\(outcome)")
            #expect(installer.calls == 1, "\(outcome)")
        }
    }

    @Test("Доля скачанного доходит до окна как есть")
    func progressPassesThrough() async {
        let seen = Locked<[Double]>([])
        let h = BridgeHarness(connections: FakeConnectionProbe(driver: notInstalled), installer: FakeDisplayLinkInstaller(.openedInstaller))
        _ = await h.adapter.installDisplayLink(progress: { value in seen.withLock { $0.append(value) } })
        #expect(seen.withLock { $0 } == [0.4, 1])
    }

    @Test("Службы нет — отказ словами, а не тишина; чтения подключений нет — установлен ли, не узнать: ставим")
    func withoutParts() async {
        let none = BridgeHarness(connections: FakeConnectionProbe(driver: notInstalled))
        #expect(await none.adapter.installDisplayLink(progress: { _ in }) == .failed("установка DisplayLink не подключена"))
        #expect(installs(none).isEmpty)
        let installer = FakeDisplayLinkInstaller(.openedInstaller)
        #expect(await BridgeHarness(installer: installer).adapter.installDisplayLink(progress: { _ in }) == .done())
        #expect(installer.calls == 1)
    }

    @Test("Журнал: одно событие на нажатие — метка итога installer / page / failed; ни адресов, ни путей, ни причины словами")
    func journal() async throws {
        let installer = FakeDisplayLinkInstaller(.openedInstaller)
        let h = BridgeHarness(connections: FakeConnectionProbe(driver: notInstalled), installer: installer)
        _ = await h.adapter.installDisplayLink(progress: { _ in })
        installer.setOutcome(.openedDownloadPage)
        _ = await h.adapter.installDisplayLink(progress: { _ in })
        installer.setOutcome(.failed("нет подключения к интернету"))
        _ = await h.adapter.installDisplayLink(progress: { _ in })

        let events = installs(h)
        #expect(events.map(\.fields) == [["outcome": "installer"], ["outcome": "page"], ["outcome": "failed"]])
        let encoder = JSONLEventLog.encoder()
        for event in events {
            let line = String(decoding: try encoder.encode(event), as: UTF8.self)
            for secret in ["http", "synaptics", "/", ".pkg", "Caches", "интернет"] {
                #expect(!line.contains(secret), "в журнале «\(secret)»: \(line)")
            }
        }
    }
}
