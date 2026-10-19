import Testing
@testable import MonitorDisplays

@Suite("Слой экранов (каркас)")
struct DisplaysModuleTests {
    @Test("Модуль подключается")
    func linked() {
        #expect(MonitorDisplaysModule.name == "MonitorDisplays")
    }
}
