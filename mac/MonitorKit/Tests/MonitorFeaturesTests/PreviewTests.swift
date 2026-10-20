import Foundation
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// «Что изменится» и «Применить окна»: отказ слоя окон и «сдвигать нечего, но часть окон не нашлась» не выдаются за «Окна уже на
// местах». Мост при отказе отдаёт `planned: 0, refusal: "…"`; а при «сдвигать нечего» с непустыми причинами — тоже `planned: 0`.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("«Что изменится»: отказ слоя окон и «сдвигать нечего, но не нашла» не выдаются за «Окна уже на местах»", .timeLimit(.minutes(1)))
struct PreviewTextTests {
    let refusal = "экраны ещё не подтверждены — подождите несколько секунд"
    let missed = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 1)]

    // MARK: Строки карточки

    @Test("Отказ слоя: в карточке причина жёлтым (внимание), без зелёной галочки и без «Окна уже на местах»")
    func refusalLines() {
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, refusal: refusal))
        #expect(lines.map(\.text) == ["Экраны ещё не подтверждены — подождите несколько секунд"])
        #expect(lines.map(\.tone) == [.attention] && lines.first?.symbol == "exclamationmark.triangle.fill")
        #expect(!lines.contains { $0.tone == .good || $0.text.contains("на местах") || $0.text.contains("сдвигать нечего") })
    }

    @Test("Сдвигать нечего, а окна не нашлись: заголовок «Сдвигать нечего, но 3 окна не нашла» и причины строками ниже, всё внимание")
    func missedLines() {
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: missed))
        #expect(lines.map(\.text) == ["Сдвигать нечего, но 3 окна не нашла", "2 окна: приложение не запущено", "1 окно: другой стол"])
        #expect(lines.allSatisfy { $0.tone == .attention })
        #expect(!lines.contains { $0.text.contains("на местах") }, "это не «на местах»")
    }

    @Test("Сдвигать нечего и причин нет — зелёное «Окна уже на местах — сдвигать нечего»; есть что сдвигать — «Сдвинула бы 9 окон» и причины")
    func calmAndPlannedLines() {
        let calm = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0))
        #expect(calm.map(\.text) == ["Окна уже на местах — сдвигать нечего"] && calm.map(\.tone) == [.good])
        let planned = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: [PartialReason(.otherSpace, 2)]))
        #expect(planned.map(\.text) == ["Сдвинула бы 9 окон", "2 окна: другой стол"])
        #expect(planned.map(\.tone) == [.progress, .attention])
        let zeroCount = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: [PartialReason(.otherSpace, 0)]))
        #expect(zeroCount.map(\.text) == ["Окна уже на местах — сдвигать нечего"], "причина с нулём окон — не причина")
    }

    @Test("Строки пронумерованы по порядку: список в карточке не путает одинаковые тексты")
    func lineIdentifiers() {
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: missed))
        #expect(lines.map(\.id) == [0, 1, 2])
    }

    // MARK: Баннер «Применить окна»

    @Test("Баннер: отказ слоя — его причина; сдвигать нечего, но не нашла — с причинами; на местах — только когда причин нет")
    func applyWindowsMessages() {
        for dryRun in [true, false] {
            let name = dryRun ? "сухой прогон" : "настоящий"
            let refused = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, refusal: refusal))
            #expect(refused == ("Экраны ещё не подтверждены — подождите несколько секунд", .attention), "\(name)")

            let notFound = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, reasons: missed))
            #expect(notFound == ("Сдвигать нечего, но 3 окна не нашла: приложение не запущено (2), другой стол (1)", .attention), "\(name)")

            let single = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, reasons: [PartialReason(.appNotRunning, 2)]))
            #expect(single == ("Сдвигать нечего, но 2 окна не нашла: приложение не запущено", .attention), "\(name): одна причина — число только в начале")

            let calm = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0))
            #expect(calm.tone == .neutral && calm.text.hasPrefix("Окна уже на местах"), "\(name)")
        }
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: missed)) == ("Сдвинула бы 9 окон", .progress))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 9)) == ("Окна возвращены · 9 окон", .good))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 7, reasons: missed)) == ("Вернула 7 окон из 9", .attention))
    }

    @Test("Заголовок и список причин: четыре причины — все названы по порядку, число окон складывается")
    func headlineAndReasonList() {
        let reasons = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 3), PartialReason(.minimizedOrFullscreen, 1), PartialReason(.windowNotFound, 4)]
        #expect(ActionMessages.nothingToMoveHeadline(reasons) == "Сдвигать нечего, но 10 окон не нашла")
        #expect(ActionMessages.nothingToMove(reasons) == "Сдвигать нечего, но 10 окон не нашла: приложение не запущено (2), другой стол (3), свёрнуто или во весь экран (1), окно не найдено, ждём его (4)")
        #expect(ActionMessages.nothingToMoveHeadline([PartialReason(.otherSpace, 1)]) == "Сдвигать нечего, но 1 окно не нашла")
    }

    // MARK: Модель

    @Test("Слой окон отказал в сухом прогоне: карточка получает отказ целиком, а строки — только причину")
    func modelKeepsRefusalInPreview() async throws {
        let rig = ModelRig()
        await rig.start()
        rig.windows.dryRunReport = WindowRestoreReport(dryRun: true, planned: 0, moved: 0, refusal: refusal)
        await rig.model.run(.previewChanges)
        let windows = try #require(rig.model.preview?.windows)
        #expect(windows.refusal == refusal && windows.planned == 0)
        #expect(PreviewPresenter.windowLines(windows).map(\.text) == ["Экраны ещё не подтверждены — подождите несколько секунд"])
        rig.model.stop()
    }

    @Test("«Применить окна»: сдвигать нечего, часть окон не нашлась — сообщение называет причины, а не «Окна уже на местах»")
    func applyWindowsBannerNamesReasons() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0, reasons: missed)
        await rig.model.run(.applyWindows)
        #expect(rig.model.banner?.text == "Сдвигать нечего, но 3 окна не нашла: приложение не запущено (2), другой стол (1)")
        #expect(rig.model.banner?.tone == .attention)
        #expect(rig.model.lastAction?.text == rig.model.banner?.text, "и в меню то же")
        rig.model.stop()
    }
}
