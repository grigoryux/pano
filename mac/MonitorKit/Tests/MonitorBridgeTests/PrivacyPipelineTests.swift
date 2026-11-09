import CoreGraphics
import Foundation
import MonitorCore
import MonitorFeatures
import MonitorWindows
import Testing
@testable import MonitorBridge

// ═══════════════════════════════════════════════════════════════════════════════
// Приватность. Идентификатор пакета приложения нужен только значкам в окне программы и живёт в памяти; в журнал, в файлы раскладок и
// в тексты для окна он не попадает, как и заголовки окон и ключи рабочих столов (ключ стола нужен окну только для выбора стола). Здесь день владельца целиком — настоящие слои на подставной системе, —
// и всё, что слои за него записали или показали: строки журнала (в том виде, в каком они лягут в `events.jsonl`) и фразы, которыми
// их читает окно, файлы данных, состояния и итоги действий для окна. Ни идентификаторов подставных приложений, ни заголовков их окон
// там быть не должно.
//
// Файл окон `windows.json` не проверяется: записи окон хранят в нём идентификатор пакета и заголовок с самого начала (это файл самого
// слоя, по ним окно опознаётся при возврате), а выученные минимальные размеры лежат по идентификатору.
// ═══════════════════════════════════════════════════════════════════════════════

/// Что не должно утекать из слоёв: идентификаторы пакетов подставных приложений дня и заголовки их окон.
enum PrivacySecrets {
    static let mailer = "com.secret.mailer"
    static let chatter = "com.secret.chatter"
    static let player = "com.secret.player"
    /// Заметки — приложение стенда по умолчанию, окна которого «Заметка 1» … «Заметка N»; ключи столов стенда — «desk-uuid-…».
    static let all = [PipelineDesktop.app, mailer, chatter, player, "com.secret", "desk-uuid"] + PipelineDesktop.Desk.all
        + (1...9).map { "Заметка \($0)" }

    /// Какие из тайн встретились в тексте.
    static func found(in text: String) -> [String] {
        all.filter { text.contains($0) }
    }
}

@Suite("Приватность: идентификаторы пакетов и заголовки окон не попадают в журнал, файлы раскладок и тексты", .timeLimit(.minutes(1)))
struct PrivacyPipelineTests {
    /// Всё, что слои записали и показали за время теста.
    private struct Evidence {
        var events: [LogEvent]
        var files: [(name: String, text: String)]
        var texts: [String]
    }

    /// Что из тайн нашлось и где. Пусто — утечек нет.
    private func findLeaks(_ evidence: Evidence) throws -> [String] {
        var leaks: [String] = []
        let encoder = JSONLEventLog.encoder()
        for event in evidence.events {
            let line = String(decoding: try encoder.encode(event), as: UTF8.self)
            leaks += PrivacySecrets.found(in: line).map { "журнал, \(event.kind): \($0)" }
        }
        for file in evidence.files { leaks += PrivacySecrets.found(in: file.text).map { "файл \(file.name): \($0)" } }
        for text in evidence.texts { leaks += PrivacySecrets.found(in: text).map { "текст для окна: \($0)" } }
        return leaks
    }

    /// Файлы данных стенда, кроме файла окон и всего, что к нему относится (копия, отложенный битый файл, временный файл записи
    /// `.windows.json.tmp-…`): раскладки и всё остальное, что слои положили рядом.
    private func dataFiles(in dir: TempDir) throws -> [(name: String, text: String)] {
        try FileManager.default.contentsOfDirectory(at: dir.url, includingPropertiesForKeys: nil)
            .filter { !$0.lastPathComponent.contains("windows.json") }
            .map { ($0.lastPathComponent, String(decoding: try Data(contentsOf: $0), as: UTF8.self)) }
    }

    @Test("Проверка не вхолостую: подложенное в журнал, файл и текст находится, чистое — нет")
    func theProbeFindsWhatItShouldAndNothingElse() throws {
        let dir = TempDir()
        try Data("{\"app\":\"\(PrivacySecrets.chatter)\"}".utf8).write(to: dir.file("layouts.json"))
        try Data("{\"windows\":3}".utf8).write(to: dir.file("settings.json"))
        try Data("{\"app\":\"\(PrivacySecrets.mailer)\"}".utf8).write(to: dir.file("windows.json"))  // файл окон в проверку не входит
        let leaky = Evidence(
            events: [
                LogEvent("window.capture", ["app": .string(PrivacySecrets.mailer)]),
                LogEvent("window.save", ["title": .string("Заметка 3")]),
                LogEvent("window.restore", ["moved": .int(3)]),
            ],
            files: try dataFiles(in: dir),
            texts: ["вернула 3 окна", "приложение \(PrivacySecrets.player)"])
        let leaks = try findLeaks(leaky)
        #expect(leaks.contains("журнал, window.capture: \(PrivacySecrets.mailer)"), "\(leaks)")
        #expect(leaks.contains("журнал, window.save: Заметка 3"), "\(leaks)")
        #expect(!leaks.contains { $0.contains("window.restore") }, "событие с одними числами чисто: \(leaks)")
        #expect(leaks.contains("файл layouts.json: \(PrivacySecrets.chatter)"), "\(leaks)")
        #expect(!leaks.contains { $0.contains("settings.json") || $0.contains("windows.json") }, "\(leaks)")
        #expect(leaks.contains("текст для окна: \(PrivacySecrets.player)"), "\(leaks)")
        #expect(!leaks.contains { $0.contains("вернула") }, "\(leaks)")
    }

