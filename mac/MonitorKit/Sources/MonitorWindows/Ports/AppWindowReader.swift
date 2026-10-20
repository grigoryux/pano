import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// AppWindowReader — решения, которые принимаются при чтении окон ОДНОГО приложения, без обращений к системе:
//
//   • память об окнах между опросами: окно опознаётся по элементу (в живом слое это `AXUIElement`, сравнение `CFEqual`)
//     и получает постоянный номер (`token`). Окно, которого не видно (другой стол), помнится по ВРЕМЕНИ, не по числу
//     опросов: сколько бы опросов ни прошло, оно вернётся с тем же номером, пока не истёк `elementMemory`;
//   • «не отвечает»: два «не могу ответить» подряд (в одном опросе или в соседних) — приложение молчит и не опрашивается
//     `pause`; оборванное чтение (споткнулись посреди списка окон) — тоже «не отвечает», с теми окнами, что успели прочитать;
//   • статусы ответа (`AppReading.Status`) по ответам системы.
//
// Живой слой (`AppAX` в MonitorMac) даёт только порт `AppWindowPort` — сами вызовы Accessibility, — и время. Так вся логика
// проверяется на подставном порте, без Accessibility и без экрана.
// ═══════════════════════════════════════════════════════════════════════════════

/// Список окон приложения, как его отдала система.
public enum WindowListing<Element> {
    case windows([Element])
    /// Система ответила успехом, но не списком: окон нет.
    case noList
    /// Приложение не смогло ответить (занято, зависло).
    case cannotComplete
    /// Accessibility отвечает «нет права».
    case noPermission
    /// Приложение не отдаёт список окон.
    case unsupported
}

/// Почему не удалось прочитать одно окно.
public enum WindowReadFailure: Error, Sendable, Equatable {
    /// Приложение не смогло ответить (занято, зависло).
    case cannotComplete
    /// Окно закрылось между списком и чтением или не отдало положение и размер: пропускаем, это бывает.
    case other
}

/// Вызовы системы, которые нужны читателю окон одного приложения. Настоящий порт — в MonitorMac (Accessibility).
public protocol AppWindowPort<Element> {
    associatedtype Element
    /// Список окон приложения — один вызов.
    func listWindows() -> WindowListing<Element>
    /// Читает окно целиком. `token` — его постоянный номер, уже присвоенный читателем.
    func readWindow(_ element: Element, token: UInt64) -> Result<RawWindow, WindowReadFailure>
    /// Один и тот же элемент (окно опознаётся сравнением элементов, а не номерами системы).
    func isSame(_ lhs: Element, _ rhs: Element) -> Bool
}

public struct AppWindowReaderPolicy: Sendable, Equatable {
    /// Сколько помним элемент, которого не видно. Не короче срока, на который профиль держит привязку «окно ↔ запись»
    /// (`WindowHandle.hiddenLifetime`), плюс запас на расхождение настенных часов профиля и монотонных часов чтения.
    public var elementMemory: Duration = WindowHandle.hiddenLifetime + .seconds(3600)
    /// Предел числа помнимых элементов одного приложения: окна, открытые и закрытые за сутки, не копятся без границы.
    /// Сверх предела забываются давнее всех не виденные.
    public var maximumElements = 1_000
    /// Сколько «не отвечает» подряд делают приложение молчащим.
    public var failuresToDeclareUnresponsive = 2
    /// Сколько молчащее приложение не опрашивается.
    public var pause: Duration = AppReading.unresponsivePause

    public init() {}
}

public struct AppWindowReader<Element> {
    private struct Known {
        var element: Element
        var token: UInt64
        var lastSeen: Duration
    }

    public let policy: AppWindowReaderPolicy
    private var known: [Known] = []
    private var failures = 0
    private var pausedUntil: Duration?

    public init(policy: AppWindowReaderPolicy = AppWindowReaderPolicy()) {
        self.policy = policy
    }

    /// Сколько элементов помним сейчас.
    public var rememberedCount: Int { known.count }

    /// Элемент окна по его номеру; `nil`, если окно забыто.
    public func element(forToken token: UInt64) -> Element? {
        known.first { $0.token == token }?.element
    }

    // MARK: Не отвечает

