import AppKit
import Foundation
import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import MonitorMac
import MonitorWindows
import Synchronization

// ═══════════════════════════════════════════════════════════════════════════════
// `--smoke-runtime`: сквозная проверка сборки программы на НАСТОЯЩИХ экранах и окнах владельца — без окна, без значка и без записи.
// Те же переводчики (`MonitorBridge`), те же координаторы и пробы, что в `LiveRuntime`, но:
//   • применитель раскладки и перемещатель окон здесь ОТКАЗЫВАЮТ по построению — менять экраны и двигать окна эта проверка не
//     может (CoreGraphics-записи и Accessibility-записи в этом файле нет вовсе);
//   • данные и журнал лежат во ВРЕМЕННОЙ папке, настоящие раскладки владельца не читаются и не пишутся.
// Шаги: набор собрался и «раскладки нет» → «Сохранить» (во временную папку) → «всё на месте», холст, список, разница пуста,
// «Применить сейчас» говорит «менять нечего» → право → «Сохранить окна» и сухой прогон «сдвинула бы N» → рабочие столы (точный
// источник, столы каждого экрана, окна по столам, запасной файл, время вызовов; сквозь окно программы) → проверка записи.
// Второй вход монитора (строгое подозрение, `DuplicateSuspicion`), о котором владелец ещё не решил: проверяется мир «после «Спрятать»»
// — решение «прятать» пишется во ВРЕМЕННЫЙ файл раскладок, а проба показывает второй вход видеоповтором его оригинала. В экраны при
// этом ничего не пишется (`HiddenDuplicateProbe` только переписывает прочитанный снимок).
// Код 0 — всё сошлось; 1 — нет; 75 — проверять нечего: нет сессии пользователя, либо окна проверить нельзя (экран заблокирован — тогда
// Accessibility не отдаёт окон, или у процесса нет права «Универсальный доступ») — экраны проверены, окна пропущены. Пропуск не
// скрывает провал: если экран не заблокирован и право есть, пустой рабочий стол — красный.
// Идёт в гейте последним шагом (десятки секунд, под общим замком) и руками перед выдачей сборки.
// ═══════════════════════════════════════════════════════════════════════════════

private struct RefusingApplier: LayoutApplier {
    func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure> {
        .failure(.precondition("запись раскладки запрещена в самопроверке"))
    }
}

private struct RefusingMover: WindowMover {
    func move(_ request: MoveRequest) async -> MoveResult {
        MoveResult(outcome: .refused)
    }
}

/// Проба «как после «Спрятать»»: настоящие экраны, но второй вход каждой пары показан видеоповтором оригинала (там же, где оригинал).
/// Только чтение: меняется прочитанный снимок, а не экраны.
private struct HiddenDuplicateProbe: DisplayProbe {
    let base: any DisplayProbe
    let decisions: [DuplicateDecision]

    func snapshot() async -> DisplaySnapshot {
        var snapshot = await base.snapshot()
        let onDesktop = snapshot.active
        for decision in decisions {
            guard let original = onDesktop.first(where: { $0.key == decision.original }) else { continue }
            for index in snapshot.displays.indices
            where snapshot.displays[index].key == decision.duplicate && snapshot.displays[index].isOnDesktop {
                snapshot.displays[index].mirrorOf = original.runtimeID
                snapshot.displays[index].bounds.origin = original.bounds.origin
            }
        }
        return snapshot
    }
}

/// Последнее значение потока состояний (для ожидания «пока не станет таким-то»).
private final class Latest<Value: Sendable>: @unchecked Sendable {
    private let state = Mutex<Value?>(nil)
    func set(_ value: Value) { state.withLock { $0 = value } }
    var value: Value? { state.withLock { $0 } }
}