    @Test("День владельца: сохранённая расстановка, несколько приложений, режим тени, переподключение, возврат, отмена, правки профиля — идентификаторов и заголовков нигде нет")
    func bundleIDsAndTitlesStayOutOfTheJournalFilesAndTexts() async throws {
        let p = Pipeline()
        var texts: [String] = []
        var missing: [MissingWindow] = []
        func shown(_ value: some Any) { texts.append(String(describing: value)) }
        /// Итог возврата: что окно покажет словами — числа, причины, отказ и строки «Не вернула N окон» (причина словами). Идентификаторы
        /// пакетов невернувшихся окон живут в памяти только для значка и имени программы — их собираем отдельно и сверяем с журналом.
        func shownReport(_ report: WindowRestoreReport) {
            var words = report
            words.missing = []
            shown(words)
            texts += MissingWindowsPresenter.rows(report.missing, autoRestore: false).map(\.reason)
            texts += [MissingWindowsPresenter.title(report.missing)].compactMap { $0 }
            missing += report.missing
        }

        try await p.prepareSavedDay()  // раскладка сохранена, три окна заметок закреплены
        await p.windowAdapter.setDesksWatched(true)  // окно программы открыто: столы, приложения по столам и окна для холста считаются весь день
        // В день вошли ещё два приложения (на левой и правой панелях), а у третьего окно на другом столе средней панели.
        p.desktop.add(PipelineDesktop.window(4, CGRect(x: -2048 + 700, y: -1280 + 700, width: 600, height: 500), bundleID: PrivacySecrets.mailer, pid: 601))
        p.desktop.add(PipelineDesktop.window(5, CGRect(x: 2056 + 1200, y: -1421 + 900, width: 600, height: 500), bundleID: PrivacySecrets.chatter, pid: 602))
        p.desktop.setCGOnly([
            CGOnlyWindow(number: 900, pid: 603, bundleID: PrivacySecrets.player, bounds: CGRect(x: 600, y: -900, width: 800, height: 600), classification: .otherSpace),
        ])
        await p.drive(40)  // условия снимка открылись: новые окна попадают в «последнее хорошее»
        let pinned = await p.call { await p.windowAdapter.saveWindows(pinned: true) }  // пять окон закреплены
        shown(pinned)
        #expect(pinned == .done(count: 5), "\(pinned)")

        // macOS сбила расстановку и сгребла окна; автовосстановление выключено — слои только пишут, что сделали бы.
        await p.scramble()
        p.desktop.setFrame(4, CGRect(x: 140, y: 150, width: 600, height: 500))
        p.desktop.setFrame(5, CGRect(x: 170, y: 180, width: 600, height: 500))
        await p.drive(15)
        // Чат закрыт: запись остаётся, окна нет — отложенная запись; пробный прогон показывает, что сдвинуто бы.
        p.desktop.remove(5)
        let dry = await p.call { await p.windowAdapter.restoreNow(dryRun: true) }
        shownReport(dry)
        // «Применить сейчас» вернуло экраны; «Применить окна» возвращает окна; «Отменить» берёт их назад.
        let screens = await p.call { await p.displayAdapter.applyNow() }
        shown(screens)
        await p.drive(6)
        let restored = await p.call { await p.windowAdapter.restoreNow(dryRun: false) }
        shownReport(restored)
        await p.drive(5)  // проверка после возврата
        let undone = await p.call { await p.windowAdapter.undo() }
        shown(undone)
        // Чат запущен снова, система засыпала и проснулась, стол сменился: повтор отложенных, заморозка снимков.
        p.desktop.add(PipelineDesktop.window(5, CGRect(x: 170, y: 180, width: 600, height: 500), bundleID: PrivacySecrets.chatter, pid: 602))
        p.send(.appLaunched(bundleID: PrivacySecrets.chatter))
        await p.drive(3)
        p.send(.willSleep)
        await p.drive(1)
        p.send(.wake)
        p.desktop.openDesktop(PipelineDesktop.Desk.middle2, onDisplay: 4)  // владелец открыл второй стол средней панели
        p.send(.activeSpaceChanged)
        await p.drive(5)
        // Автовосстановление включено, экраны сбиты снова: слой окон возвращает сам.
        await p.displayAdapter.setAutoApply(true)
        await p.scramble()
        await p.drive(15)
        // Окно читает данные для значков и призраков, владелец правит и убирает профиль.
        _ = await p.windowAdapter.desks()
        let ghosts = await p.windowAdapter.ghosts()
        let first = try #require(ghosts.first)
        let moved = await p.call { await p.windowAdapter.moveGhost(first.id, to: GhostPlacement(slot: first.slot, fraction: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3))) }
        shown(moved)
        let setID = try #require(await p.windowAdapter.profileInfo().first?.setID)
        let deleted = await p.call { await p.windowAdapter.deleteWindows(setID: setID) }
        shown(deleted)
        // Файл окон перестал записываться (диск, права): слой пишет в журнал короткую метку ошибки, а не описание ошибки, в котором
        // могли бы оказаться ключи документа, то есть идентификаторы приложений.
        let windowsFile = p.dir.file("windows.json")
        try FileManager.default.removeItem(at: windowsFile)
        try FileManager.default.createDirectory(at: windowsFile, withIntermediateDirectories: false)
        let blocked = await p.call { await p.windowAdapter.saveWindows(pinned: true) }
        shown(blocked)
        texts += p.shownStates

