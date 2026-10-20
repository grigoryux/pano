import CoreGraphics
import Foundation
import Testing
@testable import MonitorWindows

@Suite("Склейка описи: Accessibility против оконного сервера")
struct ScanComposerTests {
    private let finder = AppTarget(pid: 10, bundleID: "com.apple.finder")
    private let notes = AppTarget(pid: 20, bundleID: "com.example.notes")
    private let hiddenApp = AppTarget(pid: 30, bundleID: "com.example.hidden", isHidden: true)

    private func frame(_ index: Int, size: CGSize = CGSize(width: 800, height: 600)) -> CGRect {
        CGRect(x: CGFloat(index) * 40, y: CGFloat(index) * 30, width: size.width, height: size.height)
    }

    private func raw(_ token: UInt64, _ index: Int, minimized: Bool = false, subrole: String = WindowRole.standardSubrole) -> RawWindow {
        RawWindow(token: token, title: "окно \(token)", subrole: subrole, frame: frame(index), isMinimized: minimized)
    }

    private func server(_ number: Int, pid: Int32, _ index: Int, onScreen: Bool = true, layer: Int = 0, size: CGSize = CGSize(width: 800, height: 600)) -> ServerWindow {
        ServerWindow(number: number, pid: pid, layer: layer, bounds: frame(index, size: size), isOnScreen: onScreen)
    }

    @Test("Окно сервера и окно Accessibility связываются по процессу и точным границам: непарных нет")
    func pairedByExactBounds() {
        let scan = ScanComposer.compose(
            targets: [finder, notes],
            reads: [(finder, AppReading(status: .ok, windows: [raw(1, 1)])), (notes, AppReading(status: .ok, windows: [raw(1, 2), raw(2, 3)]))],
            timedOut: [],
            server: [server(100, pid: 10, 1), server(101, pid: 20, 2), server(102, pid: 20, 3)]
        )
        #expect(scan.windows.count == 3 && scan.cgOnly.isEmpty && scan.windowServerCount == 3)
        // Тот же размер, но другой процесс или чуть другие границы — пары нет.
        let off = ScanComposer.compose(
            targets: [notes],
            reads: [(notes, AppReading(status: .ok, windows: [raw(1, 2)]))],
            timedOut: [],
            server: [ServerWindow(number: 5, pid: 20, bounds: frame(2).offsetBy(dx: 3, dy: 0), isOnScreen: true)]
        )
        #expect(off.cgOnly.count == 1)
    }

    @Test("Два окна одного размера в одном месте занимают по одному окну сервера, а не оба одно и то же")
    func identicalBoundsAreConsumedOneToOne() {
        let scan = ScanComposer.compose(
            targets: [notes],
            reads: [(notes, AppReading(status: .ok, windows: [raw(1, 4), raw(2, 4)]))],
            timedOut: [],
            server: [server(1, pid: 20, 4), server(2, pid: 20, 4), server(3, pid: 20, 4)]
        )
        #expect(scan.cgOnly.count == 1, "третье окно сервера осталось без пары")
    }

    @Test("Непарные окна сервера: скрытое приложение, окно на экране без доступа, служебный процесс")
    func classifiesHiddenNotExposedAndNonStandard() {
        let scan = ScanComposer.compose(
            targets: [notes, hiddenApp],
            reads: [(notes, AppReading(status: .ok, windows: [])), (hiddenApp, AppReading(status: .ok, windows: []))],
            timedOut: [],
            server: [
                server(1, pid: 30, 1, onScreen: false),  // приложение скрыто
                server(2, pid: 20, 2, onScreen: true),  // на экране, Accessibility не отдаёт
                server(3, pid: 99, 3, onScreen: true),  // процесс, которого мы не опрашиваем
            ]
        )
        let byNumber = Dictionary(uniqueKeysWithValues: scan.cgOnly.map { ($0.number, $0.classification) })
        #expect(byNumber[1] == .hidden)
        #expect(byNumber[2] == .notExposed)
        #expect(byNumber[3] == .nonStandard)
        #expect(scan.cgOnly.first { $0.number == 3 }?.bundleID == nil)
    }

