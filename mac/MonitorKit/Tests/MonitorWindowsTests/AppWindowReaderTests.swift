import CoreGraphics
import Foundation
import Testing
@testable import MonitorWindows

/// Подставной порт Accessibility: окна — числа; что отдаст список и каждое окно, задаёт тест.
private final class ScriptedPort: AppWindowPort {
    var listing: WindowListing<Int> = .windows([])
    /// Если не пусто — ответы на чтение списка идут по очереди (повтор списка).
    var queuedListings: [WindowListing<Int>] = []
    var failures: [Int: WindowReadFailure] = [:]
    private(set) var listCalls = 0
    private(set) var readCalls: [Int] = []

    func listWindows() -> WindowListing<Int> {
        listCalls += 1
        if !queuedListings.isEmpty { return queuedListings.removeFirst() }
        return listing
    }

    func readWindow(_ element: Int, token: UInt64) -> Result<RawWindow, WindowReadFailure> {
        readCalls.append(element)
        if let failure = failures[element] { return .failure(failure) }
        let frame = Fixture.frame(on: Fixture.left, x: CGFloat(element) * 50, y: 60, width: 800, height: 600)
        return .success(RawWindow(token: token, title: "окно \(element)", frame: frame))
    }

    func isSame(_ lhs: Int, _ rhs: Int) -> Bool { lhs == rhs }
}

private final class TokenSource {
    private var last: UInt64 = 0
    func next() -> UInt64 {
        last += 1
        return last
    }
}

/// Читатель, подставной порт и источник номеров вместе; время — секундами от начала.
private struct Rig {
    var reader: AppWindowReader<Int>
    let port = ScriptedPort()
    let tokens = TokenSource()

    init(policy: AppWindowReaderPolicy = AppWindowReaderPolicy()) {
        reader = AppWindowReader<Int>(policy: policy)
    }

    @discardableResult
    mutating func scan(_ elements: [Int], at seconds: Double) -> AppReading {
        port.listing = .windows(elements)
        return reader.readWindows(through: port, now: { .seconds(seconds) }, makeToken: tokens.next)
    }
}

@Suite("Чтение окон одного приложения: память об окнах, «не отвечает», оборванное чтение")
struct AppWindowReaderTests {
    // MARK: Память об окнах (замечание 11)

    @Test("Окно на другом столе возвращается с тем же номером, сколько бы опросов за это время ни прошло")
    func windowKeepsItsNumberWhileAwayForManyScans() {
        var rig = Rig()
        let first = rig.scan([1, 2, 3], at: 0)
        // Окно 2 уехало на другой стол: Accessibility его не отдаёт. Опросов сто (раньше помнили только двенадцать).
        for step in 1...100 { rig.scan([1, 3], at: Double(step) * 10) }
        let back = rig.scan([1, 2, 3], at: 1_010)
        #expect(back.windows.map(\.token) == first.windows.map(\.token), "вернувшееся окно — то же окно")
        #expect(rig.reader.rememberedCount == 3)
    }

    @Test("Окно, отсутствовавшее больше срока памяти, забывается и возвращается новым; до этого срока — нет")
    func windowIsForgottenOnlyAfterTheMemoryExpires() throws {
        let memory = AppWindowReaderPolicy().elementMemory.inSeconds
        var rig = Rig()
        let first = rig.scan([1, 2], at: 0)
        let tokenOfSecond = try #require(first.windows.last?.token)
        rig.scan([1], at: memory - 1)
        #expect(rig.reader.element(forToken: tokenOfSecond) == 2, "срок ещё не вышел: окно можно двигать по прежнему номеру")
        rig.scan([1], at: memory + 1)
        #expect(rig.reader.element(forToken: tokenOfSecond) == nil, "срок вышел: забыто")
        let back = rig.scan([1, 2], at: memory + 2)
        #expect(back.windows.last?.token != tokenOfSecond, "вернулось новым окном")
    }

