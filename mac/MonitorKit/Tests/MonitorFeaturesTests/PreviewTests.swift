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
    let refusal = "мониторы ещё меняются — повторите через несколько секунд"
    let missed = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 1)]

    // MARK: Строки карточки

    @Test("Отказ слоя: в карточке причина жёлтым (внимание), без зелёной галочки и без «Окна уже на местах»")
    func refusalLines() {
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, refusal: refusal))
        #expect(lines.map(\.text) == ["Мониторы ещё меняются — повторите через несколько секунд"])
        #expect(lines.map(\.tone) == [.attention] && lines.first?.symbol == "exclamationmark.triangle.fill")
        #expect(!lines.contains { $0.tone == .good || $0.text.contains("на местах") || $0.text.contains("сдвигать нечего") })
    }

    @Test("Сдвигать нечего, а окна не нашлись: заголовок «Не нашла 3 окна» и причины строками ниже, всё внимание")
    func missedLines() {
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: missed))
        #expect(lines.map(\.text) == ["Не нашла 3 окна", "2 окна: программа закрыта", "1 окно: на другом столе"])
        #expect(lines.allSatisfy { $0.tone == .attention })
        #expect(!lines.contains { $0.text.contains("на местах") }, "это не «на местах»")
    }

    @Test("Сдвигать нечего и причин нет — зелёное «Окна на местах»; есть что сдвигать — «Сдвину 9 окон» и причины")
    func calmAndPlannedLines() {
        let calm = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0))
        #expect(calm.map(\.text) == ["Окна на местах"] && calm.map(\.tone) == [.good])
        let planned = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: [PartialReason(.otherSpace, 2)]))
        #expect(planned.map(\.text) == ["Сдвину 9 окон", "2 окна: на другом столе"])
        #expect(planned.map(\.tone) == [.progress, .attention])
        let zeroCount = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: [PartialReason(.otherSpace, 0)]))
        #expect(zeroCount.map(\.text) == ["Окна на местах"], "причина с нулём окон — не причина")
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
            #expect(refused == ("Мониторы ещё меняются — повторите через несколько секунд", .attention), "\(name)")

            let notFound = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, reasons: missed))
            #expect(notFound == ("Не нашла 3 окна: программа закрыта (2), на другом столе (1)", .attention), "\(name)")

            let single = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0, reasons: [PartialReason(.appNotRunning, 2)]))
            #expect(single == ("Не нашла 2 окна: программа закрыта", .attention), "\(name): одна причина — число только в начале")

            let calm = ActionMessages.applyWindows(WindowRestoreReport(dryRun: dryRun, planned: 0, moved: 0))
            #expect(calm == ("Окна на местах", .neutral), "\(name)")
        }
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: missed)) == ("Сдвину 9 окон", .progress))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 9)) == ("Вернула 9 окон", .good))
        #expect(ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 9, moved: 7, reasons: missed)) == ("Вернула 7 окон из 9", .attention))
    }

    @Test("Заголовок и список причин: четыре причины — все названы по порядку, число окон складывается")
    func headlineAndReasonList() {
        let reasons = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 3), PartialReason(.minimizedOrFullscreen, 1), PartialReason(.windowNotFound, 4)]
        #expect(ActionMessages.nothingToMoveHeadline(reasons) == "Не нашла 10 окон")
        #expect(ActionMessages.nothingToMove(reasons) == "Не нашла 10 окон: программа закрыта (2), на другом столе (3), свёрнуто или во весь экран (1), не нашла — жду (4)")
        #expect(ActionMessages.nothingToMoveHeadline([PartialReason(.otherSpace, 1)]) == "Не нашла 1 окно")
    }

    // MARK: Окна неоткрытого стола

    @Test("Окна известного неоткрытого стола найдены: «ждут стол 2 на левой», а что делать — по «Возвращать после сна»")
    func waitingForDesktopTexts() {
        let left = PartialReason(.otherSpace, 2, desktop: DesktopRef(number: 2, slot: "левая"))
        #expect(left.text == "2 окна ждут стол 2 на левой")
        #expect(left.text(autoRestore: true) == "2 окна ждут стол 2 на левой: встанут, когда откроете")
        #expect(left.text(autoRestore: false) == "2 окна ждут стол 2 на левой: откройте его и нажмите «Вернуть»",
                "в режиме тени повтор отложенных сухой: само окно не встанет")
        let laptop = PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 3, slot: "ноутбук"))
        #expect(laptop.text(autoRestore: true) == "1 окно ждёт стол 3 на ноутбуке: встанет, когда откроете")
        #expect(PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 2, slot: "левая 2")).text == "1 окно ждёт стол 2 на левой 2")
        #expect(PartialReason(.otherSpace, 5, desktop: DesktopRef(number: 4, slot: "Dell U2723")).text == "5 окон ждут стол 4 на мониторе «Dell U2723»")
        let unknown = PartialReason(.otherSpace, 1)
        #expect(unknown.text == "1 окно: на другом столе" && unknown.text(autoRestore: true) == unknown.text, "стол неизвестен — как раньше")
        #expect(!PartialReason(.appNotRunning, 1, desktop: DesktopRef(number: 2, slot: "левая")).isWaitingForDesktop, "стол — только у «другой стол»")
    }

    @Test("Сдвигать нечего: окна неоткрытого стола не «не нашла» — по столу, без повтора «на другом столе»")
    func nothingToMoveWithDesktops() {
        let desk2 = PartialReason(.otherSpace, 2, desktop: DesktopRef(number: 2, slot: "левая"))
        let desk3 = PartialReason(.otherSpace, 1, desktop: DesktopRef(number: 3, slot: "ноутбук"))
        let notRunning = PartialReason(.appNotRunning, 1)
        #expect(ActionMessages.nothingToMoveHeadline([desk2, notRunning]) == "Не нашла 1 окно")
        #expect(ActionMessages.nothingToMoveHeadline([desk2]) == "Сдвигать нечего")
        #expect(ActionMessages.nothingToMove([desk2, desk3], autoRestore: false)
                == "2 окна ждут стол 2 на левой: откройте его и нажмите «Вернуть»; 1 окно ждёт стол 3 на ноутбуке: откройте его и нажмите «Вернуть»")
        #expect(ActionMessages.nothingToMove([notRunning, desk2], autoRestore: true)
                == "Не нашла 1 окно: программа закрыта; 2 окна ждут стол 2 на левой: встанут, когда откроете")
        let banner = ActionMessages.applyWindows(WindowRestoreReport(dryRun: false, planned: 0, moved: 0, reasons: [desk2]), autoRestore: true)
        #expect(banner == ("2 окна ждут стол 2 на левой: встанут, когда откроете", .attention))
        let lines = PreviewPresenter.windowLines(WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: [notRunning, desk2]), autoRestore: false)
        #expect(lines.map(\.text) == ["Не нашла 1 окно", "1 окно: программа закрыта",
                                       "2 окна ждут стол 2 на левой: откройте его и нажмите «Вернуть»"])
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
        #expect(PreviewPresenter.windowLines(windows).map(\.text) == ["Мониторы ещё меняются — повторите через несколько секунд"])
        rig.model.stop()
    }

    @Test("«Вернуть только окна»: сдвигать нечего, часть окон не нашлась — сообщение называет причины, а не «Окна на местах»")
    func applyWindowsBannerNamesReasons() async {
        let rig = ModelRig()
        await rig.start()
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 0, moved: 0, reasons: missed)
        await rig.model.run(.applyWindows)
        #expect(rig.model.banner?.text == "Не нашла 3 окна: программа закрыта (2), на другом столе (1)")
        #expect(rig.model.banner?.tone == .attention)
        #expect(rig.model.lastAction?.text == rig.model.banner?.text, "и в меню то же")
        rig.model.stop()
    }
}

@Suite("«Что изменится»: второй вход монитора")
struct PreviewHideLineTests {
    @Test("macOS снова показала спрятанный второй вход: строка «TriFold-M — второй вход: спрячу его» со знаком повтора; «насовсем» — без оговорки")
    func hideLine() {
        let change = LayoutDiff.Change(slot: MonitorFixtures.middle, name: "TriFold-M", kind: .hide)
        #expect(change.id == "средняя/hide" && change.text == "TriFold-M — второй вход: спрячу его")
        let lines = PreviewPresenter.layoutLines(LayoutDiff(changes: [change], persistence: .permanent))
        #expect(lines.map(\.text) == ["TriFold-M — второй вход: спрячу его"])
        #expect(lines.first?.symbol == "rectangle.on.rectangle" && lines.first?.tone == .progress)
    }
}
