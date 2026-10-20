import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// Право «Универсальный доступ» для окна программы. Проба — настоящее чтение окон (`PermissionProbe` слоя окон), а не один
// системный флаг: у залипшего права флаг врёт.
//
// «Выдано прежней сборке»: система не говорит, включён ли переключатель в настройках, но если право у этой программы уже
// было (запомнено в файле), а теперь проба не проходит — скорее всего, сменилось требование подписи, и переключатель нужно
// выключить и включить заново. Если владелец выключил право сам, он увидит ту же подсказку, и она ему тоже верна.
//
// ⛔ Системный запрос — только `requestFromOwnerAction()`, и зовёт его одна кнопка в окне. Проба ничего не показывает.
// ═══════════════════════════════════════════════════════════════════════════════

public final class PermissionAdapter: PermissionChecking, Sendable {
    /// Что помним о праве: когда проба последний раз проходила.
    struct Memory: Codable, Sendable, Equatable {
        var schemaVersion = 1
        var lastTrustedAt: Date
    }

    private let checker: any PermissionProbe
    private let memory: JSONStore<Memory>
    private let wall: @Sendable () -> Date
    private let request: @MainActor @Sendable () -> Void
    private let remembered: Mutex<Bool?>

    /// - Parameters:
    ///   - memoryFile: файл с памятью о праве (папка данных программы).
    ///   - request: показать системный запрос. Ставит оболочка; вызывается только из нажатия владельца.
    public init(
        checker: any PermissionProbe,
        memoryFile: URL,
        wall: @escaping @Sendable () -> Date = { Date() },
        request: @escaping @MainActor @Sendable () -> Void
    ) {
        self.checker = checker
        self.memory = JSONStore<Memory>(url: memoryFile)
        self.wall = wall
        self.request = request
        self.remembered = Mutex(nil)
    }

    public func probe() async -> PermissionState {
        if await checker.isTrusted() {
            rememberGrant()
            return .granted
        }
        return wasGranted ? .grantedToEarlierBuild : .notGranted
    }

    @MainActor
    public func requestFromOwnerAction() {
        request()
    }

    // MARK: Память

    private var wasGranted: Bool {
        let known = remembered.withLock { $0 }
        if let known { return known }
        let found = memory.load().value != nil
        remembered.withLock { $0 = found }
        return found
    }

    private func rememberGrant() {
        let already = remembered.withLock { known -> Bool in
            if known == true { return true }
            known = true
            return false
        }
        guard !already else { return }
        // Не удалось записать — не страшно: до следующей пробы это лишь подсказка «выдано прежней сборке».
        try? memory.save(Memory(lastTrustedAt: wall()))
    }
}
