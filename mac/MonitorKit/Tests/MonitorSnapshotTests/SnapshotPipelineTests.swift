import SwiftUI
import Testing
@testable import MonitorDesign

@MainActor
@Suite("Снимки вида: конвейер ImageRenderer")
struct SnapshotPipelineTests {
    @Test("Простой вид рисуется в PNG нужной ширины, светлая и тёмная тема различаются")
    func rendersBothSchemes() throws {
        let view = ZStack {
            SnapshotBackdrop()
            Text("Monitor").font(.system(size: 22, weight: .bold))
        }
        let light = try #require(SnapshotRenderer.render(view, width: 200, height: 80, colorScheme: .light))
        let dark = try #require(SnapshotRenderer.render(view, width: 200, height: 80, colorScheme: .dark))
        #expect(light.image.width == 400, "ширина 200 pt при масштабе 2 = 400 px")
        #expect(light.image.height == 160)
        #expect(!light.png.isEmpty && light.png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]), "это PNG")
        #expect(light.png != dark.png)
    }
}
