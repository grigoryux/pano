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
    /// Первое «не могу ответить» при чтении списка повторяется один раз; два подряд (в одном опросе или в соседних) —
    /// приложение не отвечает и не опрашивается ближайшие секунды. Окна, на которых приложение споткнулось, дальше не
    /// читаются: двадцать окон по 0,8 с не должны занимать очередь на шестнадцать секунд.
    func readWindows() -> AppReading {
        if isPaused { return AppReading(status: .unresponsive, windows: []) }
        scanCounter += 1

        var rawList: CFTypeRef?
        var listError = AXError.cannotComplete
        for _ in 0..<Self.failuresToDeclareUnresponsive {
            listError = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawList)
            guard listError == .cannotComplete else { break }
            if noteCannotComplete() { break }  // второй раз подряд: не ждём третьего
        }
        switch listError {
        case .success:
            break
        case .cannotComplete:
            return AppReading(status: .unresponsive, windows: [])
        case .apiDisabled:
            return AppReading(status: .noPermission, windows: [])
        default:
            return AppReading(status: .unsupported, windows: [])
        }
        guard let rawList, CFGetTypeID(rawList) == CFArrayGetTypeID() else {
            failures = 0
            return AppReading(status: .ok, windows: [])
        }
        let elements = unsafeDowncast(rawList, to: CFArray.self)
        var result: [RawWindow] = []
        var stumbled = false
        for index in 0..<CFArrayGetCount(elements) {
            guard let pointer = CFArrayGetValueAtIndex(elements, index) else { continue }
            let object = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard CFGetTypeID(object) == AXUIElementGetTypeID() else { continue }
            let element = unsafeDowncast(object, to: AXUIElement.self)
            AX.setTimeout(element)  // таймаут не переходит на «равные» объекты: ставим на тот, что читаем сейчас
            let token = remember(element)
            switch read(element, token: token) {
            case .success(let window):
                result.append(window)
            case .failure(.cannotComplete):
                stumbled = true
                noteCannotComplete()
            case .failure:
                break  // окно закрылось между списком и чтением — бывает
            }
            if stumbled { break }
        }
        known.removeAll { scanCounter - $0.lastSeenScan > Self.rememberScans }
        if stumbled {
            return AppReading(status: result.isEmpty || isPaused ? .unresponsive : .ok, windows: result)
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
        let token = AXTokens.next()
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

    private enum Movability {
        case movable
        /// Свёрнуто, на весь экран или необычное окно: не трогаем никогда.
        case blocked
        /// Окно закрылось между опросом и перемещением.
        case gone
        case unresponsive
        /// Состояние не удалось прочитать (в том числе «свёрнуто»): не рискуем.
        case unknown
    }

    /// Ставит окно: положение, размер, положение — подряд; через 120 мс читает результат (положение ±2 пт, размер ±3 пт
    /// или 1 %). Не вышло — повтор «размер, положение» через 250 и 700 мс от начала; всего не больше трёх проходов.
    /// Если задачу отменили (сменилась фаза экранов), новых записей не будет: идущий проход дочитывается, остальные не
    /// начинаются.
    func move(token: UInt64, to target: CGRect) async -> MoveResult {
        guard let entry = known.first(where: { $0.token == token }) else { return MoveResult(outcome: .refused) }
        if Task.isCancelled { return MoveResult(outcome: .refused) }
        if isPaused { return MoveResult(outcome: .appUnresponsive) }
        let element = entry.element
        AX.setTimeout(element)
        // Последняя защита: окно могли свернуть или развернуть на весь экран уже после опроса. Такое не трогаем.
        switch movability(of: element) {
        case .movable:
            break
        case .unresponsive:
            noteCannotComplete()
            return MoveResult(outcome: .appUnresponsive)
        case .blocked, .gone, .unknown:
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
            if index > 0 {
                try? await clock.sleep(until: start.advanced(by: offset))
                if Task.isCancelled { break }
            }
            passes += 1
            let errors = index == 0
                ? [set(element, position: target.origin), set(element, size: target.size), set(element, position: target.origin)]
                : [set(element, size: target.size), set(element, position: target.origin)]
            if errors.contains(.cannotComplete), noteCannotComplete() {
                return MoveResult(outcome: .appUnresponsive, finalFrame: lastFrame, passes: passes)
            }
            try? await Task.sleep(for: .milliseconds(120))
            let readBack = readFrame(element)  // чтение разрешено и после отмены: итог должен быть достоверным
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
            if Task.isCancelled { break }
        }
        guard let finalFrame = lastFrame else { return MoveResult(outcome: .refused, passes: passes) }
        if let original, tolerance.isWithin(finalFrame, of: original) {
            return MoveResult(outcome: .refused, finalFrame: finalFrame, passes: passes)  // ничего не изменилось
        }
        return MoveResult(outcome: .clamped, finalFrame: finalFrame, passes: passes)  // сдвинулось, но не до цели
    }

    private func movability(of element: AXUIElement) -> Movability {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, AX.fullScreenAttribute] as CFArray
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard error == .success, let values else {
            switch error {
            case .cannotComplete: return .unresponsive
            case .invalidUIElement: return .gone
            default: return .unknown
            }
        }
        let items = AX.items(values, count: 4)
        // «Свёрнуто» обязано прочитаться: иначе свёрнутое окно приложения, отдающего значение необычным видом, могли бы тронуть.
        // «На весь экран» у многих окон не поддерживается вовсе — тогда это «нет».
        guard let minimized = AX.bool(items[2]) else { return .unknown }
        let isStandard = AX.string(items[0]) == WindowRole.window && AX.string(items[1]) == WindowRole.standardSubrole
        return isStandard && !minimized && !(AX.bool(items[3]) ?? false) ? .movable : .blocked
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
