import ApplicationServices
import CoreGraphics
import Dispatch
import Foundation
import MonitorWindows

// ═══════════════════════════════════════════════════════════════════════════════
// AppAX — всё общение с одним приложением через Accessibility. Один `actor` на процесс со СВОЕЙ очередью-исполнителем:
// зависший чужой процесс блокирует только эту очередь, а не общий пул задач Swift.
//
// `AXUIElement` не `Sendable`: элементы живут только внутри этого актора, наружу выходят числа (`RawWindow`,
// `MoveResult`). Окно опознаётся между опросами сравнением элементов (`CFEqual`) и получает постоянный `token`.
//
// ⛔ Это единственное место, где пишутся положение и размер окон чужих программ (`AXUIElementSetAttributeValue`),
// и вызывается оно только через `WindowMover` (`AXWindowMover`). Ни тесты, ни гейт его не вызывают.
// ═══════════════════════════════════════════════════════════════════════════════

actor AppAX {
    nonisolated let pid: pid_t
    private nonisolated let queue: DispatchSerialQueue

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private struct Known {
        var element: AXUIElement
        var token: UInt64
        var lastSeenScan: Int
    }

    /// Сколько опросов помним элемент, которого не видно (окно на другом столе вернётся с тем же `token`).
    private static let rememberScans = 12
    /// Сколько «не отвечает» подряд делают приложение не отвечающим.
    private static let failuresToDeclareUnresponsive = 2
    private static let unresponsivePause: Duration = .seconds(30)

    private let app: AXUIElement
    private var known: [Known] = []
    private var nextToken: UInt64 = 1
    private var scanCounter = 0
    private var failures = 0
    private var unresponsiveUntil: ContinuousClock.Instant?

    init(pid: pid_t) {
        _ = AX.processConfigured
        self.pid = pid
        self.queue = DispatchSerialQueue(label: "agency.uxcode.monitor.ax.\(pid)", qos: .utility)
        self.app = AXUIElementCreateApplication(pid)
        AX.setTimeout(app)
    }

    // MARK: Чтение

    /// Окна приложения в порядке Accessibility. Каждое читается ОДНИМ вызовом `AXUIElementCopyMultipleAttributeValues`.
    func readWindows() -> AppReading {
        if isPaused { return AppReading(status: .unresponsive, windows: []) }
        scanCounter += 1

        var rawList: CFTypeRef?
        let listError = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawList)
        switch listError {
        case .success:
            break
        case .cannotComplete:
            noteCannotComplete()
            return AppReading(status: .unresponsive, windows: [])
        case .apiDisabled:
            return AppReading(status: .noPermission, windows: [])
        default:
            return AppReading(status: .unsupported, windows: [])
        }
        guard let rawList, CFGetTypeID(rawList) == CFArrayGetTypeID() else {
            return AppReading(status: .ok, windows: [])
        }
        let elements = unsafeDowncast(rawList, to: CFArray.self)
        var result: [RawWindow] = []
        var readFailures = 0
        for index in 0..<CFArrayGetCount(elements) {
            guard let pointer = CFArrayGetValueAtIndex(elements, index) else { continue }
            let object = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard CFGetTypeID(object) == AXUIElementGetTypeID() else { continue }
            let element = unsafeDowncast(object, to: AXUIElement.self)
            let token = remember(element)
            switch read(element, token: token) {
            case .success(let window): result.append(window)
            case .failure(.cannotComplete): readFailures += 1
            case .failure: break
            }
        }
        known.removeAll { scanCounter - $0.lastSeenScan > Self.rememberScans }
        if readFailures > 0, result.isEmpty {
            noteCannotComplete()
            return AppReading(status: .unresponsive, windows: [])
        }
        failures = 0
        return AppReading(status: .ok, windows: result)
    }

    /// Токен элемента: прежний, если такой элемент уже встречался, иначе новый.
    private func remember(_ element: AXUIElement) -> UInt64 {
        if let index = known.firstIndex(where: { CFEqual($0.element, element) }) {
            known[index].lastSeenScan = scanCounter
            return known[index].token
        }
        AX.setTimeout(element)
        let token = nextToken
        nextToken += 1
        known.append(Known(element: element, token: token, lastSeenScan: scanCounter))
        return token
    }

    private enum ReadFailure: Error {
        case cannotComplete
        case other
    }

    private func read(_ element: AXUIElement, token: UInt64) -> Result<RawWindow, ReadFailure> {
        let names = [
            kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXSubroleAttribute,
            kAXTitleAttribute, kAXMinimizedAttribute, AX.fullScreenAttribute, kAXDocumentAttribute,
        ] as CFArray
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard error == .success, let values else {
            return .failure(error == .cannotComplete ? .cannotComplete : .other)
        }
        let items = AX.items(values, count: 8)
        guard let origin = AX.point(items[0]), let size = AX.size(items[1]) else { return .failure(.other) }
        return .success(
            RawWindow(
                token: token,
                title: AX.string(items[4]) ?? "",
                role: AX.string(items[2]) ?? "",
                subrole: AX.string(items[3]) ?? "",
                document: AX.document(items[7]),
                frame: CGRect(origin: origin, size: size),
                isMinimized: AX.bool(items[5]) ?? false,
                isFullScreen: AX.bool(items[6]) ?? false
            )
        )
    }

    // MARK: Не отвечает

    private var isPaused: Bool {
        guard let until = unresponsiveUntil else { return false }
        if ContinuousClock.now < until { return true }
        unresponsiveUntil = nil
        failures = 0
        return false
    }

    /// Два «не могу ответить» подряд — приложение считается не отвечающим на `unresponsivePause`.
    @discardableResult
    private func noteCannotComplete() -> Bool {
        failures += 1
        guard failures >= Self.failuresToDeclareUnresponsive else { return false }
        unresponsiveUntil = ContinuousClock.now.advanced(by: Self.unresponsivePause)
        return true
    }

    // MARK: Запись (только через WindowMover)

    /// Ставит окно: положение, размер, положение — подряд; через 120 мс читает результат (положение ±2 пт, размер ±3 пт
    /// или 1 %). Не вышло — повтор «размер, положение» через 250 и 700 мс от начала; всего не больше трёх проходов.
    func move(token: UInt64, to target: CGRect) async -> MoveResult {
        guard let entry = known.first(where: { $0.token == token }) else { return MoveResult(outcome: .refused) }
        if isPaused { return MoveResult(outcome: .appUnresponsive) }
        let element = entry.element
        // Последняя защита: окно могли свернуть или развернуть на весь экран уже после опроса. Такое не трогаем.
        switch windowIsMovable(element) {
        case .some(true): break
        case .some(false): return MoveResult(outcome: .refused)
        case .none:
            if noteCannotComplete() { return MoveResult(outcome: .appUnresponsive) }
            return MoveResult(outcome: .refused)
        }

        let tolerance = FrameTolerance.standard
        let original = readFrame(element).frame
        var lastFrame = original
        let clock = ContinuousClock()
        let start = clock.now
        let offsets: [Duration] = [.zero, .milliseconds(250), .milliseconds(700)]
        var passes = 0
        for (index, offset) in offsets.enumerated() {
            if index > 0 { try? await clock.sleep(until: start.advanced(by: offset)) }
            passes += 1
            let errors = index == 0
                ? [set(element, position: target.origin), set(element, size: target.size), set(element, position: target.origin)]
                : [set(element, size: target.size), set(element, position: target.origin)]
            if errors.contains(.cannotComplete), noteCannotComplete() {
                return MoveResult(outcome: .appUnresponsive, finalFrame: lastFrame, passes: passes)
            }
            try? await Task.sleep(for: .milliseconds(120))
            let readBack = readFrame(element)
            if readBack.error == .cannotComplete, noteCannotComplete() {
                return MoveResult(outcome: .appUnresponsive, finalFrame: lastFrame, passes: passes)
            }
            if let frame = readBack.frame {
                lastFrame = frame
                if tolerance.isWithin(frame, of: target) {
                    failures = 0
                    return MoveResult(outcome: .moved, finalFrame: frame, passes: passes)
                }
            }
        }
        guard let finalFrame = lastFrame else { return MoveResult(outcome: .refused, passes: passes) }
        if let original, tolerance.isWithin(finalFrame, of: original) {
            return MoveResult(outcome: .refused, finalFrame: finalFrame, passes: passes)  // ничего не изменилось
        }
        return MoveResult(outcome: .clamped, finalFrame: finalFrame, passes: passes)  // сдвинулось, но не до цели
    }

    /// `true` — обычное окно, не свёрнуто и не на весь экран; `nil` — прочитать не удалось.
    private func windowIsMovable(_ element: AXUIElement) -> Bool? {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, AX.fullScreenAttribute] as CFArray
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard error == .success, let values else { return nil }
        let items = AX.items(values, count: 4)
        let isStandard = AX.string(items[0]) == WindowRole.window && AX.string(items[1]) == WindowRole.standardSubrole
        return isStandard && !(AX.bool(items[2]) ?? false) && !(AX.bool(items[3]) ?? false)
    }

    private func readFrame(_ element: AXUIElement) -> (frame: CGRect?, error: AXError) {
        let names = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard error == .success, let values else { return (nil, error) }
        let items = AX.items(values, count: 2)
        guard let origin = AX.point(items[0]), let size = AX.size(items[1]) else { return (nil, .failure) }
        return (CGRect(origin: origin, size: size), .success)
    }

    private func set(_ element: AXUIElement, position: CGPoint) -> AXError {
        guard let value = AX.pointValue(position) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private func set(_ element: AXUIElement, size: CGSize) -> AXError {
        guard let value = AX.sizeValue(size) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }
}
