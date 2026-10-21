import CoreGraphics
import Foundation
@testable import MonitorBridge
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Testing

// Разрешение экрана для окна: варианты на карточке экрана и «Поставить» — на настоящих координаторе и хранилище, подставной мир и
// ручные часы. Проверяется то, что видит и нажимает владелец: варианты, итог словами, раскладка набора, холст.

@Suite("Слой экранов для окна: разрешение экрана", .timeLimit(.minutes(1)))
struct DisplayModeAdapterTests {
    private static func mode(_ width: Int, _ height: Int, px: (Int, Int)? = nil, hz: Double = 60) -> ModeSpec {
        ModeSpec(width: width, height: height, pixelWidth: px?.0 ?? width, pixelHeight: px?.1 ?? height, hz: hz)
    }

    /// Часть каталога правой панели (замер 21.10.2026): родная 2560×1600, «по умолчанию» у системы — чёткий 1280×800.
    private static let rightCatalog: [CatalogMode] = [
        CatalogMode(spec: mode(1024, 640)),
        CatalogMode(spec: mode(1280, 800)),
        CatalogMode(spec: mode(1280, 800, px: (2560, 1600)), isDefault: true, isNative: true),
        CatalogMode(spec: mode(1920, 1200)),
        CatalogMode(spec: mode(2560, 1600), isNative: true),
    ]

    private func harness(saved: Bool = true, displays: [ObservedDisplay] = Screens.good()) async -> BridgeHarness {
        let h = BridgeHarness(displays: displays)
        h.world.setCatalog(Self.rightCatalog, for: 10)
        await h.start()
        await h.drive(12)
        if saved {
            let result = await h.call { await h.adapter.saveCurrentLayout() }
            #expect(result.kind == .done, "\(result)")
            await h.drive(8)
        }
        return h
    }

    @Test("Варианты правой: по одному на размер, от большего к меньшему; «сейчас» — 2560×1600, «родное» — «по умолчанию» системы, чёткий 1280×800")
    func optionsForSlot() async {
        let h = await harness()
        let options = await h.adapter.modeOptions(for: "правая")
        #expect(options.map(\.id) == ["2560x1600", "1920x1200", "1280x800", "1024x640"])
        #expect(options.filter(\.isCurrent).map(\.id) == ["2560x1600"])
        #expect(options.filter(\.isDefault).map(\.id) == ["1280x800"])
        #expect(options.first { $0.id == "1280x800" }?.isHiDPI == true, "из двух 1280×800 — чёткий")
        #expect(options.allSatisfy { $0.hz == 60 })
        #expect(options.first == DisplayModeOption(id: "2560x1600", width: 2560, height: 1600, hz: 60, isCurrent: true))
        #expect(await h.adapter.modeOptions(for: "телевизор").isEmpty, "чужого места нет — вариантов нет")
    }

    @Test("Варианты есть и до «Запомнить» (место предложено по имени, как на холсте); экран без режимов у системы — пусто")
    func optionsBeforeSaving() async {
        let h = await harness(saved: false)
        #expect(await h.adapter.modeOptions(for: "правая").count == 4)
        #expect(await h.adapter.modeOptions(for: "левая").map(\.id) == ["2048x1280"], "каталога нет — только то, что стоит сейчас")
    }

    @Test("Призрак (экрана нет): вариантов нет")
    func optionsForGhost() async {
        let h = await harness()
        h.world.set([Screens.builtin(), Screens.left(), Screens.middle()])
        #expect(await h.adapter.modeOptions(for: "правая").isEmpty)
    }

    @Test("«Поставить»: «готово» словами, раскладка набора с новым разрешением, на холсте новый размер, окно видит «применено»")
    func setModeThroughAdapter() async throws {
        let h = await harness()
        let result = await h.call { await h.adapter.setMode("1920x1200", for: "правая") }
        #expect(result.kind == .done, "\(result)")
        #expect(result.message == nil, "соседей не двигали — добавить к «экран: разрешение · запомнено» нечего: \(result.message ?? "—")")
        let canvas = await h.adapter.currentMonitors()
        #expect(canvas.monitor(for: "правая")?.bounds == CGRect(x: 2056, y: -1021, width: 1920, height: 1200))
        let saved = await h.store.current().profiles.first?.layouts.first { $0.slot == "правая" }
        #expect(saved?.mode == Self.mode(1920, 1200))
        await h.drive(1)
        guard case .applied? = h.last?.status else {
            Issue.record("окно должно видеть «применено»: \(h.last as Any)")
            return
        }
        #expect(await h.adapter.modeOptions(for: "правая").filter(\.isCurrent).map(\.id) == ["1920x1200"])
        #expect(await h.adapter.previewDiff()?.isEmpty == true, "«Что изменится» после смены — пусто")
    }

