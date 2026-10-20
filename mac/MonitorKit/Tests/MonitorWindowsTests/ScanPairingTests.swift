import CoreGraphics
import Foundation
import Testing
@testable import MonitorWindows

@Suite("Склейка описи: пара окна Accessibility с окном сервера в два прохода и номер окна")
struct ScanPairingTests {
    private let notes = AppTarget(pid: 20, bundleID: "com.example.notes")
    private let hiddenApp = AppTarget(pid: 30, bundleID: "com.example.hidden", isHidden: true)
    private let frame = CGRect(x: 100, y: 100, width: 1280, height: 785)

    private func raw(_ token: UInt64, minimized: Bool = false, fullScreen: Bool = false) -> RawWindow {
        RawWindow(token: token, title: "окно \(token)", frame: frame, isMinimized: minimized, isFullScreen: fullScreen)
    }

    private func server(_ number: Int, pid: Int32 = 20, onScreen: Bool) -> ServerWindow {
        ServerWindow(number: number, pid: pid, bounds: frame, isOnScreen: onScreen)
    }

    @Test("Двойник того же размера на другом столе стоит в описи раньше: видимое окно всё равно берёт окно сервера НА ЭКРАНЕ, двойник — «другой стол»")
    func visibleWindowTakesTheOnScreenTwin() {
        let scan = ScanComposer.compose(
            targets: [notes], reads: [(notes, AppReading(status: .ok, windows: [raw(1)]))], timedOut: [],
            server: [server(501, onScreen: false), server(502, onScreen: true)])
        #expect(scan.windows.first?.windowNumber == 502, "номер видимого окна — окна на экране")
        #expect(scan.cgOnly.map(\.number) == [501])
        #expect(scan.cgOnly.first?.classification == .otherSpace, "двойник другого стола — «другой стол», а не «на экране без доступа»")
        #expect(scan.onScreenNumbers == [502])
    }

    @Test("Свёрнутое окно и окно скрытого приложения находят пару вторым проходом — среди окон не на экране")
    func offScreenWindowsPairInTheSecondPass() {
        let scan = ScanComposer.compose(
            targets: [notes, hiddenApp],
            reads: [(notes, AppReading(status: .ok, windows: [raw(1, minimized: true)])), (hiddenApp, AppReading(status: .ok, windows: [raw(2)]))],
            timedOut: [],
            server: [server(601, onScreen: false), server(602, pid: 30, onScreen: false)])
        #expect(scan.windows.first { $0.handle.token == 1 }?.windowNumber == 601)
        #expect(scan.windows.first { $0.handle.token == 2 }?.windowNumber == 602)
        #expect(scan.cgOnly.isEmpty)
    }

    @Test("Окно во весь экран на другом столе (Accessibility его отдаёт, на экране его нет) тоже находит пару вторым проходом")
    func fullScreenWindowElsewherePairs() {
        let scan = ScanComposer.compose(
            targets: [notes], reads: [(notes, AppReading(status: .ok, windows: [raw(1, fullScreen: true)]))], timedOut: [],
            server: [server(701, onScreen: false)])
        #expect(scan.windows.first?.windowNumber == 701)
    }

    @Test("Видимое окно, у которого пары на экране нет, не берёт окно другого стола той же рамки: остаётся без номера (стол неизвестен)")
    func visibleWindowNeverTakesAnOffScreenTwin() {
        let scan = ScanComposer.compose(
            targets: [notes], reads: [(notes, AppReading(status: .ok, windows: [raw(1)]))], timedOut: [],
            server: [server(801, onScreen: false)])
        #expect(scan.windows.first?.windowNumber == nil)
        #expect(scan.cgOnly.map(\.number) == [801])
    }

    @Test("Два одинаковых видимых окна и три окна сервера на экране: каждое берёт своё, номера разные, третье остаётся без пары")
    func twinsOnScreenGetDistinctNumbers() {
        let scan = ScanComposer.compose(
            targets: [notes], reads: [(notes, AppReading(status: .ok, windows: [raw(1), raw(2)]))], timedOut: [],
            server: [server(11, onScreen: true), server(12, onScreen: true), server(13, onScreen: true)])
        #expect(Set(scan.windows.compactMap(\.windowNumber)) == [11, 12])
        #expect(scan.cgOnly.map(\.number) == [13])
    }
}
