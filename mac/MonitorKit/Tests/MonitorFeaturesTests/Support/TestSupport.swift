import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

/// Временная папка теста: исчезает вместе с ним.
final class TempDir: @unchecked Sendable {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "monitor-features-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appending(path: name) }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Ручное время модели: «сейчас» стоит на месте, пока тест не вызовет `advance`; спящие на этих часах задачи
/// (тики, опросы, исчезновение баннера) просыпаются по порядку сроков.
final class ManualTime: @unchecked Sendable {
    let clock = ManualClock()
    let base: Date

    init(base: Date = MonitorFixtures.referenceNow) {
        self.base = base
    }

    var now: Date {
        let offset = clock.now.offset.components
        return base.addingTimeInterval(Double(offset.seconds) + Double(offset.attoseconds) / 1e18)
    }

    var source: TimeSource {
        TimeSource(now: { [self] in now }, sleep: { [clock] duration in try await clock.sleep(for: duration) })
    }

    func advance(_ seconds: Int) async {
        await clock.advance(by: .seconds(seconds))
    }

    /// Доли секунды: вопросы «Начать?» и «Удалить?» различают 0,3 с и 0,8 с после появления.
    func advance(milliseconds: Int) async {
        await clock.advance(by: .milliseconds(milliseconds))
    }
}

/// Ждёт условия. Срок считается ШАГАМИ по 5 мс, а не часами: наборы тестов на главном потоке делят его, и одно долгое
/// рисование (первый `ImageRenderer`, запуск AppKit — до 6 секунд под нагрузкой) останавливает все соседние ожидания разом.
/// Ожидание по часам в такой момент «просрочивалось» бы, не успев даже проверить условие; шаги стоят, пока стоит главный
/// поток. Условие выполнилось — возвращаемся сразу, так что щедрый предел ничего не стоит.
@MainActor
func eventually(steps: Int = 4_000, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<steps {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// То же, что `eventually`, когда условие надо спросить у actor (слой скорости курсора): `await` внутри условия.
@MainActor
func eventuallyAsync(steps: Int = 4_000, _ condition: () async -> Bool) async -> Bool {
    for _ in 0..<steps {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Модель на подставных службах и ручном времени: всё, что нужно тестам модели, в одном месте.
@MainActor
struct ModelRig {
    let displays: FakeDisplayControl
    let windows: FakeWindowControl
    let permissions: FakePermissionChecker
    let login: FakeLoginItem
    let store: MemorySettingsStore
    let dimmer: FakeDimmer
    /// Подставной слой скорости курсора; `nil` — модель без него (так во всех тестах, кроме тестов скорости курсора).
    let pointerSpeed: FakePointerSpeed?
    let time: ManualTime
    let model: AppModel

    init(
        permission: PermissionState = .granted,
        display: DisplayLayerState = DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
        windows windowState: WindowLayerState = WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: false,
            confirmedSetID: MonitorFixtures.oldSetID
        ),
        settings: AppSettingsValues = AppSettingsValues(autoRestore: true),
        installedCheck: (@Sendable () -> InstalledUpdate?)? = nil,
        pointerSpeed pointerLayer: FakePointerSpeed? = nil
    ) {
        displays = FakeDisplayControl(state: display)
        windows = FakeWindowControl(state: windowState)
        permissions = FakePermissionChecker(permission)
        login = FakeLoginItem()
        store = MemorySettingsStore(settings)
        dimmer = FakeDimmer()
        pointerSpeed = pointerLayer
        time = ManualTime()
        model = AppModel(
            displays: displays, windows: windows, permissions: permissions, loginItem: login,
            settings: store, time: time.source, installedCheck: installedCheck, dimmer: dimmer, pointerSpeed: pointerLayer
        )
        model.timeZone = MonitorFixtures.timeZone
        model.wallpapers = SquareWallpapers.shared
    }

    /// Запускает модель и ждёт, пока первичная загрузка отработает целиком.
    func start() async {
        model.start()
        await model.bootstrapTask?.value
        _ = await eventually { model.canvas.monitors.count == 4 && !model.profiles.isEmpty }
    }

    /// Ждёт, пока в ручных часах уснёт `count` задач (тики, опросы, таймер баннера): только после этого `advance` их разбудит.
    func waitForSleepers(_ count: Int = 1) async {
        _ = await eventually { time.clock.sleeperCount == count }
    }

    /// Двигает время шагами, после каждого шага дожидаясь, что спящие задачи снова уснули: под нагрузкой (соседние
    /// наборы тестов делят главный поток) задача может записаться на сон позже конца `advance` и «проспать» шаг.
    func advance(_ seconds: Int, step: Int = 1, sleepers: Int = 1) async {
        var left = seconds
        while left > 0 {
            let chunk = min(step, left)
            await time.advance(chunk)
            await waitForSleepers(sleepers)
            left -= chunk
        }
    }
}