    /// Приложение сейчас в паузе (молчит). Когда пауза кончилась, счёт неответов начинается заново.
    public mutating func isPaused(at now: Duration) -> Bool {
        guard let until = pausedUntil else { return false }
        if now < until { return true }
        pausedUntil = nil
        failures = 0
        return false
    }

    /// Ещё один «не могу ответить». `true` — это уже второй подряд: приложение молчит и уходит в паузу.
    @discardableResult
    public mutating func noteCannotComplete(at now: Duration) -> Bool {
        failures += 1
        guard failures >= policy.failuresToDeclareUnresponsive else { return false }
        pausedUntil = now + policy.pause
        return true
    }

    /// Приложение ответило: счёт неответов обнуляется.
    public mutating func noteResponded() {
        failures = 0
    }

    // MARK: Чтение

    /// Окна приложения в порядке, в каком их отдаёт система. Первое «не могу ответить» при чтении списка повторяется один
    /// раз; два подряд — приложение молчит. Окна, на которых приложение споткнулось, дальше не читаются: двадцать окон по
    /// 0,8 с не должны занимать очередь на шестнадцать секунд.
    ///
    /// Оборванное чтение всегда `.unresponsive` — вместе с теми окнами, что успели прочитать (`ScanComposer` их принимает):
    /// приложение попадает в «не отвечают», и записи непрочитанных окон получают повтор по таймеру.
    ///
    /// - Parameter now: часы читателя (монотонное время). Спрашиваются в момент каждого неответа: пауза отсчитывается от
    ///   него, а не от начала опроса, который может идти секундами.
    public mutating func readWindows(
        through port: some AppWindowPort<Element>,
        now: () -> Duration,
        makeToken: () -> UInt64
    ) -> AppReading {
        let started = now()
        if isPaused(at: started) { return AppReading(status: .unresponsive) }

        var listing = WindowListing<Element>.cannotComplete
        for _ in 0..<policy.failuresToDeclareUnresponsive {
            listing = port.listWindows()
            guard case .cannotComplete = listing else { break }
            if noteCannotComplete(at: now()) { break }  // второй раз подряд: не ждём третьего
        }
        let elements: [Element]
        switch listing {
        case .windows(let list):
            elements = list
        case .noList:
            failures = 0
            return AppReading(status: .ok)
        case .cannotComplete:
            return AppReading(status: .unresponsive)
        case .noPermission:
            return AppReading(status: .noPermission)
        case .unsupported:
            return AppReading(status: .unsupported)
        }

        var result: [RawWindow] = []
        var stumbled = false
        for element in elements {
            let token = remember(element, through: port, at: started, makeToken: makeToken)
            switch port.readWindow(element, token: token) {
            case .success(let window):
                result.append(window)
            case .failure(.cannotComplete):
                stumbled = true
                noteCannotComplete(at: now())
            case .failure(.other):
                break  // окно закрылось между списком и чтением — бывает
            }
            if stumbled { break }
        }
        forgetExpired(at: now())
        if stumbled { return AppReading(status: .unresponsive, windows: result) }
        failures = 0
        return AppReading(status: .ok, windows: result)
    }

    /// Номер элемента: прежний, если такой элемент уже встречался, иначе новый.
    private mutating func remember(
        _ element: Element,
        through port: some AppWindowPort<Element>,
        at now: Duration,
        makeToken: () -> UInt64
    ) -> UInt64 {
        if let index = known.firstIndex(where: { port.isSame($0.element, element) }) {
            known[index].lastSeen = now
            return known[index].token
        }
        let token = makeToken()
        known.append(Known(element: element, token: token, lastSeen: now))
        return token
    }

    /// Забывает давно не виденные элементы по времени, а сверх предела — давнее всех не виденные.
    private mutating func forgetExpired(at now: Duration) {
        known.removeAll { now - $0.lastSeen > policy.elementMemory }
        guard known.count > policy.maximumElements else { return }
        let excess = known.count - policy.maximumElements
        let oldest = Set(known.indices.sorted { known[$0].lastSeen < known[$1].lastSeen }.prefix(excess))
        known = known.enumerated().filter { !oldest.contains($0.offset) }.map(\.element)
    }
}