    @Test("Вне экрана: свёрнутые окна Accessibility без пары забирают столько непарных окон сервера, остальные — другой стол")
    func classifiesMinimizedAndOtherSpace() {
        // Accessibility видит два свёрнутых окна, но границы у них не совпали с оконным сервером (сжаты в Dock).
        let reads = [(notes, AppReading(status: .ok, windows: [raw(1, 1, minimized: true), raw(2, 2, minimized: true)]))]
        let scan = ScanComposer.compose(
            targets: [notes],
            reads: reads,
            timedOut: [],
            server: [
                server(10, pid: 20, 11, onScreen: false),
                server(11, pid: 20, 12, onScreen: false),
                server(12, pid: 20, 13, onScreen: false),
                server(13, pid: 20, 14, onScreen: false),
            ]
        )
        let counts = Dictionary(grouping: scan.cgOnly, by: \.classification).mapValues(\.count)
        #expect(counts[.minimized] == 2 && counts[.otherSpace] == 2)
    }

    @Test("Свёрнутое окно, чьи границы совпали с оконным сервером, парой не теряется и «другим столом» не считается")
    func pairedMinimizedWindowIsNotCountedTwice() {
        let scan = ScanComposer.compose(
            targets: [notes],
            reads: [(notes, AppReading(status: .ok, windows: [raw(1, 1, minimized: true)]))],
            timedOut: [],
            server: [server(10, pid: 20, 1, onScreen: false)]
        )
        #expect(scan.cgOnly.isEmpty)
        #expect(scan.windows.first?.isMinimized == true)
    }

    @Test("В число известных окон сервера не входят служебные слои и окна меньше 100 пт")
    func onlyKnownServerWindowsCount() {
        let scan = ScanComposer.compose(
            targets: [notes],
            reads: [(notes, AppReading(status: .ok, windows: []))],
            timedOut: [],
            server: [
                server(1, pid: 20, 1),
                server(2, pid: 20, 2, layer: 25),  // строка меню, плавающее
                server(3, pid: 20, 3, size: CGSize(width: 99, height: 400)),
                server(4, pid: 20, 4, size: CGSize(width: 100, height: 100)),
            ]
        )
        #expect(scan.windowServerCount == 2)
        #expect(scan.cgOnly.map(\.number).sorted() == [1, 4])
    }

    @Test("Порядковый номер считается среди обычных окон приложения; у необычных он −1")
    func ordinalsAreAssignedAmongStandardWindows() {
        let scan = ScanComposer.compose(
            targets: [notes],
            reads: [(notes, AppReading(status: .ok, windows: [raw(1, 1), raw(2, 2, subrole: "AXDialog"), raw(3, 3), raw(4, 4)]))],
            timedOut: [],
            server: []
        )
        #expect(scan.windows.map(\.ordinal) == [0, -1, 1, 2])
        #expect(scan.windows.map(\.handle.token) == [1, 2, 3, 4])
        #expect(scan.windows.allSatisfy { $0.handle.pid == 20 && $0.bundleID == "com.example.notes" })
    }

    @Test("Не ответившие и не успевшие приложения попадают в «не отвечают»; запущенные перечисляются все")
    func unresponsiveAndRunning() {
        let scan = ScanComposer.compose(
            targets: [finder, notes, hiddenApp],
            reads: [(finder, AppReading(status: .ok, windows: [raw(1, 1)])), (notes, AppReading(status: .unresponsive))],
            timedOut: [hiddenApp],
            server: []
        )
        #expect(scan.unresponsiveBundleIDs == ["com.example.notes", "com.example.hidden"])
        #expect(scan.runningBundleIDs == ["com.apple.finder", "com.example.notes", "com.example.hidden"])
        #expect(scan.deadlineHit && scan.appsScanned == 3)
    }

    @Test("Окна приложения, которое не ответило или не успело, не выдаются за окна другого стола")
    func windowsOfUnreadAppsAreNotOtherSpace() {
        let scan = ScanComposer.compose(
            targets: [notes, finder],
            reads: [(notes, AppReading(status: .unresponsive)), (finder, AppReading(status: .ok, windows: []))],
            timedOut: [],
            server: [server(1, pid: 20, 1, onScreen: false), server(2, pid: 10, 2, onScreen: false)]
        )
        let byNumber = Dictionary(uniqueKeysWithValues: scan.cgOnly.map { ($0.number, $0.classification) })
        #expect(byNumber[1] == .notExposed, "приложение не ответило — где его окно, неизвестно")
        #expect(byNumber[2] == .otherSpace, "ответившее приложение окон не показало — окно на другом столе")
        #expect(scan.runningPIDs == [10, 20])
    }