    @Test("Память об окнах не короче срока, на который профиль держит привязку «окно ↔ запись»")
    func memoryCoversTheProfileBindingLifetime() {
        let bindingMemory = Duration.seconds(ProfileUpdater.Policy().bindingMemory)
        #expect(AppWindowReaderPolicy().elementMemory >= bindingMemory)
        #expect(AppWindowReaderPolicy().elementMemory >= WindowHandle.hiddenLifetime)
    }

    @Test("Сверх предела забываются давнее всех не виденные окна, а не новые")
    func capacityForgetsTheOldestFirst() throws {
        var policy = AppWindowReaderPolicy()
        policy.maximumElements = 5
        var rig = Rig(policy: policy)
        var tokens: [Int: UInt64] = [:]
        for element in 1...7 {
            let reading = rig.scan([element], at: Double(element))
            tokens[element] = try #require(reading.windows.first?.token)
        }
        let first = try #require(tokens[1]), second = try #require(tokens[2])
        let third = try #require(tokens[3]), last = try #require(tokens[7])
        #expect(rig.reader.rememberedCount == 5)
        #expect(rig.reader.element(forToken: first) == nil && rig.reader.element(forToken: second) == nil)
        #expect(rig.reader.element(forToken: third) == 3 && rig.reader.element(forToken: last) == 7)
    }

    // MARK: Окно, пролежавшее на другом столе, и профиль (замечание 11, сквозной случай)

    /// Те же шаги, что в живой программе: читатель → склейка описи → обновление профиля.
    private struct Pipeline {
        var rig: Rig
        var updater = ProfileUpdater()
        var records: [WindowRecord] = []
        var lastSummary = ProfileUpdater.Summary()
        let app = AppTarget(pid: 20, bundleID: "com.example.notes")
        let date0 = Date(timeIntervalSince1970: 1_760_000_000)

        init(policy: AppWindowReaderPolicy = AppWindowReaderPolicy()) {
            rig = Rig(policy: policy)
        }

        mutating func cycle(_ elements: [Int], at seconds: Double) {
            let reading = rig.scan(elements, at: seconds)
            let scan = ScanComposer.compose(targets: [app], reads: [(app, reading)], timedOut: [], server: [])
            let result = updater.update(
                records: records, scan: scan.windows, areas: Fixture.areas(),
                alivePIDs: scan.runningPIDs, at: date0.addingTimeInterval(seconds)
            )
            records = result.records
            lastSummary = result.summary
        }
    }

    @Test("Окно, пролежавшее на другом столе сотню опросов, возвращается тем же окном: второй записи в профиле нет")
    func returningWindowDoesNotGetASecondRecord() {
        var pipeline = Pipeline()
        pipeline.cycle([1, 2, 3], at: 0)
        #expect(pipeline.records.count == 3)
        for step in 1...40 { pipeline.cycle([1, 3], at: Double(step) * 10) }
        #expect(pipeline.records.count == 3, "пропавшее окно из профиля не удаляется")
        pipeline.cycle([1, 2, 3], at: 410)
        #expect(pipeline.records.count == 3, "вернувшееся окно не стало новым")
        #expect(pipeline.lastSummary.added == 0)
    }

    @Test("Если источник забывает окно раньше, чем профиль — вернувшееся окно получает вторую запись (так выглядела ошибка)")
    func aSourceThatForgetsTooSoonDuplicatesTheRecord() {
        var policy = AppWindowReaderPolicy()
        policy.elementMemory = .seconds(120)
        var pipeline = Pipeline(policy: policy)
        pipeline.cycle([1, 2, 3], at: 0)
        for step in 1...40 { pipeline.cycle([1, 3], at: Double(step) * 10) }
        pipeline.cycle([1, 2, 3], at: 410)
        #expect(pipeline.records.count == 4, "окно вернулось новым номером, а старая запись осталась привязанной к мёртвому")
    }

    // MARK: Не отвечает (замечание 13)