        // День действительно прошёл по окнам: основные виды записей журнала на месте (иначе проверка бы ничего не проверяла).
        let kinds = Set(p.log.events.map(\.kind))
        for expected in ["window.epoch", "window.freeze", "window.mode", "window.capture", "window.save", "window.shadow", "window.restore", "window.undo", "window.placement_moved", "window.profile_deleted", "window.store_error", "window.desktops"] {
            #expect(kinds.contains(expected), "день не породил \(expected): \(kinds.sorted())")
        }
        let desks = await p.windowAdapter.desks()
        #expect(desks.source == .exact && !desks.windows.isEmpty, "столы в этот день действительно считались: \(desks.source), окон \(desks.windows.count)")
        let files = try dataFiles(in: p.dir)
        #expect(files.contains { $0.name == "layouts.json" }, "файл раскладок проверен: \(files.map(\.name))")

        let leaks = try findLeaks(Evidence(events: p.log.events, files: files, texts: texts))
        #expect(leaks.isEmpty, "утекло: \(leaks)")
        // Невернувшиеся окна дошли до окна программы с идентификатором (закрытый чат) — для значка, — но ни в журнал, ни в тексты.
        #expect(missing.contains { $0.bundleID == PrivacySecrets.chatter }, "проверка не вхолостую: закрытый чат — в списке «Не вернула»: \(missing)")
        let encoder = JSONLEventLog.encoder()
        let journal = try p.log.events.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
        for bundleID in Set(missing.map(\.bundleID)) {
            #expect(!journal.contains(bundleID), "идентификатор невернувшегося окна в журнале: \(bundleID)")
        }
    }

    @Test("Второй вход: «Это другой монитор», «Спрятать», «Показать» и прятанье по «Вернуть» — в журнале только метки и числа, без имён мониторов")
    func duplicateEventsCarryLabelsOnly() async throws {
        let p = Pipeline(
            displays: Screens.newTriple(), connections: FakeConnectionProbe(outputs: Screens.newTripleOutputs),
            desks: PipelineDesktop.newTripleScreens)
        await p.start()
        await p.drive(14)
        let other = await p.call { await p.displayAdapter.notDuplicate("средняя 2") }
        let hidden = await p.call { await p.displayAdapter.hideDuplicate("средняя 2") }
        let saved = await p.call { await p.displayAdapter.saveCurrentLayout() }
        let shown = await p.call { await p.displayAdapter.showDuplicate("средняя") }
        let again = await p.call { await p.displayAdapter.hideDuplicate("средняя 2") }
        #expect([other, hidden, saved, shown, again].allSatisfy { $0.isSuccess }, "\([other, hidden, saved, shown, again])")
        // macOS снова показала второй вход, «Вернуть» прячет его сама.
        p.world.set(Screens.newTriple())
        await p.displayCoordinator.ingest(.reconfigure(flags: (1 << 4) | (1 << 8), displayID: 5))
        await p.drive(8)
        let restored = await p.call { await p.displayAdapter.applyNow() }
        #expect(restored.kind == .done, "\(restored)")

        let watched: Set<String> = ["display.hide", "display.duplicate", "apply.start", "apply.shadow", "coordinator.verified"]
        let events = p.log.events.filter { watched.contains($0.kind) }
        #expect(Set(events.map(\.kind)).isSuperset(of: ["display.hide", "display.duplicate", "apply.start", "coordinator.verified"]))
        let encoder = JSONLEventLog.encoder()
        for event in events {
            let line = String(decoding: try encoder.encode(event), as: UTF8.self)
            #expect(!line.contains("TriFold") && !line.contains("Built-in"), "имя монитора в журнале: \(line)")
            #expect(PrivacySecrets.found(in: line).isEmpty, "\(line)")
        }
        let decisions = p.log.events.filter { $0.kind == "display.duplicate" }.compactMap { $0.fields["decision"] }
        #expect(decisions == [.string("other"), .string("hide"), .string("other"), .string("hide")])
    }
}
