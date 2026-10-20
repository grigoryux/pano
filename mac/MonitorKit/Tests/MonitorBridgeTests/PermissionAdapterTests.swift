import Foundation
import MonitorBridge
import MonitorFeatures
import MonitorWindows
import Synchronization
import Testing

/// Подставная проба права: тест сам решает, доверена ли программа.
final class FakeProbe: PermissionProbe, @unchecked Sendable {
    private let trusted: Mutex<Bool>
    init(_ trusted: Bool) { self.trusted = Mutex(trusted) }
    func set(_ value: Bool) { trusted.withLock { $0 = value } }
    func isTrusted() async -> Bool { trusted.withLock { $0 } }
}

@Suite("Право «Универсальный доступ» для окна программы")
struct PermissionAdapterTests {
    private func adapter(_ probe: FakeProbe, _ dir: TempDir, requests: Locked<Int> = Locked(0)) -> PermissionAdapter {
        PermissionAdapter(
            checker: probe, memoryFile: dir.file("permission.json"), wall: { Date(timeIntervalSince1970: 1_760_000_000) },
            request: { requests.withLock { $0 += 1 } })
    }

    @Test("Не доверена и раньше не была — «не выдано»; доверена — «выдано»")
    func grantedAndNot() async {
        let probe = FakeProbe(false)
        let dir = TempDir()
        let permission = adapter(probe, dir)
        #expect(await permission.probe() == .notGranted)
        probe.set(true)
        #expect(await permission.probe() == .granted)
    }

    @Test("Право было, а теперь проба не проходит: «выдано прежней сборке» — и после перезапуска программы тоже")
    func grantedToEarlierBuild() async {
        let probe = FakeProbe(true)
        let dir = TempDir()
        let first = adapter(probe, dir)
        #expect(await first.probe() == .granted)
        probe.set(false)
        #expect(await first.probe() == .grantedToEarlierBuild)
        // Программа перезапущена: память о праве осталась в файле.
        let second = adapter(probe, dir)
        #expect(await second.probe() == .grantedToEarlierBuild)
        // Другая папка данных (другая установка) ничего не помнит.
        #expect(await adapter(probe, TempDir()).probe() == .notGranted)
        // Право вернули — снова «выдано».
        probe.set(true)
        #expect(await second.probe() == .granted)
    }

    @Test("Системный запрос показывается только по вызову «из нажатия»; проба его не вызывает никогда")
    @MainActor
    func requestOnlyOnOwnerAction() async {
        let requests = Locked(0)
        let probe = FakeProbe(false)
        let permission = adapter(probe, TempDir(), requests: requests)
        _ = await permission.probe()
        _ = await permission.probe()
        #expect(requests.withLock { $0 } == 0)
        permission.requestFromOwnerAction()
        #expect(requests.withLock { $0 } == 1)
    }

    @Test("Память о праве лежит в файле и не содержит ничего, кроме времени последней удачной пробы")
    func memoryFileContents() async throws {
        let dir = TempDir()
        let permission = adapter(FakeProbe(true), dir)
        _ = await permission.probe()
        let text = try String(contentsOf: dir.file("permission.json"), encoding: .utf8)
        #expect(text.contains("lastTrustedAt"))
        #expect(!text.contains("bundle") && !text.contains("title"))
    }
}