    @Test("Данные по образцу замера владельца: 29 окон сервера, 9 окон на столе видит Accessibility, 20 разложены по причинам")
    func ownersMeasuredCase() {
        // 9 окон, видимых Accessibility, у трёх приложений.
        var nextNumber = 1000
        var serverWindows: [ServerWindow] = []
        var reads: [(AppTarget, AppReading)] = []
        for (position, app) in [finder, notes, AppTarget(pid: 40, bundleID: "com.example.chat")].enumerated() {
            let windows = (0..<3).map { raw(UInt64($0 + 1), position * 10 + $0) }
            reads.append((app, AppReading(status: .ok, windows: windows)))
            for index in 0..<3 {
                serverWindows.append(server(nextNumber, pid: app.pid, position * 10 + index))
                nextNumber += 1
            }
        }
        // 20 окон, которых Accessibility не видит: 14 другой стол, 3 свёрнуто (границы сжаты), 2 скрыто, 1 служебное.
        for _ in 0..<14 { serverWindows.append(server(nextNumber, pid: 20, 100 + nextNumber % 50, onScreen: false)); nextNumber += 1 }
        for _ in 0..<2 { serverWindows.append(server(nextNumber, pid: 30, 200 + nextNumber % 50, onScreen: false)); nextNumber += 1 }
        serverWindows.append(server(nextNumber, pid: 99, 300, onScreen: true)); nextNumber += 1
        // Свёрнутые: у приложения notes три свёрнутых окна Accessibility без пары (границы не совпали).
        var notesReading = reads[1].1
        notesReading.windows.append(contentsOf: (0..<3).map { raw(UInt64(50 + $0), 500 + $0, minimized: true) })
        reads[1].1 = notesReading
        for _ in 0..<3 { serverWindows.append(server(nextNumber, pid: 20, 400 + nextNumber % 50, onScreen: false)); nextNumber += 1 }

        let scan = ScanComposer.compose(targets: [finder, notes, hiddenApp, AppTarget(pid: 40, bundleID: "com.example.chat")], reads: reads, timedOut: [], server: serverWindows)
        let summary = scan.summary
        #expect(summary.windowServerKnown == 29)
        // Accessibility отдаёт 12 окон: 9 на столе и 3 свёрнутых (у них границы с сервером не совпали).
        #expect(summary.accessibilityVisible == 12 && summary.standard == 12 && summary.minimizedVisible == 3)
        #expect(summary.invisible[.minimized] == 3 && summary.invisible[.otherSpace] == 14)
        #expect(summary.invisible[.hidden] == 2 && summary.invisible[.nonStandard] == 1)
        #expect(summary.invisibleTotal == 20)
        #expect(summary.invisible[.notExposed] == 0)
    }
}

@Suite("Сводка опроса")
struct WindowScanSummaryTests {
    @Test("Сводка считает окна по видам и не содержит ни имён, ни заголовков")
    func countsByKind() {
        let windows = [
            Fixture.live(1, "a", title: "секрет", frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            Fixture.live(2, "a", frame: CGRect(x: 0, y: 0, width: 100, height: 60)),
            Fixture.live(3, "b", frame: CGRect(x: 0, y: 0, width: 800, height: 600), minimized: true),
            Fixture.live(4, "b", frame: CGRect(x: 0, y: 0, width: 800, height: 600), fullScreen: true),
            Fixture.live(5, "c", frame: CGRect(x: 0, y: 0, width: 800, height: 600), subrole: "AXDialog"),
        ]
        let scan = WindowScan(
            windows: windows,
            cgOnly: [CGOnlyWindow(number: 1, pid: 1, bundleID: nil, bounds: .zero, classification: .otherSpace)],
            runningBundleIDs: ["a", "b", "c"],
            unresponsiveBundleIDs: ["c"],
            appsScanned: 3,
            windowServerCount: 6,
            deadlineHit: true
        )
        let summary = scan.summary
        #expect(summary.accessibilityVisible == 5 && summary.standard == 4 && summary.nonStandard == 1)
        #expect(summary.tracked == 3 && summary.minimizedVisible == 1 && summary.fullScreenVisible == 1)
        #expect(summary.invisible[.otherSpace] == 1 && summary.invisibleTotal == 1)
        #expect(summary.unresponsiveApps == 1 && summary.deadlineHit && summary.appsScanned == 3 && summary.windowServerKnown == 6)
    }
}