    @Test("То же разрешение — «менять нечего»; раскладка не запомнена или экраны стоят не так — отказ словами, ничего не записано")
    func refusalsInWords() async {
        let same = await harness()
        #expect(await same.call { await same.adapter.setMode("2560x1600", for: "правая") } == .nothingToDo)

        let fresh = await harness(saved: false)
        let unsaved = await fresh.call { await fresh.adapter.setMode("1920x1200", for: "правая") }
        #expect(unsaved.kind == .refused && unsaved.message?.contains("«Запомнить»") == true, "\(unsaved)")

        let h = await harness()
        h.world.set(Screens.swapped())
        await h.reconfigure()
        await h.drive(10)
        let differs = await h.call { await h.adapter.setMode("1920x1200", for: "правая") }
        #expect(differs.kind == .refused && differs.message?.contains("«Вернуть»") == true, "\(differs)")
        #expect(h.world.commits.isEmpty)
    }

    @Test("Пока разрешение меняется, «Запомнить», «Удалить», «Проверка мониторов» и «Вернуть» отказывают словами")
    func otherActionsWaitForModeChange() async throws {
        let h = await harness()
        let change = Task { await h.adapter.setMode("1920x1200", for: "правая") }
        await h.settle()
        #expect(await h.coordinator.isChangingMode)
        #expect(await h.answer { await h.adapter.saveCurrentLayout() } == .refused(DisplayTexts.modeChangeBusy))
        let id = try #require(await h.adapter.profiles().first?.id)
        #expect(await h.answer { await h.adapter.deleteProfile(id) } == .refused(DisplayTexts.modeChangeBusy))
        #expect(await h.answer { await h.adapter.checkWrite(.nudgeRightmost) } == .refused(DisplayTexts.modeChangeBusy))
        #expect(await h.answer { await h.adapter.applyNow() } == .refused(DisplayTexts.modeChangeBusy))
        #expect(await h.finish(change, fallback: .failed("тест не дождался смены")).kind == .done)
        #expect(await h.adapter.profiles().count == 1, "раскладка не удалена")
    }

    @Test("Система отказала на записи: «не поставлено» с причиной (а не «монитор не принял»), положение мониторов прежнее")
    func failureInWords() async {
        let h = await harness()
        let before = await h.store.current().profiles
        h.world.failNextCommits(2)
        let result = await h.call { await h.adapter.setMode("1920x1200", for: "правая") }
        #expect(result.kind == .failed, "\(result)")
        #expect(result.message?.hasPrefix("разрешение 1920×1200 не поставлено: macOS не приняла положение левого монитора") == true, "записи не было — монитор и не спрашивали, без кодов: \(result.message ?? "—")")
        #expect(result.message?.hasSuffix("запомненное положение мониторов осталось прежним") == true, "\(result.message ?? "—")")
        #expect(await h.store.current().profiles.map(\.layouts) == before.map(\.layouts))
    }
}