    @Test("Споткнулись посреди списка окон: приложение «не отвечает», а уже прочитанные окна отданы")
    func stumbleMidwayIsUnresponsiveWithTheWindowsAlreadyRead() {
        var rig = Rig()
        rig.port.failures[2] = .cannotComplete
        let reading = rig.scan([1, 2, 3], at: 0)
        #expect(reading.status == .unresponsive)
        #expect(reading.windows.map(\.title) == ["окно 1"])
        #expect(rig.port.readCalls == [1, 2], "третье окно не читается: приложение уже споткнулось")
    }

    @Test("Споткнулись на первом же окне: «не отвечает», окон нет")
    func stumbleOnTheFirstWindow() {
        var rig = Rig()
        rig.port.failures[1] = .cannotComplete
        let reading = rig.scan([1, 2], at: 0)
        #expect(reading.status == .unresponsive && reading.windows.isEmpty)
    }

    @Test("Оборванное чтение доходит до плана: непрочитанные окна ждут повтора по таймеру, как окна не отвечающего приложения")
    func partialReadReachesThePlanAsUnresponsive() {
        let app = AppTarget(pid: 20, bundleID: "com.example.notes")
        var rig = Rig()
        rig.port.failures[2] = .cannotComplete
        let reading = rig.scan([1, 2, 3], at: 0)
        let records = (1...3).map { index in
            Fixture.record(app.bundleID, title: "окно \(index)", ordinal: index - 1, slot: Fixture.left,
                           frame: Fixture.frame(on: Fixture.left, x: CGFloat(index) * 50, y: 60, width: 800, height: 600))
        }

        let scan = ScanComposer.compose(targets: [app], reads: [(app, reading)], timedOut: [], server: [])
        #expect(scan.unresponsiveBundleIDs == [app.bundleID])
        let plan = RestorePlanner.plan(records: records, scan: scan, areas: Fixture.areas())
        #expect(plan.pending.count == 2 && plan.pending.allSatisfy { $0.reason == .appUnresponsive })
        var ledger = PendingLedger()
        ledger.replace(with: plan.pending)
        let armed = ledger.scheduleUnresponsiveRetry(at: .seconds(10))
        #expect(armed, "у неотвеченных окон есть повтор по таймеру")

        // Прежнее поведение: оборванное чтение отдавали как «ответило» — причина была «окно не найдено», повтора по таймеру не было.
        let oldScan = ScanComposer.compose(targets: [app], reads: [(app, AppReading(status: .ok, windows: reading.windows))], timedOut: [], server: [])
        let oldPlan = RestorePlanner.plan(records: records, scan: oldScan, areas: Fixture.areas())
        #expect(oldPlan.pending.allSatisfy { $0.reason == .noMatch })
        var oldLedger = PendingLedger()
        oldLedger.replace(with: oldPlan.pending)
        let oldArmed = oldLedger.scheduleUnresponsiveRetry(at: .seconds(10))
        #expect(!oldArmed)
    }

    @Test("Окно закрылось между списком и чтением: его пропускаем, остальные читаем, приложение отвечает")
    func aWindowThatClosedMeanwhileIsSkipped() {
        var rig = Rig()
        rig.port.failures[2] = .other
        let reading = rig.scan([1, 2, 3], at: 0)
        #expect(reading.status == .ok)
        #expect(reading.windows.map(\.title) == ["окно 1", "окно 3"])
    }

    // MARK: Пауза

    @Test("Два неответа подряд — пауза: ни одного вызова системы, пока она не кончилась; потом чтение возобновляется")
    func pauseAfterTwoConsecutiveFailures() {
        var rig = Rig()
        rig.port.failures[2] = .cannotComplete
        let first = rig.scan([1, 2, 3], at: 0)  // первый неответ — ещё не пауза
        let pausedAfterFirst = rig.reader.isPaused(at: .seconds(1))
        #expect(first.status == .unresponsive && !pausedAfterFirst)
        rig.scan([1, 2, 3], at: 10)  // второй подряд: молчит до 40 с
        let calls = rig.port.readCalls.count
        let listCalls = rig.port.listCalls
        let during = rig.scan([1, 2, 3], at: 39)
        #expect(during.status == .unresponsive && during.windows.isEmpty)
        #expect(rig.port.readCalls.count == calls && rig.port.listCalls == listCalls, "в паузе приложение не трогают")

        rig.port.failures = [:]
        let after = rig.scan([1, 2, 3], at: 40)
        #expect(after.status == .ok && after.windows.count == 3)
    }

