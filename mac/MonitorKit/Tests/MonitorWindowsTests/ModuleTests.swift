import Testing
@testable import MonitorWindows

@Suite("Слой окон (каркас)")
struct WindowsModuleTests {
    @Test("Модуль подключается")
    func linked() {
        #expect(MonitorWindowsModule.name == "MonitorWindows")
    }
}
