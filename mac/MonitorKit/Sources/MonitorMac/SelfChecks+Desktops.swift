import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows

// Самопроверка рабочих столов для `--smoke-runtime`: ТОЛЬКО ЧТЕНИЕ, одни числа (ни ключей столов, ни UUID экранов, ни приложений).
// Отдельным файлом, чтобы работа над экранами, окнами и столами не пересекалась.

extension DesktopSourceKind {
    /// Как источник называется в печати самопроверок.
    public var spokenName: String {
        switch self {
        case .exact: "точный (ответ системы)"
        case .file: "файл настроек (с задержкой)"
        case .none: "нет (столы неизвестны)"
        }
    }
}

/// Что показала живая проверка столов: только числа и метки причин.
public struct DesktopsProbe: Sendable, Equatable {
    /// Все три функции чтения найдены.
    public var functionsFound = false
    /// Почему точный источник не ответил (`ExactSpaces.Failure`); `nil` — ответил.
    public var exactFailure: String?
    public var layoutMilliseconds = 0.0
    /// Активных экранов и сколько из них получили столы и открытый стол.
    public var activeScreens = 0
    public var screensWithDesktops = 0
    public var screensWithOpenDesktop = 0
    public var desktops = 0
    public var sharedAcrossScreens = false
    /// Полная опись оконного сервера.
    public var inventoryMilliseconds = 0.0
    public var inventoryWindows = 0
    public var onScreenWindows = 0
    /// Запросы «столы окна» по одному окну.
    public var windowQueries = 0
    public var windowQueriesMilliseconds = 0.0
    public var onOneDesktop = 0
    public var onAllDesktops = 0
    public var onNoDesktop = 0
    public var unanswered = 0
    /// Видимых окон, которые источник отнёс не к открытому столу их экрана.
    public var visibilityMisses = 0
    /// Видимые окна по виду ответа системы (свой экран, соседний, неоткрытый стол, «на всех», без ответа).
    public var visibleAnswers = DesktopAnnotator.VisibleAnswers()
    /// Почему файл настроек не годится (`SpacesFileReader.Failure`); `nil` — разобран.
    public var fileFailure: String?
    public var fileMilliseconds = 0.0
    public var fileScreensWithDesktops = 0
    public var fileDesktops = 0

    public init() {}
}

extension SelfChecks {
    /// Живые источники столов на настоящем столе владельца. Места экранов здесь — сами активные экраны (сверка столов с местами
    /// владельца — в сквозной части `--smoke-runtime`, через окно программы).
    public static func desktopsProbe() async -> DesktopsProbe {
        var probe = DesktopsProbe()
        let clock = ContinuousClock()
        probe.functionsFound = ExactSpaces.functionsFound

        var slots: [SlotID: DisplayGeometry] = [:]
        for display in OnlineDisplays.read().displays where display.isActive {
            slots[SlotID("#\(display.runtimeID)")] = DisplayGeometry(runtimeID: display.runtimeID, bounds: display.bounds)
        }
        probe.activeScreens = slots.count
        let slotBounds = slots.mapValues(\.bounds)

        let exact = ExactSpaces()
        var exactResult: Result<DesktopReading, ExactSpaces.Failure> = .failure(.noSymbols)
        probe.layoutMilliseconds = milliseconds(clock.measure { exactResult = exact.read() })
        switch exactResult {
        case .failure(let failure):
            probe.exactFailure = failure.rawValue
        case .success(let reading):
            let layout = DesktopLayout.make(reading, slots: slots)
            (probe.screensWithDesktops, probe.screensWithOpenDesktop, probe.desktops) = counts(layout)
            probe.sharedAcrossScreens = layout.sharedAcrossScreens

            var windows: [CGWindowEntry] = []
            probe.inventoryMilliseconds = milliseconds(clock.measure { windows = CGInventory.inventory() })
            probe.inventoryWindows = windows.count
            probe.onScreenWindows = windows.filter(\.isOnScreen).count
            let numbers = windows.map(\.number)
            let started = clock.now
            let answers = await exact.desktops(of: numbers)
            probe.windowQueriesMilliseconds = milliseconds(started.duration(to: clock.now))
            probe.windowQueries = numbers.count
            for number in numbers {
                switch DesktopAnnotator.desktop(answer: answers[number]) {
                case .on: probe.onOneDesktop += 1
                case .all: probe.onAllDesktops += 1
                case .none: probe.onNoDesktop += 1
                case .unknown: probe.unanswered += 1
                }
            }
            probe.visibleAnswers = DesktopAnnotator.visibleAnswers(windows, layout: layout, slotBounds: slotBounds, answers: answers)
            probe.visibilityMisses = probe.visibleAnswers.misses
        }

        let file = SpacesFileReader()
        var fileResult: Result<DesktopReading, SpacesFileReader.Failure> = .failure(.missing)
        probe.fileMilliseconds = milliseconds(clock.measure { fileResult = file.read() })
        switch fileResult {
        case .failure(let failure):
            probe.fileFailure = failure.rawValue
        case .success(let reading):
            let fileCounts = counts(DesktopLayout.make(reading, slots: slots))
            probe.fileScreensWithDesktops = fileCounts.withDesktops
            probe.fileDesktops = fileCounts.desktops
        }
        return probe
    }

    /// Экранов со столами, экранов с открытым столом, разных столов.
    private static func counts(_ layout: DesktopLayout) -> (withDesktops: Int, withOpen: Int, desktops: Int) {
        (
            layout.screens.filter { !$0.desktops.isEmpty }.count,
            layout.screens.filter { $0.current != nil }.count,
            Set(layout.screens.flatMap { $0.desktops.map(\.id) }).count
        )
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