    @Test("Пауза отсчитывается от момента второго неответа, а не от начала опроса, который шёл секундами")
    func pauseCountsFromTheSecondFailureNotFromTheScanStart() {
        let port = ScriptedPort()
        let tokens = TokenSource()
        var reader = AppWindowReader<Int>()
        // Первый «не могу ответить» при чтении списка — на 0 с; второй — на 12 с (повтор списка шёл долго): пауза до 42 с.
        port.queuedListings = [.cannotComplete, .cannotComplete]
        let times: [Duration] = [.seconds(0), .seconds(0), .seconds(12)]
        var next = 0
        let reading = reader.readWindows(through: port, now: {
            defer { next = min(next + 1, times.count - 1) }
            return times[next]
        }, makeToken: tokens.next)
        #expect(reading.status == .unresponsive)
        let stillPaused = reader.isPaused(at: .seconds(41))
        #expect(stillPaused, "30 с с момента второго неответа (12 с), а не с начала опроса (0 с)")
        let released = reader.isPaused(at: .seconds(42))
        #expect(!released)
    }

    @Test("Повтор очереди отложенных для молчащего приложения приходится на время, когда его пауза уже кончилась")
    func theLedgerRetryLandsAfterThePause() {
        var rig = Rig()
        rig.port.failures[1] = .cannotComplete
        rig.scan([1], at: 100)
        rig.scan([1], at: 101)  // пауза началась на 101 с
        var ledger = PendingLedger()
        ledger.replace(with: [PendingRecord(recordID: UUID(), bundleID: "com.example.notes", reason: .appUnresponsive)])
        let armed = ledger.scheduleUnresponsiveRetry(at: .seconds(101))
        #expect(armed)
        let retryAt = ledger.retryAt ?? .zero
        let stillPaused = rig.reader.isPaused(at: retryAt - .milliseconds(1))
        #expect(!stillPaused, "к сроку повтора пауза кончилась")
        rig.port.failures = [:]
        #expect(rig.scan([1], at: retryAt.inSeconds).status == .ok, "повтор не пропал впустую")
    }

    @Test("Одно «не могу ответить» при чтении списка повторяется; два подряд — «не отвечает» и пауза")
    func listIsRetriedOnceThenTheAppIsDeclaredUnresponsive() {
        var rig = Rig()
        rig.port.queuedListings = [.cannotComplete, .windows([1])]
        let recovered = rig.reader.readWindows(through: rig.port, now: { .seconds(0) }, makeToken: rig.tokens.next)
        #expect(recovered.status == .ok && recovered.windows.count == 1 && rig.port.listCalls == 2)

        rig.port.queuedListings = [.cannotComplete, .cannotComplete]
        let silent = rig.reader.readWindows(through: rig.port, now: { .seconds(10) }, makeToken: rig.tokens.next)
        #expect(silent.status == .unresponsive && silent.windows.isEmpty && rig.port.listCalls == 4)
        rig.scan([1], at: 20)
        #expect(rig.port.listCalls == 4, "приложение молчит — список не запрашивался")
    }

    @Test("Ответы системы на список окон переводятся в статусы чтения")
    func listingMapsToStatuses() {
        func status(_ listing: WindowListing<Int>) -> AppReading.Status {
            var rig = Rig()
            rig.port.listing = listing
            return rig.reader.readWindows(through: rig.port, now: { .zero }, makeToken: rig.tokens.next).status
        }
        #expect(status(.noPermission) == .noPermission)
        #expect(status(.unsupported) == .unsupported)
        #expect(status(.noList) == .ok)
        #expect(status(.windows([])) == .ok)
    }
}
