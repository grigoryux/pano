import Testing
@testable import MonitorFeatures

@Suite("Модель приложения (каркас)")
struct FeaturesModuleTests {
    @Test("Модуль подключается")
    func linked() {
        #expect(MonitorFeaturesModule.name == "MonitorFeatures")
    }
}
