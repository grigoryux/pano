import CoreGraphics
import Testing
@testable import MonitorMac

@Suite("Подключённые экраны для сверки столов")
struct OnlineDisplaysTests {
    @Test("У видеоповтора своих столов нет: программный повтор (DisplayLink) включён, но на рабочем столе его нет")
    func mirrorHasNoOwnDesktop() {
        #expect(OnlineDisplays.isOnDesktop(active: true, mirrors: kCGNullDirectDisplay), "включён и сам по себе — на рабочем столе")
        #expect(!OnlineDisplays.isOnDesktop(active: true, mirrors: 2), "повторяет экран №2 — столов нет")
        #expect(!OnlineDisplays.isOnDesktop(active: false, mirrors: kCGNullDirectDisplay), "закрытая крышка — столов нет")
        #expect(!OnlineDisplays.isOnDesktop(active: false, mirrors: 2))
    }
}
