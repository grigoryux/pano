import Foundation
import MonitorCore
import MonitorDisplays
import MonitorWindows

// Самопроверки слоя экранов. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--dry-run-plan`: что программа сделала бы с сохранённой раскладкой. ТОЛЬКО ЧТЕНИЕ: этот файл не умеет менять
    /// экраны (запись конфигурации разрешена только в MonitorMac/Displays/, за этим следит scripts/lint.sh), печатает
    /// «применено: 0». Код 0 — план построен; 75 — нет сессии пользователя, профиля или подходящего набора.
    public static func dryRunPlan() -> Int32 {
        DisplaysRunLoopBridge.runBlocking { await dryRunReport() }
    }

    static func dryRunReport() async -> Int32 {
        print("сухой прогон: запись запрещена, экраны не меняются")
        let snapshot = await LiveDisplayProbe().snapshot()
        guard !snapshot.displays.isEmpty else {
            print("экранов не видно: нет сессии пользователя?")
            return skipped
        }
        let paths = MonitorPaths.live()
        guard let document = LayoutStore.peek(url: paths.layoutsFile), !document.profiles.isEmpty else {
            print("нет сохранённого профиля: плана нет")
            return skipped
        }
        switch ProfileMatcher.match(snapshot: snapshot, document: document) {
        case .unknown:
            print("ни один профиль не подходит к этому набору экранов")
            return skipped
        case .partial(let partial):
            print("профиль «\(partial.profile.name)» подходит не полностью: нет \(partial.missing.map(\.name).joined(separator: ", ")); ждали бы остальные экраны")
            print("применено: 0")
            return 0
        case .complete(let profile):
            let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
            print("профиль «\(profile.name)»: \(diff.isEmpty ? "разницы нет — применять нечего" : "разница есть")")
            var modes: [UInt32: [ModeSpec]] = [:]
            let catalog = CGModeCatalog()
            for binding in ProfileMatcher.bind(snapshot: snapshot, profile: profile) {
                guard let display = binding.display, !binding.layout.mode.isClose(to: display.mode) else { continue }
                modes[display.runtimeID] = await catalog.modes(for: display.runtimeID)
            }
            switch ApplyPlanner.plan(
                snapshot: snapshot, profile: profile, assignments: document.assignments,
                overrides: document.overrides, availableModes: modes
            ) {
            case .failure(let failure):
                print("план не построен: \(failure)")
            case .success(let plan):
                for step in plan.originSteps where step.from != step.to {
                    print("  сдвинуть \(step.slot?.rawValue ?? "#\(step.runtimeID)"): (\(Int(step.from.x)), \(Int(step.from.y))) → (\(Int(step.to.x)), \(Int(step.to.y)))")
                }
                for step in plan.modeSteps {
                    print("  режим \(step.slot.rawValue): \(step.from.width)x\(step.from.height) → \(step.to.width)x\(step.to.height)\(step.substituted ? " (замена)" : "")")
                }
                if !plan.parkedExtras.isEmpty { print("  переставить лишние экраны: \(plan.parkedExtras.count)") }
                print("запись: \(plan.option == .permanently ? "постоянная" : "только на сеанс"); автоприменение: \(document.autoApply ? "включено" : "выключено (режим тени)")")
            }
            await printWindowsDryRun(snapshot: snapshot, document: document)
            print("применено: 0")
            return 0
        }
    }

    /// Сухой прогон окон для набора экранов, который стоит сейчас: читает живые окна и строит план. ТОЛЬКО ЧТЕНИЕ: перемещателя
    /// здесь нет вовсе (`LiveWindowDryRun`).
    private static func printWindowsDryRun(snapshot: DisplaySnapshot, document: LayoutDocument) async {
        // Как у слоя: второй вход с решением «прятать», который снова виден, в набор не входит, пока его оригинал на рабочем столе.
        let excluded = DuplicateHides.excludedKeys(in: snapshot, decisions: document.duplicates)
        var slots: [SlotID: DisplayGeometry] = [:]
        for resolution in IdentityResolver.resolve(snapshot: snapshot, assignments: document.assignments, overrides: document.overrides)
        where !excluded.contains(resolution.key) {
            guard let slot = resolution.slot, let display = snapshot.active.first(where: { $0.runtimeID == resolution.runtimeID }) else { continue }
            slots[slot] = DisplayGeometry(runtimeID: display.runtimeID, bounds: display.bounds)
        }
        let epoch = DisplayEpoch(
            number: 0, fingerprint: DisplaySetFingerprint.make(for: snapshot.displays, excluding: excluded), isComplete: true, slots: slots)
        switch await LiveWindowDryRun.run(store: WindowsStore(url: MonitorPaths.live().windowsFile), epoch: epoch) {
        case .plan(let plan):
            print("окна: сдвинула бы \(plan.wouldMove) (отложено \(plan.pending.count), пропущено \(plan.skipped.count); чужих и незнакомых окон не трогаю: \(plan.untouchedWindows)); записи в окна нет")
        case .noProfile:
            print("окна: для этого набора экранов окна не записаны")
        case .noPermission:
            print("окна: у процесса нет права «Универсальный доступ» — читать окна нельзя")
        case .newerSchema:
            print("окна: файл окон записан более новой версией программы")
        }
        // Рабочие столы этого набора теми же разметкой и сборкой, что у живого слоя (только чтение, Accessibility не нужен).
        let desks = await LiveWindowDryRun.desks(epoch: epoch)
        let tally = desks.report.tally
        print("столы: источник — \(desks.report.source.spokenName); экранов со столами \(tally.screensWithDesktops) из \(slots.count), столов \(tally.desktops); окна по столам: на открытых \(tally.onOpen), на других \(tally.elsewhere), на всех \(tally.everywhere), стол неизвестен \(tally.unknown)")
    }

    /// `--record-for <секунд>`: короткий прогон ВСЕГО пути записи на настоящих экранах без окна и значка: колбэки системы,
    /// сон и пробуждение, координатор в режиме тени, журнал во ВРЕМЕННОЙ папке. Экраны не меняются: применитель здесь
    /// отказывающий (любая запись — остановка программы). Печатает, что попало в журнал.
    public static func recordDisplays(seconds: Double) -> Int32 {
        DisplaysRunLoopBridge.runBlocking { await recordReport(seconds: seconds) }
    }

    /// Применитель, который запрещает любую запись конфигурации экранов (для проверок).
    private struct DenyingConfigAPI: DisplayConfigAPI {
        func begin() -> (any DisplayConfigTransaction)? {
            fatalError("запись конфигурации экранов запрещена в проверке записи")
        }
    }

    static func recordReport(seconds: Double) async -> Int32 {
        let root = FileManager.default.temporaryDirectory.appending(path: "monitor-record-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = MonitorPaths.temporary(root: root)
        let log = JSONLEventLog(url: paths.eventsFile)
        let probe = LiveDisplayProbe()
        let recorder = DisplayRecorderCore(probe: probe, sink: log, clock: ContinuousClock(), annotator: WindowCountAnnotator.annotate)
        let coordinator = DisplayCoordinator(
            probe: probe, modes: CGModeCatalog(), applier: DisplayLayoutApplier(api: DenyingConfigAPI()),
            store: LayoutStore(url: paths.layoutsFile, sink: log), sink: log, clock: ContinuousClock())
        let source = await MainActor.run {
            DisplayEventSource(receivers: [recorder, coordinator], onStart: {
                await recorder.start()
                await coordinator.start()
            })
        }
        await MainActor.run { source.start() }
        print("запись на \(Int(seconds)) с (экраны не меняются; если за это время переткнуть кабель, события попадут в журнал)")
        try? await Task.sleep(for: .seconds(seconds))
        await MainActor.run { source.stop() }
        await recorder.stop()
        await coordinator.stop()

        let text = (try? String(contentsOf: paths.eventsFile, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        print("в журнале строк: \(lines.count)")
        for line in lines.prefix(14) { print("  " + String(line.prefix(700))) }
        let kinds = Set(lines.compactMap { line -> String? in
            guard let data = line.data(using: .utf8), let event = try? JSONLEventLog.decoder().decode(LogEvent.self, from: data) else { return nil }
            return event.kind
        })
        print("виды событий: \(kinds.sorted().joined(separator: ", "))")
        return (kinds.contains("display.set") && log.failures == 0) ? 0 : 1
    }

    /// `--smoke-displays`: ТОЛЬКО ЧТЕНИЕ — какие экраны видит программа, их ключи, видеоповторы, подключение (напрямую или через
    /// драйвер), предложенные места и отпечаток набора. Код 0 — хотя бы один экран прочитан; 75 — экранов не видно (нет сессии пользователя).
    public static func displays() -> Int32 {
        DisplaysRunLoopBridge.runBlocking { await displaysReport() }
    }

    static func displaysReport() async -> Int32 {
        let snapshot = await LiveDisplayProbe().snapshot()
        guard !snapshot.displays.isEmpty else {
            print("экранов не видно: нет сессии пользователя?")
            return skipped
        }
        let active = snapshot.active
        // Подключение — по видеовыходам Mac (только чтение реестра устройств); у видеоповтора тоже: оно физическое.
        let outputs = await LiveConnectionProbe().nativeOutputs()
        let kinds = DisplayConnections.classify(snapshot.displays, outputs: outputs)
        let proposals = SlotNamer.proposals(for: active, connections: kinds)
        let ordinals = Dictionary(uniqueKeysWithValues: zip(active.map(\.runtimeID), IdentityResolver.resolve(displays: active, assignments: []).map(\.ordinal)))
        print("экранов: \(snapshot.displays.count) (на рабочем столе: \(active.count), видеоповторов: \(snapshot.mirrored.count)), главный: #\(snapshot.mainID.map(String.init) ?? "?"); видеовыходов Mac с экраном: \(outputs.map { String($0.count) } ?? "не прочитаны")")
        for display in snapshot.displays.sorted(by: { $0.runtimeID < $1.runtimeID }) {
            let b = display.bounds
            let m = display.mode
            let name = display.evidence.isBuiltin ? "встроенный" : (display.evidence.name.isEmpty ? "(имя не пришло)" : display.evidence.name)
            let slot = proposals[display.runtimeID].map { " → место «\($0)» (предложение)" } ?? ""
            print(String(
                format: "  #%-3u %-18@ %@ (%d,%d) %dx%d, режим %dx%d (%dx%d px) %@ Гц, номер блока %u%@",
                display.runtimeID, name as NSString, (display.isActive ? "активен " : "неактивен") as NSString,
                Int(b.origin.x), Int(b.origin.y), Int(b.width), Int(b.height),
                m.width, m.height, m.pixelWidth, m.pixelHeight, (m.hz == 0 ? "?" : String(m.hz)) as NSString,
                display.evidence.unit, slot as NSString))
            let link = switch kinds[display.runtimeID] {
            case .direct?: "напрямую"
            case .driver?: "через драйвер"
            case .unknown?: "неизвестно"
            case nil: "не оценивается (выключен)"
            }
            let mirror = display.mirrorOf.map { " · видеоповтор #\($0): на рабочем столе его нет" } ?? ""
            print("        ключ: \(display.key)#\(ordinals[display.runtimeID] ?? 0) · подключение: \(link)\(mirror)")
        }
        let fingerprint = DisplaySetFingerprint.make(for: snapshot.displays)
        print("набор активных экранов: токенов \(DisplaySetFingerprint.tokens(for: snapshot.displays).count), отпечаток \(DisplaySetFingerprint.short(fingerprint))")

        // Сохранённые профили и решения о вторых входах — только чтение файла (битый файл здесь НЕ откладывается: это не проверка записи).
        let paths = MonitorPaths.live()
        let stored = LayoutStore.peek(url: paths.layoutsFile)
        // Второй вход монитора: строгое подозрение (одно имя, производитель и модель, ровно двое, напрямую и через драйвер) и решение
        // владельца, если оно есть.
        let suspects = DuplicateSuspicion.suspects(in: snapshot, connections: kinds, decisions: stored?.duplicates ?? [])
        if suspects.isEmpty { print("вторых входов нет") }
        for suspect in suspects {
            let decision = switch suspect.decision?.hide {
            case true?: "владелец решил прятать — PANO спрячет его сама"
            case false?: "владелец решил: это другой монитор"
            case nil: "решения владельца нет («Спрятать» или «Это другой монитор»)"
            }
            print("второй вход: #\(suspect.duplicate.runtimeID) «\(suspect.duplicate.evidence.name)» через драйвер — тот же монитор, что #\(suspect.original.runtimeID) напрямую; \(decision)")
        }
        for decision in stored?.duplicates ?? [] where decision.hide && DuplicateHides.isHidden(decision, in: snapshot) {
            print("второй вход «\(decision.original.name)» спрятан: видеоповтор оригинала")
        }
        if let document = stored {
            print("профилей на диске: \(document.profiles.count), автоприменение: \(document.autoApply ? "включено" : "выключено")")
            switch ProfileMatcher.match(snapshot: snapshot, document: document) {
            case .complete(let profile):
                let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
                print("подходит профиль «\(profile.name)»: разница \(diff.isEmpty ? "пуста" : "есть (\(diff.entries.count) экр., нет на месте: \(diff.missing.count))")")
            case .partial(let partial):
                print("профиль «\(partial.profile.name)» подходит не полностью: нет \(partial.missing.map(\.name).joined(separator: ", "))")
            case .unknown:
                print("ни один профиль не подходит к этому набору")
            }
        } else {
            print("профилей на диске: нет (или файл не читается)")
        }
        return 0
    }
}