enum RuntimeSmoke {
    /// Ждёт асинхронную работу, КРУТЯ главный цикл событий: имена мониторов берутся с главного потока.
    static func run() -> Int32 {
        let result = Latest<Int32>()
        Task { result.set(await report()) }
        while result.value == nil {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        return result.value ?? 1
    }

    private static func report() async -> Int32 {
        var failures = 0
        var windowsSkipped = false
        func check(_ name: String, _ passed: Bool, _ detail: String = "") {
            print("\(passed ? "ok     " : "ПРОВАЛ ") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
            if !passed { failures += 1 }
        }

        let first = await LiveDisplayProbe().snapshot()
        guard !first.displays.isEmpty else {
            print("экранов не видно: нет сессии пользователя?")
            return SelfChecks.skipped
        }
        print("--smoke-runtime: настоящие экраны и окна, запись запрещена; данные — во временной папке")

        let root = FileManager.default.temporaryDirectory.appending(path: "monitor-runtime-smoke-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = MonitorPaths.temporary(root: root)
        let log = JSONLEventLog(url: paths.eventsFile)

        // Второй вход, о котором владелец не решил: «Запомнить» до решения отказывает, а план с ним, стоящим углом к соседу, недопустим.
        // Проверяем мир «после «Спрятать»»: решение — во временный файл, второй вход — повтором оригинала в пробе (экраны не меняются).
        let store = LayoutStore(url: paths.layoutsFile, sink: log)
        let liveKinds = DisplayConnections.classify(first.displays, outputs: await LiveConnectionProbe().nativeOutputs())
        let hides = DuplicateSuspicion.suspects(in: first, connections: liveKinds).filter(\.isUndecided).map {
            DuplicateDecision(duplicate: $0.duplicate.key, original: $0.original.key, hide: true, decidedAt: Date())
        }
        for decision in hides {
            do {
                try await store.setDuplicateDecision(decision)
                print("второй вход \(decision.original.name): проверка как после «Спрятать»")
            } catch {
                check("второй вход \(decision.original.name): решение «прятать» во временной папке", false, "\(error)")
            }
        }

        // Те же детали, что в LiveRuntime, но с отказывающими применителем и перемещателем и временными путями.
        let probe: any DisplayProbe = hides.isEmpty ? LiveDisplayProbe() : HiddenDuplicateProbe(base: LiveDisplayProbe(), decisions: hides)
        let seen = hides.isEmpty ? first : await probe.snapshot()
        let displayCoordinator = DisplayCoordinator(
            probe: probe, modes: CGModeCatalog(), applier: RefusingApplier(), store: store, sink: log, clock: ContinuousClock())
        let ports = LiveWindowPorts()
        let connections = LiveConnectionProbe()
        let windowCoordinator = WindowCoordinator(
            source: ports.source, mover: RefusingMover(), permission: ports.permission, drag: ports.drag, areas: ports.areas,
            desktops: ports.desktops, screenSlots: ScreenSlotsAdapter(probe: probe, store: store, connections: connections),
            store: WindowsStore(url: paths.windowsFile), events: log, clock: ContinuousClock(), mode: .shadow)
        let windowAdapter = WindowControlAdapter(backend: windowCoordinator, windowsFile: paths.windowsFile)
        let displayAdapter = DisplayControlAdapter(
            coordinator: displayCoordinator, store: store, probe: probe, sink: log, connections: connections,
            autoApplyChanged: { [windowAdapter] on in await windowAdapter.setAutoRestore(on) })
        let permission = PermissionAdapter(
            checker: AXPermissionProbe(), memoryFile: paths.dataRoot.appending(path: "permission.json"), request: {})

        let events = await MainActor.run {
            DisplayEventSource(receivers: [displayCoordinator], onStart: { await displayCoordinator.start() })
        }
        let phases = displayCoordinator.phases
        let triggers = WorkspaceTriggers()
        let windowLoop = Task { await windowCoordinator.run(phases: phases, triggers: triggers.stream) }
        defer { windowLoop.cancel() }

        let displayState = Latest<DisplayLayerState>()
        let windowState = Latest<WindowLayerState>()
        let displayWatcher = Task { for await state in displayAdapter.stateUpdates() { displayState.set(state) } }
        let windowWatcher = Task { for await state in windowAdapter.stateUpdates() { windowState.set(state) } }
        defer {
            displayWatcher.cancel()
            windowWatcher.cancel()
        }

        displayAdapter.start()
        windowAdapter.start()
        await MainActor.run { events.start() }
        // Короткие паузы: проверка не должна ждать пять минут «как в жизни».
        await displayAdapter.setTuning(RestoreTuning(settleSeconds: 1, settleAfterWakeSeconds: 2, unknownSetSeconds: 3, partialSetSeconds: 10))

        func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return condition()
        }

        // 1. Набор собрался: раскладки в пустой временной папке нет.
        let noProfile = await wait(25) { if case .noProfile? = displayState.value?.status { true } else { false } }
        check("слой экранов: набор собран, раскладки пока нет", noProfile, "\(displayState.value.map { "\($0.status)" } ?? "нет состояния")")

        // 2. Холст: экраны с именами из паспорта и местами.
        let canvas = await displayAdapter.currentMonitors()
        check("холст: экраны на месте", !canvas.monitors.isEmpty && canvas.connectedCount == seen.active.count, "экранов \(canvas.monitors.count)")
        // Второй вход после «Спрятать» на холсте не рисуется, у оригинала — пометка «спрятан» (для «Показать»); вопроса о нём нет.
        if !hides.isEmpty {
            let hidden = canvas.monitors.filter(\.hiddenDuplicate).map(\.slot.rawValue)
            check("второй вход как после «Спрятать»: на холсте его нет, у оригинала — «спрятан», вопроса нет",
                  hidden.count == hides.count && !canvas.monitors.contains { $0.duplicateOf != nil },
                  "спрятан у: \(hidden.joined(separator: ", "))")
        }
        for monitor in canvas.monitors {
            print("        \(monitor.slot): «\(monitor.name)» \(Int(monitor.bounds.width))×\(Int(monitor.bounds.height)) в (\(Int(monitor.bounds.minX)), \(Int(monitor.bounds.minY)))\(monitor.isBuiltIn ? " [встроенный]" : "")")
        }
        // Безымянный внешний — macOS получила по кабелю запасной паспорт без имени (замер 24.10.2026): сохранить раскладку нельзя, и всё
        // дальше покраснеет следом. Лечится переподключением кабеля этого монитора.
        let nameless = canvas.monitors.filter(\.nameless).map(\.slot.rawValue)
        check("холст: у внешних экранов есть имена из паспорта", nameless.isEmpty,
              nameless.isEmpty ? "" : "без имени: \(nameless.joined(separator: ", ")) — macOS не узнала монитор, выньте и снова вставьте его кабель")

        // 2-. Подключения (только чтение реестра устройств): видеовыходы Mac читаются, у каждого подключённого экрана подключение
        // известно, DisplayLink — только при работающем DisplayLink Manager. Печатается, кто как подключён.
        let outputs = await LiveConnectionProbe().nativeOutputs()
        let driver = await LiveConnectionProbe().driverStatus()
        let active = canvas.monitors.filter { $0.presence == .active }
        func linkText(_ link: MonitorLink) -> String {
            switch link {
            case .direct: "напрямую"
            case .displayLink: "через DisplayLink"
            case .otherDriver: "через другой драйвер"
            case .unknown: "неизвестно"
            }
        }
        check("подключения: видеовыходы Mac читаются, у подключённых экранов подключение известно",
              outputs != nil && active.allSatisfy { $0.link != .unknown },
              "видеовыходов с экраном \(outputs?.count ?? -1); " + active.map { "\($0.slot): \(linkText($0.link))" }.joined(separator: ", "))
        check("подключения: DisplayLink — только при запущенном DisplayLink Manager",
              !active.contains { $0.link == .displayLink } || driver.running,
              "DisplayLink Manager: установлен \(driver.installed), запущен \(driver.running), адаптер \(driver.adapterConnected)")

        // 2а. Разрешения (только чтение, каталоги режимов системы): у каждого подключённого экрана есть варианты — без повторов, от большего
        // к меньшему, ровно одно «сейчас» и ровно одно «по умолчанию» (флаг системы). Печатаются числа.
        func modeText(_ option: DisplayModeOption?) -> String {
            guard let option else { return "—" }
            return "\(option.width)×\(option.height)\(option.isHiDPI ? " чёткий" : "")\(option.hz.map { " \(String(format: "%g", $0)) Гц" } ?? "")"
        }
        for monitor in canvas.monitors where monitor.presence == .active {
            let options = await displayAdapter.modeOptions(for: monitor.slot)
            let current = options.filter(\.isCurrent)
            let byDefault = options.filter(\.isDefault)
            // Размеры не растут (у нынешнего нечёткого рядом может стоять чёткий двойник того же размера), ключи без повторов.
            let ordered = Set(options.map(\.id)).count == options.count
                && zip(options, options.dropFirst()).allSatisfy { ($0.width, $0.height) >= ($1.width, $1.height) }
            let matchesScreen = current.first.map { CGSize(width: $0.width, height: $0.height) == monitor.bounds.size } ?? false
            check("разрешения «\(monitor.slot)»: варианты без повторов от большего к меньшему, одно «сейчас» (как на экране) и одно «по умолчанию»",
                  !options.isEmpty && ordered && current.count == 1 && byDefault.count == 1 && matchesScreen,
                  "вариантов \(options.count), чётких \(options.filter(\.isHiDPI).count), сейчас \(modeText(current.first)), по умолчанию \(modeText(byDefault.first))")
        }

        // 2б. Рабочие столы ДО сохранения раскладки (как при первом запуске: набор незнакомый, не подтверждён): окно всё равно видит
        // столы подключённых экранов — на тех же местах, что плитки холста. Только показ; печатаются числа.
        await windowAdapter.setDesksWatched(true)
        let connectedBeforeSave = Set(canvas.monitors.filter { $0.presence == .active }.map(\.slot))
        var firstDesks = await windowAdapter.desks()
        let firstDeadline = Date().addingTimeInterval(10)
        while Date() < firstDeadline, Set(firstDesks.screens.filter { !$0.desktops.isEmpty }.map(\.slot)) != connectedBeforeSave {
            try? await Task.sleep(for: .milliseconds(200))
            firstDesks = await windowAdapter.desks()
        }
        let firstWithDesktops = firstDesks.screens.filter { !$0.desktops.isEmpty }.count
        check("столы до сохранения раскладки (набор незнакомый): у каждого подключённого экрана есть столы",
              Set(firstDesks.screens.filter { !$0.desktops.isEmpty }.map(\.slot)) == connectedBeforeSave,
              "экранов \(connectedBeforeSave.count), со столами \(firstWithDesktops), окон для холста \(firstDesks.windows.count)")
        await windowAdapter.setDesksWatched(false)

        // 3. «Сохранить текущую раскладку» (во временную папку); имя экрана могло прийти позже границ — несколько попыток.
        var saved = await displayAdapter.saveCurrentLayout()
        for _ in 0..<10 where saved.kind == .refused {
            try? await Task.sleep(for: .milliseconds(500))
            saved = await displayAdapter.saveCurrentLayout()
        }
        check("«Сохранить текущую раскладку»", saved.kind == .done, "\(saved.kind), экранов \(saved.count ?? 0)\(saved.message.map { ": " + $0 } ?? "")")

        // 4. Набор снова подтверждён и стоит как сохранено.
        let calm = await wait(25) { displayState.value?.status == .idle && displayState.value?.hasProfile == true }
        check("слой экранов: «всё на месте», раскладка есть", calm, "\(displayState.value.map { "\($0.status)" } ?? "нет состояния")")
        let profiles = await displayAdapter.profiles()
        check("список раскладок: одна, подходит набору", profiles.count == 1 && profiles.first?.isCurrent == true)
        let diff = await displayAdapter.previewDiff()
        check("«Показать, что изменится»: разница пуста", diff?.isEmpty == true, "\(diff?.changes.count ?? -1) правок")
        let apply = await displayAdapter.applyNow()
        check("«Применить сейчас»: менять нечего, запись не понадобилась", apply == .nothingToDo, "\(apply)")

        // 5. Право и окна.
        let state = await permission.probe()
        print("        право «Универсальный доступ»: \(state)")
        if SelfChecks.screenIsLocked() {
            print("        окна не проверены: экран заблокирован, Accessibility не отдаёт окна (проверить нельзя, это не вина программы)")
            windowsSkipped = true
        } else if state == .granted {
            // Слой окон видит право (его собственное состояние, а не «поток отдал первое значение»).
            var trusted = false
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline, !trusted {
                trusted = await windowCoordinator.status().permission
                if !trusted { try? await Task.sleep(for: .milliseconds(200)) }
            }
            check("слой окон отвечает: право видит", trusted)
            var save = await windowAdapter.saveWindows(pinned: true)
            for _ in 0..<10 where save.kind == .refused {
                try? await Task.sleep(for: .milliseconds(500))
                save = await windowAdapter.saveWindows(pinned: true)
            }
            check("«Сохранить окна для этого набора»", save.kind == .done, "\(save.kind), окон \(save.count ?? 0)\(save.message.map { ", \($0)" } ?? "")")
            let dry = await windowAdapter.restoreNow(dryRun: true)
            check("«Применить окна» (сухой прогон): сказала, что сдвинула бы", dry.refusal == nil && dry.dryRun,
                  "сдвинула бы \(dry.planned)\(dry.refusal.map { ", отказ: \($0)" } ?? "")")
            let after = windowState.value
            check("слой окон: записи есть", after?.hasProfile == true, "записей \(after?.counts.saved ?? 0)")
            let counts = after?.counts ?? .zero
            check("слой окон: «видно N из M»", counts.seen > 0 && counts.known >= counts.seen, "видно \(counts.seen) из \(counts.known)")
            // Раскладка и окна одного набора склеиваются в одну строку списка по общему отпечатку набора.
            let infos = await windowAdapter.profileInfo()
            let layoutKey = (await displayAdapter.profiles()).first?.id
            check("профили: окна записаны под тем же ключом, что раскладка набора",
                  infos.count == 1 && infos.first?.setID == layoutKey && infos.first?.pinnedCount == save.count,
                  "окон в списке \(infos.first?.pinnedCount ?? -1), ключи \(infos.first?.setID == layoutKey ? "совпали" : "РАЗОШЛИСЬ")")
            // Расстановки (во временной папке, окна не двигаются): «Запомнить» создало первую; «как новую» — вторая и выбрана; выбор
            // первой и удаление второй — снова одна, выбрана первая.
            let first = infos.first?.arrangements ?? []
            check("расстановки: «Запомнить» создало первую и выбрало её", first.count == 1 && first.first?.isActive == true,
                  "расстановок \(first.count)")
            let added = await windowAdapter.saveNewArrangement(named: "Проверка")
            let two = await windowAdapter.profileInfo().first?.arrangements ?? []
            check("расстановки: «Запомнить как новую» — вторая, выбрана она", added.kind == .done && two.count == 2 && two.last?.isActive == true,
                  "\(added.kind), расстановок \(two.count), окон \(added.count ?? 0)")
            if let firstID = first.first?.id, let secondID = two.last?.id, two.count == 2 {
                let selected = await windowAdapter.selectArrangement(firstID)
                let deleted = await windowAdapter.deleteArrangement(secondID)
                let left = await windowAdapter.profileInfo().first?.arrangements ?? []
                check("расстановки: выбор первой и удаление второй", selected.kind == .done && deleted.kind == .done && left.count == 1 && left.first?.id == firstID && left.first?.isActive == true,
                      "расстановок \(left.count)")
            }
        } else {
            print("        окна не проверены: у процесса нет права (для процесса из оболочки оно часто не наследуется)")
            windowsSkipped = true
        }

        // 6. Рабочие столы — только чтение, Accessibility не нужен (поэтому и при заблокированном экране, и без права). Красное — только
        // если трёх функций чтения нет или ответ не того вида (в том числе не описывает подключённые экраны); окна, отнесённые не к
        // открытому столу, — предупреждение числом. Печатаются только числа.
        let desksProbe = await SelfChecks.desktopsProbe()
        func ms(_ value: Double) -> String { String(format: "%.2f мс", value) }
        check("столы: три функции чтения найдены", desksProbe.functionsFound,
              desksProbe.functionsFound ? "" : "их нет — программа работает по файлу настроек")
        let layoutDetail = desksProbe.exactFailure.map { "отказ: \($0)" } ?? "раскладка за \(ms(desksProbe.layoutMilliseconds))"
        check("столы: ответ системы нужного вида", desksProbe.exactFailure == nil, layoutDetail)
        if desksProbe.exactFailure == nil {
            let everyScreen = desksProbe.screensWithDesktops == desksProbe.activeScreens && desksProbe.screensWithOpenDesktop == desksProbe.activeScreens
            let shared = desksProbe.sharedAcrossScreens ? ", столы общие на все экраны" : ""
            let screensDetail = "экранов \(desksProbe.activeScreens), со столами \(desksProbe.screensWithDesktops), с открытым \(desksProbe.screensWithOpenDesktop), столов \(desksProbe.desktops)\(shared)"
            check("столы: у каждого активного экрана есть столы и открытый", everyScreen, screensDetail)
            let inventory = "опись оконного сервера: \(ms(desksProbe.inventoryMilliseconds)), окон \(desksProbe.inventoryWindows), на экране \(desksProbe.onScreenWindows)"
            print("        \(inventory)")
            let queries = "запросов по одному окну \(desksProbe.windowQueries) за \(ms(desksProbe.windowQueriesMilliseconds))"
            let answers = "на одном столе \(desksProbe.onOneDesktop), на всех \(desksProbe.onAllDesktops), ни на одном (закрыто, но живо) \(desksProbe.onNoDesktop), без ответа \(desksProbe.unanswered)"
            print("        столы окон: \(queries); \(answers)")
            let visible = desksProbe.visibleAnswers
            print("        видимые окна по ответу системы: открытый стол своего экрана \(visible.ownScreenOpen), открытый стол соседнего \(visible.otherScreenOpen), неоткрытый стол \(visible.closed), на всех \(visible.all), без ответа \(visible.missing)")
            if desksProbe.visibilityMisses > 0 {
                print("ВНИМАНИЕ окна на экране отнесены не к открытому столу своего экрана: \(desksProbe.visibilityMisses) (не красный: окна могли сдвинуться во время проверки)")
            } else {
                print("ok      окна на экране отнесены к открытым столам своих экранов")
            }
        }
        let fileOK = desksProbe.fileFailure == nil && desksProbe.fileDesktops > 0
        let fileDetail = desksProbe.fileFailure.map { "отказ: \($0)" }
            ?? "за \(ms(desksProbe.fileMilliseconds)): экранов со столами \(desksProbe.fileScreensWithDesktops), столов \(desksProbe.fileDesktops)"
        check("столы: запасной файл настроек разбирается и находит столы", fileOK, fileDetail)
        // Сквозь мост, как увидит окно программы: окно открыто — слой окон держит столы каждого экрана набора (места владельца).
        await windowAdapter.setDesksWatched(true)
        let connected = canvas.monitors.filter { $0.presence == .active }.map(\.slot)
        func desksReady(_ desks: DesksSnapshot) -> Bool {
            connected.allSatisfy { slot in desks.screen(for: slot).map { !$0.desktops.isEmpty && $0.current != nil } ?? false }
        }
        var desks = await windowAdapter.desks()
        let desksDeadline = Date().addingTimeInterval(10)
        while Date() < desksDeadline, !(desks.source == .exact && desksReady(desks)) {
            try? await Task.sleep(for: .milliseconds(200))
            desks = await windowAdapter.desks()
        }
        let canvasWindows = desks.windows.count
        let openApps = desks.screens.reduce(0) { $0 + $1.currentWindows }
        let throughWindow = desksProbe.exactFailure != nil || (desks.source == .exact && desksReady(desks))
        let withDesktops = desks.screens.filter { !$0.desktops.isEmpty }.count
        check("столы в окне программы: точный источник, у каждого подключённого экрана столы и открытый", throughWindow,
              "экранов \(connected.count), со столами \(withDesktops); окон для холста \(canvasWindows), на открытых столах \(openApps)")
        await windowAdapter.setDesksWatched(false)

        // 6а. Смена разрешения доходит до записи на настоящих каталогах (выбранный вариант → режим системы → план одной транзакцией), запись
        // отказана применителем самопроверки («запрещена»), и запомненная (временная) раскладка возвращается прежней. Экраны не меняются.
        if displayState.value?.status == .idle,
           let target = canvas.monitors.first(where: { $0.presence == .active && !$0.isBuiltIn }) ?? canvas.monitors.first(where: { $0.presence == .active }),
           let option = await displayAdapter.modeOptions(for: target.slot).first(where: { !$0.isCurrent }) {
            let before = await store.current().profiles
            let started = Date()
            let result = await displayAdapter.setMode(option.id, for: target.slot)
            let after = await store.current().profiles
            let refusedWrite = result.kind == .failed && result.message?.contains("запрещена") == true
            check("разрешение «\(target.slot)» \(modeText(option)): дошло до записи, запись отказана, раскладка прежняя",
                  refusedWrite && after.map(\.layouts) == before.map(\.layouts),
                  "\(result.kind), \(String(format: "%.1f", Date().timeIntervalSince(started))) с\(refusedWrite ? "" : ": \(result.message ?? "")")")
            let calmAgain = await wait(25) { displayState.value?.status == .idle }
            check("слой экранов после отказанной смены разрешения снова «всё на месте»", calmAgain,
                  "\(displayState.value.map { "\($0.status)" } ?? "нет состояния")")
        } else {
            print("        смена разрешения не проверена: экраны меняются или выбрать нечего")
        }

        // 7. Проверка записи: какие панели выбраны на настоящем наборе — видно по отказу применителя («запрещена»); пока панелей
        // нужного вида нет, проверка отказывает ещё до записи. Экраны не двигаются в обоих случаях.
        for kind in WriteCheck.allCases {
            let result = await displayAdapter.checkWrite(kind)
            let chosen = result.kind == .failed && result.message?.contains("запрещена") == true
            let refused = result.kind == .refused
            check("проверка записи «\(kind.title)»: панели выбраны или отказ до записи", chosen || refused,
                  chosen ? "панели выбраны, запись отказана самопроверкой" : "\(result.message ?? "\(result.kind)")")
        }

        await MainActor.run { events.stop() }
        await displayCoordinator.stop()
        displayAdapter.stop()
        windowAdapter.stop()
        if failures > 0 {
            print("сквозная проверка: провалов \(failures)")
            return 1
        }
        if windowsSkipped {
            print("сквозная проверка: экраны в порядке, окна пропущены (проверять было нечего)")
            return SelfChecks.skipped
        }
        print("сквозная проверка: всё в порядке")
        return 0
    }
}
