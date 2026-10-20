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

    private let app: AXUIElement
    /// Решения о чтении окон этого приложения: память об окнах между опросами, «не отвечает» и паузы — чистая логика
    /// (`AppWindowReader` в MonitorWindows, проверяется без Accessibility). Здесь только вызовы Accessibility.
    private var reader = AppWindowReader<AXUIElement>()
    private let origin = ContinuousClock.now

    init(pid: pid_t) {
        _ = AX.processConfigured
        self.pid = pid
        self.queue = DispatchSerialQueue(label: "agency.uxcode.monitor.ax.\(pid)", qos: .utility)
        self.app = AXUIElementCreateApplication(pid)
        AX.setTimeout(app)
    }

    /// Монотонное время от создания актора; `ContinuousClock` идёт и пока система спит.
    private var now: Duration {
        origin.duration(to: ContinuousClock.now)
    }

    // MARK: Чтение

    /// Окна приложения в порядке Accessibility. Каждое читается ОДНИМ вызовом `AXUIElementCopyMultipleAttributeValues`.
    /// Правила (повтор чтения списка, два «не отвечает» подряд — пауза, оборванное чтение — «не отвечает» с прочитанными
    /// окнами, память об окнах по времени) — в `AppWindowReader`.
    func readWindows() -> AppReading {
        reader.readWindows(through: AXWindowPort(app: app), now: { self.now }, makeToken: AXTokens.next)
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
        guard let element = reader.element(forToken: token) else { return MoveResult(outcome: .refused) }
        if Task.isCancelled { return MoveResult(outcome: .refused) }
        if reader.isPaused(at: now) { return MoveResult(outcome: .appUnresponsive) }
        AX.setTimeout(element)
        // Последняя защита: окно могли свернуть или развернуть на весь экран уже после опроса. Такое не трогаем.
        switch movability(of: element) {
        case .movable:
            break
        case .unresponsive:
            reader.noteCannotComplete(at: now)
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
            if errors.contains(.cannotComplete), reader.noteCannotComplete(at: now) {
                return MoveResult(outcome: .appUnresponsive, finalFrame: lastFrame, passes: passes)
            }
            try? await Task.sleep(for: .milliseconds(120))
            let readBack = readFrame(element)  // чтение разрешено и после отмены: итог должен быть достоверным
            if readBack.error == .cannotComplete, reader.noteCannotComplete(at: now) {
                return MoveResult(outcome: .appUnresponsive, finalFrame: lastFrame, passes: passes)
            }
            if let frame = readBack.frame {
                lastFrame = frame
                if tolerance.isWithin(frame, of: target) {
                    reader.noteResponded()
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

/// Вызовы Accessibility для читателя окон одного приложения. Создаётся на один опрос внутри актора `AppAX`; элементы
/// наружу не выходят.
private struct AXWindowPort: AppWindowPort {
    let app: AXUIElement

    func listWindows() -> WindowListing<AXUIElement> {
        var rawList: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawList) {
        case .success:
            guard let rawList, CFGetTypeID(rawList) == CFArrayGetTypeID() else { return .noList }
            let array = unsafeDowncast(rawList, to: CFArray.self)
            var elements: [AXUIElement] = []
            for index in 0..<CFArrayGetCount(array) {
                guard let pointer = CFArrayGetValueAtIndex(array, index) else { continue }
                let object = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
                guard CFGetTypeID(object) == AXUIElementGetTypeID() else { continue }
                elements.append(unsafeDowncast(object, to: AXUIElement.self))
            }
            return .windows(elements)
        case .cannotComplete:
            return .cannotComplete
        case .apiDisabled:
            return .noPermission
        default:
            return .unsupported
        }
    }

    func readWindow(_ element: AXUIElement, token: UInt64) -> Result<RawWindow, WindowReadFailure> {
        AX.setTimeout(element)  // таймаут не переходит на «равные» объекты: ставим на тот, что читаем сейчас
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

    func isSame(_ lhs: AXUIElement, _ rhs: AXUIElement) -> Bool {
        CFEqual(lhs, rhs)
    }
}