@Suite("Тексты итога смены разрешения")
struct DisplayModeTextsTests {
    private let wanted = ModeSpec(width: 1920, height: 1200, pixelWidth: 1920, pixelHeight: 1200, hz: 60)
    private let stayed = ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 60)

    @Test("Запись была, а режим остался прежним — «монитор не принял», с тем, что на нём сейчас")
    func rejectedAfterWrite() {
        let report = ModeChangeReport(slot: "правая", to: wanted, outcome: .rejected(stayed: stayed, failure: .overriddenByMacOS), rolledBack: true, wrote: true)
        #expect(DisplayTexts.modeResult(report) == .failed(
            "монитор не принял 1920×1200: macOS вернула своё положение мониторов — на нём 2560×1600, запомненное положение мониторов осталось прежним"))
    }

    @Test("Записи не было («слишком часто») — «не поставлено» с причиной, без слов про монитор")
    func notWritten() {
        let report = ModeChangeReport(slot: "правая", to: wanted, outcome: .rejected(stayed: stayed, failure: .rateLimited), rolledBack: true)
        #expect(DisplayTexts.modeResult(report) == .failed(
            "разрешение 1920×1200 не поставлено: слишком много попыток подряд — PANO сделала паузу — запомненное положение мониторов осталось прежним"))
    }

    @Test("Поставлено с соседями; мониторы встали не так; отказы — словами с названием кнопки")
    func otherOutcomes() {
        let applied = DisplayTexts.modeResult(ModeChangeReport(slot: "ноутбук", to: ModeSpec(width: 1728, height: 1117, pixelWidth: 3456, pixelHeight: 2234, hz: 120), outcome: .applied, moved: ["правая"], wrote: true))
        #expect(applied == .done(count: 2, message: "соседние мониторы переставлены вплотную"))
        let positions = DisplayTexts.modeResult(ModeChangeReport(slot: "правая", to: wanted, outcome: .positionsDiffer, wrote: true))
        #expect(positions.kind == .done && positions.message?.contains("«Вернуть»") == true)
        #expect(DisplayTexts.modeResult(ModeChangeReport(slot: "правая", outcome: .refused(.differs))).message?.contains("«Вернуть»") == true)
        #expect(DisplayTexts.modeResult(ModeChangeReport(slot: "правая", outcome: .refused(.noProfile))).message?.contains("«Запомнить»") == true)
        #expect(DisplayTexts.modeResult(ModeChangeReport(slot: "правая", outcome: .alreadyCurrent)) == .nothingToDo)
        #expect(DisplayTexts.modeResult(ModeChangeReport(slot: "правая", to: wanted, outcome: .applied, wrote: true)) == .done(count: 1))
        #expect(DisplayTexts.modeResult(ModeChangeReport(slot: "правая", outcome: .refused(.invalidLayout("зазор")))).message?.contains("«Запомнить»") == true)
    }

    @Test("Мигнувший другой монитор называется добавкой к удаче, смена не отменяется")
    func appliedWhileOthersMissing() {
        let one = DisplayTexts.modeResult(ModeChangeReport(slot: "правая", to: wanted, outcome: .applied, othersMissing: ["левая"], wrote: true))
        #expect(one == .done(count: 1, message: "монитор «левая» ещё не вернулся — PANO поставит его на место, когда он подключится"))
        let two = DisplayTexts.modeResult(ModeChangeReport(slot: "правая", to: wanted, outcome: .applied, othersMissing: ["левая", "средняя"], wrote: true))
        #expect(two.message == "мониторы «левая», «средняя» ещё не вернулись — PANO поставит их на места, когда они подключатся")
    }

    @Test("Откат: «осталось прежним» — только если файл и мониторы правда вернулись; иначе — что именно не вышло")
    func rollbackClausesAreHonest() {
        let restored = ModeChangeReport(slot: "правая", to: wanted, outcome: .displayLost, rolledBack: true, wrote: true)
        #expect(DisplayTexts.modeResult(restored) == .failed("монитор пропал после смены разрешения и не вернулся — запомненное положение мониторов осталось прежним"))
        let screensNot = ModeChangeReport(
            slot: "правая", to: wanted, outcome: .rejected(stayed: stayed, failure: nil), rolledBack: true, screensRestored: false,
            restoreFailure: .cg(step: "origin:правая", code: 1001), wrote: true)
        #expect(DisplayTexts.modeResult(screensNot) == .failed(
            "монитор не принял 1920×1200 — на нём 2560×1600, запомненное положение прежнее, а мониторы остались как есть: macOS не приняла положение правого монитора; «Вернуть» поставит их на места"))
        let fileNot = ModeChangeReport(slot: "правая", to: wanted, outcome: .rejected(stayed: stayed, failure: nil), rollbackProblem: .conflict, wrote: true)
        #expect(DisplayTexts.modeResult(fileNot).message?.hasSuffix("запомненное положение мониторов вернуть прежним не удалось: положение мониторов только что изменило другое действие — повторите") == true)
        #expect(DisplayTexts.modeResult(fileNot).message?.contains("осталось прежним") == false)
    }

    @Test("Принял и вернул; сон посреди смены — правда: запись могла пройти")
    func revertedAndAsleep() {
        let reverted = ModeChangeReport(slot: "правая", to: wanted, outcome: .revertedAfterAccept(stayed: stayed), rolledBack: true, screensRestored: true, wrote: true)
        #expect(DisplayTexts.modeResult(reverted) == .failed("монитор принял 1920×1200, но через несколько секунд вернул 2560×1600 — запомненное положение мониторов осталось прежним"))
        let asleepAfterWrite = ModeChangeReport(slot: "правая", to: wanted, outcome: .asleep, rolledBack: true, wrote: true)
        #expect(DisplayTexts.modeResult(asleepAfterWrite).message == "мониторы уснули посреди смены — разрешение могло успеть поставиться; запомненное положение мониторов осталось прежним, после пробуждения PANO сверит с ним мониторы")
        let asleepBefore = ModeChangeReport(slot: "правая", to: wanted, outcome: .asleep, rolledBack: true)
        #expect(DisplayTexts.modeResult(asleepBefore).message?.hasPrefix("мониторы уснули до смены — разрешение не поставлено") == true)
    }

    @Test("Отказ системы — без кодов и без внутренних имён шагов; «режима нет» — не отказ системы")
    func noCodes() {
        for failure in [ApplyFailure.cg(step: "mode:правая", code: -2), .cg(step: "origin:#22", code: 1001), .cg(step: "complete", code: 1003)] {
            let text = DisplayTexts.reason(failure)
            #expect(text.range(of: #"\d|mode:|origin:|код"#, options: .regularExpression) == nil, "\(text)")
        }
        #expect(DisplayTexts.reason(.modeUnavailable(slot: "правая", wanted: wanted)) == "у правого монитора нет разрешения 1920×1200")
    }
}
