import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Testing
@testable import MonitorBridge

@Suite("Перевод значений слоя экранов для окна")
struct DisplayMappingTests {
    private let now = Date(timeIntervalSince1970: 100)
    private let since = Date(timeIntervalSince1970: 50)

    /// Документ с раскладкой, снятой с заданного набора (через настоящее хранилище во временной папке).
    private func document(_ displays: [ObservedDisplay] = Screens.good(), name: String = "Дом") async throws -> LayoutDocument {
        let dir = TempDir()
        let store = LayoutStore(url: dir.file("layouts.json"), now: { Date(timeIntervalSince1970: 1_760_000_000) })
        try await store.saveCurrent(name: name, snapshot: Screens.snapshot(displays))
        return await store.current()
    }

    // MARK: Состояния

    @Test("«Уже верно» и сон — для окна просто покой; «тень» — «стоят не так, сдвинула бы N»; «применено» несёт момент")
    func calmStates() {
        func map(_ status: DisplayLayerStatus) -> DisplayStatus {
            DisplayMapping.status(status, previous: nil, now: now, lastApplyChanged: 0)
        }
        #expect(map(.alreadyCorrect) == .idle)
        #expect(map(.shadow(wouldChange: 2)) == .differs(changes: 2))
        #expect(map(.suspended) == .idle)
        #expect(map(.idle) == .idle)
        #expect(map(.applied(changed: 2)) == .applied(at: now))
        #expect(map(.noProfile) == .noProfile)
    }

    @Test("Ожидание экранов: «3 из 4» с моментом начала; когда все на месте, это «экраны меняются», а не «ждём 4 из 4»")
    func assemblingStates() {
        #expect(DisplayMapping.status(.assembling(have: 3, want: 4, since: since), previous: nil, now: now, lastApplyChanged: 0)
            == .assembling(have: 3, want: 4, since: since))
        #expect(DisplayMapping.status(.assembling(have: 4, want: 4, since: since), previous: nil, now: now, lastApplyChanged: 0)
            == .settling(since: since))
    }

    @Test("«Экраны меняются»: момент начала запоминается и не сдвигается от повторных сообщений слоя")
    func settlingKeepsStart() {
        let first = DisplayMapping.status(.settling, previous: nil, now: now, lastApplyChanged: 0)
        #expect(first == .settling(since: now))
        let later = DisplayMapping.status(.settling, previous: first, now: now.addingTimeInterval(5), lastApplyChanged: 0)
        #expect(later == .settling(since: now))
    }

    @Test("Не дождались экрана: окну это «набор неполный», а не вечное «ждём N с» — иначе «Сохранить» было бы недоступно")
    func partialIsIncomplete() {
        let waiting = DisplayMapping.status(.assembling(have: 3, want: 4, since: since), previous: nil, now: now, lastApplyChanged: 0)
        #expect(DisplayMapping.status(.partial(have: 3, want: 4), previous: waiting, now: now, lastApplyChanged: 0)
            == .incomplete(have: 3, want: 4))
        #expect(DisplayMapping.status(.partial(have: 3, want: 4), previous: nil, now: now, lastApplyChanged: 0)
            == .incomplete(have: 3, want: 4))
    }

    @Test("Запись раскладки: сколько экранов сдвигается; запись одной транзакцией, поэтому «0 из N»")
    func applyingProgress() {
        #expect(DisplayMapping.status(.applying, previous: nil, now: now, lastApplyChanged: 2) == .applying(done: 0, total: 2))
        #expect(DisplayMapping.status(.applying, previous: nil, now: now, lastApplyChanged: 0) == .applying(done: 0, total: 1))
    }

    @Test("Отказ применения — словами, «мониторы», без кодов и номеров: macOS вернула своё, превышен предел, система отказала, нет разрешения")
    func failureReasons() {
        func reason(_ failure: ApplyFailure) -> DisplayStatus {
            DisplayMapping.status(.failed(failure), previous: nil, now: now, lastApplyChanged: 0)
        }
        #expect(reason(.overriddenByMacOS) == .degraded(reason: "macOS вернула своё положение мониторов"))
        #expect(reason(.rateLimited) == .degraded(reason: "слишком много попыток подряд — PANO сделала паузу"))
        // Отказ системы — словами, без кодов CoreGraphics (они в журнале): что именно macOS не приняла.
        #expect(reason(.cg(step: "origin", code: 1001)) == .degraded(reason: "macOS не приняла новое положение мониторов"))
        #expect(reason(.cg(step: "origin:левая", code: 1001)) == .degraded(reason: "macOS не приняла положение левого монитора"))
        #expect(reason(.cg(step: "origin:#22", code: 1001)) == .degraded(reason: "macOS не приняла положение монитора"), "номер системы человеку ничего не скажет")
        #expect(reason(.cg(step: "mode:правая", code: 1000)) == .degraded(reason: "macOS не приняла разрешение правого монитора"))
        #expect(reason(.cg(step: "begin", code: -1)) == .degraded(reason: "macOS не дала переставить мониторы"))
        let mode = ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 60)
        #expect(reason(.modeUnavailable(slot: "правая", wanted: mode)) == .degraded(reason: "у правого монитора нет разрешения 2560×1600"))
        #expect(reason(.planInvalid("экраны #22 и #23 перекрываются")) == .degraded(
            reason: "в запомненном положении мониторы накладываются или стоят с зазором — нажмите «Запомнить» заново"), "без номеров и координат")
    }

    @Test("Строки, которые слой кладёт в отказ сам, — словами окна: без «координатора», «профиля», «экранов»; незнакомая — как есть")
    func layerPhrases() {
        #expect(DisplayTexts.reason(.precondition("координатор остановлен")) == "PANO не следит за мониторами — перезапустите её")
        #expect(DisplayTexts.reason(.precondition("идёт проверка записи")) == "идёт проверка мониторов — подождите, пока она закончится")
        #expect(DisplayTexts.reason(.mismatch("нет профиля")) == "положение мониторов не запомнено")
        #expect(DisplayTexts.reason(.precondition("ни одного экрана профиля нет на месте")) == "ни одного монитора этого набора нет на месте")
        #expect(DisplayTexts.reason(.precondition("нет экранов: правая")) == "не подключены: правая")
        #expect(DisplayTexts.reason(.precondition("нет экранов «левая» и «средняя» среди активных")) == "не подключены мониторы «левая» и «средняя»")
        #expect(DisplayTexts.reason(.precondition("нет экрана «правая» среди активных")) == "не подключён монитор «правая»")
        #expect(DisplayTexts.reason(.mismatch("после возврата положения не такие, как были")) == "мониторы встали не так, как были")
        #expect(DisplayTexts.reason(.mismatch("не дождалась ответа")) == "не дождалась ответа")
    }

    @Test("Итог «Вернуть только мониторы»: поставлены — число мониторов; уже на местах — «менять нечего»; не запомнено и неполный набор — отказ")
    func applyResults() {
        #expect(DisplayTexts.applyResult(.applied(changed: 2)) == .done(count: 2, message: "Мониторы поставлены на места · 2 монитора"))
        #expect(DisplayTexts.applyResult(.alreadyCorrect) == .nothingToDo)
        #expect(DisplayTexts.applyResult(.noProfile) == .refused("Положение мониторов не запомнено"))
        #expect(DisplayTexts.applyResult(.partial(have: 3, want: 4)) == .refused("Набор неполный: подключено 3 из 4 мониторов"))
        #expect(DisplayTexts.applyResult(.failed(.overriddenByMacOS)) == .failed("macOS вернула своё положение мониторов"))
        #expect(DisplayTexts.applyResult(.applied(changed: 5)).message == "Мониторы поставлены на места · 5 мониторов")
        #expect(DisplayTexts.applyResult(.applied(changed: 1)).message == "Мониторы поставлены на места · 1 монитор")
        #expect(DisplayTexts.applyResult(.suspended) == .failed("мониторы уснули — повторите"))
    }

    @Test("Итог проверки мониторов: каждый исход — своими словами, без «не сработало»; не вернулись — два предложения без кодов и «сеанса»")
    func writeCheckResults() {
        func report(_ outcome: WriteCheckReport.Outcome, changed: Bool = false) -> WriteCheckReport {
            WriteCheckReport(kind: .swap("левая", "средняя"), outcome: outcome, runtimeIDsChanged: changed, elapsedMs: 25_000)
        }
        let works = DisplayTexts.writeCheckResult(report(.works))
        #expect(works.kind == .done && works.message == "Мониторы держат положение: сдвинулись, продержались и вернулись на места.")
        #expect(DisplayTexts.writeCheckResult(report(.works, changed: true)).message?.hasSuffix("Монитор при этом переподключался.") == true)
        #expect(DisplayTexts.writeCheckResult(report(.overriddenBySystem)).message?.contains("не держится") == true)
        #expect(DisplayTexts.writeCheckResult(report(.notApplied("положения не совпали"))) == .failed("macOS приняла новое положение, но мониторы не сдвинулись"))
        #expect(DisplayTexts.writeCheckResult(report(.notApplied("панель пересоздана: номера экранов сменились"), changed: true))
            == .failed("монитор переподключился посреди проверки — положение не проверить, повторите"), "подробность слоя — в журнале")
        let revert = DisplayTexts.writeCheckResult(report(.revertFailed(.cg(step: "mode:правая", code: 1000))))
        #expect(revert == .failed(
            "мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова"))
        for text in [revert.message ?? ""] {
            #expect(!text.contains("код") && !text.contains("сеанс") && !text.contains("("), "\(text)")
        }
    }

    // MARK: Холст

    @Test("Полный набор: четыре монитора на местах, имя правой без хвоста из пробелов, встроенный — «Экран ноутбука», призраков нет")
    func canvasFullSet() async throws {
        let canvas = DisplayMapping.canvas(snapshot: Screens.snapshot(Screens.good()), document: try await document(), waitingSince: nil)
        #expect(canvas.monitors.count == 4)
        #expect(canvas.monitors.allSatisfy { $0.presence == .active })
        #expect(Set(canvas.monitors.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"])
        #expect(canvas.monitor(for: "правая")?.name == "TriFold-R")
        #expect(canvas.monitor(for: "ноутбук")?.name == "Экран ноутбука")
        #expect(canvas.monitor(for: "ноутбук")?.isBuiltIn == true)
        #expect(canvas.monitor(for: "левая")?.bounds == CGRect(x: -2048, y: -1280, width: 2048, height: 1280))
        #expect(canvas.ghosts.isEmpty && canvas.connectedCount == 4)
    }

    @Test("Правая панель не подключена: пунктирный «призрак» на сохранённом месте, с ожиданием")
    func canvasMissingPanel() async throws {
        let waiting = Date(timeIntervalSince1970: 7)
        let snapshot = Screens.snapshot([Screens.builtin(), Screens.left(), Screens.middle()])
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: waiting)
        let ghost = try #require(canvas.monitor(for: "правая"))
        #expect(ghost.presence == .ghost(waitingSince: waiting))
        #expect(ghost.bounds == CGRect(x: 2056, y: -1421, width: 2560, height: 1600))
        #expect(ghost.name == "TriFold-R")
        #expect(canvas.connectedCount == 3)
    }

    @Test("Ждать нечего: призрак без «ждём» (пунктир без отсчёта)")
    func canvasGhostWithoutWaiting() async throws {
        let snapshot = Screens.snapshot([Screens.builtin(), Screens.left(), Screens.middle()])
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        #expect(canvas.monitor(for: "правая")?.presence == .ghost(waitingSince: nil))
    }

    @Test("Крышка закрыта: встроенный экран — «выключен» на сохранённом месте; второго, пунктирного, нет")
    func canvasClosedLid() async throws {
        let snapshot = Screens.snapshot([Screens.builtin(active: false), Screens.left(), Screens.middle(), Screens.right()], main: 4)
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        let laptop = canvas.monitors.filter { $0.slot == "ноутбук" }
        #expect(laptop.count == 1)
        #expect(laptop.first?.presence == .inactive)
        #expect(laptop.first?.bounds == CGRect(x: 0, y: 0, width: 2056, height: 1329))
        #expect(canvas.connectedCount == 4, "выключенный экран всё ещё «подключён»")
    }

    @Test("Все мониторы уснули: два одинаковых и два входа одного — каждый на своём месте, место никому не достаётся дважды")
    func canvasAllAsleep() async throws {
        func asleep(_ displays: [ObservedDisplay]) -> [ObservedDisplay] {
            displays.map { display in
                var copy = display
                copy.isActive = false
                return copy
            }
        }
        func dell(id: UInt32, x: CGFloat) -> ObservedDisplay {
            ObservedDisplay(
                runtimeID: id,
                evidence: DisplayEvidence(name: "DELL U2723QE", vendor: 0x10AC, model: 0x42A1, serial: 0, unit: id, isBuiltin: false),
                isActive: true, bounds: CGRect(x: x, y: -1440, width: 2560, height: 1440), mode: Screens.panelMode(2560, 1440))
        }
        let twins = [Screens.builtin(), dell(id: 2, x: -1280), dell(id: 3, x: 1280)]
        let two = DisplayMapping.canvas(snapshot: Screens.snapshot(asleep(twins)), document: try await document(twins), waitingSince: nil)
        #expect(two.monitors.map(\.slot).sorted() == ["DELL U2723QE", "DELL U2723QE 2", "ноутбук"], "\(two.monitors.map(\.slot))")
        #expect(two.monitors.allSatisfy { $0.presence == .inactive } && Set(two.monitors.map(\.bounds.minX)).count == 3)

        // Место «средняя» записано за обоими входами одного монитора (прямой, серийный 0, и через DisplayLink, 76).
        var known = try await document(Screens.newTriple(phantomMirrorOf: 2))
        known.assignments.append(SlotAssignment(slot: "средняя", key: Screens.phantom().key, ordinal: 0))
        for connections in [newLinks, [:]] {
            let canvas = DisplayMapping.canvas(
                snapshot: Screens.snapshot(asleep(Screens.newTriple())), document: known, waitingSince: nil, connections: connections)
            #expect(canvas.monitors.map(\.slot).sorted() == ["левая", "ноутбук", "правая", "средняя"], "\(canvas.monitors.map(\.slot))")
        }
        // Уснул один из двух входов: место — у того, который работает.
        var half = Screens.newTriple()
        for index in half.indices where half[index].runtimeID == 5 { half[index].isActive = false }
        let canvas = DisplayMapping.canvas(snapshot: Screens.snapshot(half), document: known, waitingSince: nil, connections: newLinks)
        #expect(canvas.monitors.filter { $0.slot == "средняя" }.map(\.presence) == [.active], "\(canvas.monitors.map(\.slot))")
    }

    @Test("Незнакомый монитор без места получает предложенное и чужих мест не занимает")
    func canvasUnknownMonitor() async throws {
        let snapshot = Screens.snapshot(Screens.good() + [Screens.television()])
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        #expect(canvas.monitors.count == 5)
        #expect(canvas.monitor(for: "LG TV")?.name == "LG TV")
        #expect(Set(canvas.monitors.map(\.slot)).count == 5, "места не повторяются")
    }

    @Test("Средняя пришла без имени (запасной паспорт по кабелю, 24.10.2026): безымянный «Монитор» помечен, TriFold-M — пунктиром; у встроенного имени нет всегда — он не помечен")
    func canvasNamelessMonitor() async throws {
        let snapshot = Screens.snapshot([Screens.builtin(), Screens.left(), Screens.unnamed(), Screens.right()])
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        let nameless = canvas.monitors.filter(\.nameless)
        #expect(nameless.count == 1)
        #expect(nameless.first?.name == "Монитор" && nameless.first?.presence == .active)
        #expect(canvas.monitor(for: "средняя")?.isGhost == true)
        #expect(canvas.monitor(for: "ноутбук")?.nameless == false, "встроенный без имени — так и должно быть")
        #expect(canvas.monitor(for: "левая")?.nameless == false && canvas.monitor(for: "правая")?.nameless == false)
    }

    @Test("Раскладок нет: экраны рисуются с предложенными местами, призраков нет")
    func canvasWithoutProfile() {
        let canvas = DisplayMapping.canvas(snapshot: Screens.snapshot(Screens.good()), document: LayoutDocument(), waitingSince: nil)
        #expect(canvas.monitors.count == 4)
        #expect(Set(canvas.monitors.map(\.slot)) == ["ноутбук", "левая", "средняя", "правая"])
        #expect(canvas.monitors.allSatisfy { $0.presence == .active })
    }

    // MARK: Новый тройной монитор

    /// Как подключены мониторы нового тройного: левая и средняя — напрямую, второй вход средней и правая — через драйвер.
    private let newLinks = DisplayConnections.classify(Screens.newTriple(), outputs: Screens.newTripleOutputs)

    private func slots(_ canvas: MonitorsCanvasModel) -> [UInt32: SlotID] {
        let byFrame = Dictionary(uniqueKeysWithValues: Screens.newTriple().map { ($0.bounds, $0.runtimeID) })
        return Dictionary(uniqueKeysWithValues: canvas.monitors.compactMap { monitor in byFrame[monitor.bounds].map { ($0, monitor.slot) } })
    }

    @Test("Новый тройной при старой раскладке: призраков прежних панелей нет, все пять мониторов подключены; раскладки у набора нет")
    func noGhostsForReplacedSet() async throws {
        let old = try await document()
        let snapshot = Screens.snapshot(Screens.newTriple())
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: old, waitingSince: Date(timeIntervalSince1970: 7), connections: newLinks)
        #expect(canvas.monitors.count == 5)
        #expect(canvas.monitors.allSatisfy { $0.presence == .active }, "\(canvas.monitors.map { "\($0.slot): \($0.presence)" })")
        #expect(canvas.connectedCount == 5)
        #expect(Set(canvas.monitors.map(\.slot)).count == 5, "места не повторяются")
        #expect(!DisplayMapping.layerState(status: .noProfile, snapshot: snapshot, document: old).hasProfile)
        // Второй вход спрятан повтором средней: его на холсте нет вовсе, призраков тоже.
        let hidden = DisplayMapping.canvas(
            snapshot: Screens.snapshot(Screens.newTriple(phantomMirrorOf: 2)), document: old, waitingSince: nil, connections: newLinks)
        #expect(hidden.monitors.count == 4 && hidden.monitors.allSatisfy { $0.presence == .active })
    }

    @Test("Холст нового тройного с подключениями: прежние места — ноутбук, левая, средняя, правая; второй вход — «средняя 2»")
    func canvasNewTripleSharedNames() async throws {
        let canvas = DisplayMapping.canvas(
            snapshot: Screens.snapshot(Screens.newTriple()), document: try await document(), waitingSince: nil, connections: newLinks)
        #expect(slots(canvas) == [1: "ноутбук", 3: "левая", 2: "средняя", 6: "правая", 5: "средняя 2"], "\(slots(canvas))")
        #expect(canvas.monitor(for: "средняя")?.name == "TriFold-M" && canvas.monitor(for: "правая")?.name == "TriFold-R")
    }

    @Test("Без сведений о подключении не понять, какая из двух «TriFold-M» настоящая: обе с номерами, места «средняя» нет ни у кого")
    func withoutConnectionsRivalsNumbered() async throws {
        let canvas = DisplayMapping.canvas(snapshot: Screens.snapshot(Screens.newTriple()), document: try await document(), waitingSince: nil)
        let bySlot = slots(canvas)
        #expect(bySlot[1] == "ноутбук" && bySlot[3] == "левая" && bySlot[6] == "правая", "\(bySlot)")
        #expect(Set([bySlot[2], bySlot[5]]) == ["средняя 2", "средняя 3"], "\(bySlot)")
        #expect(canvas.monitor(for: "средняя") == nil)
    }

    @Test("Места для столов (пока набор не подтверждён) — те же, что у плиток холста, и с теми же границами")
    func activeSlotsEqualCanvasSlots() async throws {
        let old = try await document()
        for hidden in [false, true] {
            let snapshot = Screens.snapshot(Screens.newTriple(phantomMirrorOf: hidden ? 2 : nil))
            let canvas = DisplayMapping.canvas(snapshot: snapshot, document: old, waitingSince: nil, connections: newLinks)
            let active = DisplayMapping.activeSlots(snapshot: snapshot, document: old, connections: newLinks)
            let tiles = Dictionary(uniqueKeysWithValues: canvas.monitors.filter { $0.presence == .active }.map { ($0.slot, $0.bounds) })
            #expect(active.mapValues(\.bounds) == tiles, "повтор спрятан: \(hidden)")
            #expect(active.count == (hidden ? 4 : 5))
        }
    }

    // MARK: Разница

    @Test("Левая и средняя поменялись: две правки «сдвинуть» с точными координатами")
    func diffSwapped() async throws {
        let diff = try #require(DisplayMapping.diff(snapshot: Screens.snapshot(Screens.swapped()), document: try await document()))
        #expect(diff.changes.count == 2)
        let left = try #require(diff.changes.first { $0.slot == "левая" })
        #expect(left.name == "TriFold-L")
        #expect(left.kind == .move(from: CGPoint(x: 8, y: -1280), to: CGPoint(x: -2048, y: -1280)))
        let middle = try #require(diff.changes.first { $0.slot == "средняя" })
        #expect(middle.kind == .move(from: CGPoint(x: -2040, y: -1280), to: CGPoint(x: 0, y: -1280)))
    }

    @Test("У левой другое разрешение: правка «сменить размер»")
    func diffResize() async throws {
        var left = Screens.left()
        left.mode = Screens.panelMode(1600, 1000)
        let snapshot = Screens.snapshot([Screens.builtin(), left, Screens.middle(), Screens.right()])
        let diff = try #require(DisplayMapping.diff(snapshot: snapshot, document: try await document()))
        let change = try #require(diff.changes.first)
        #expect(change.slot == "левая")
        #expect(change.kind == .resize(from: CGSize(width: 1600, height: 1000), to: CGSize(width: 2048, height: 1280)))
    }

    @Test("Способ записи в разнице: полный набор — насовсем; не хватает монитора — только на сеанс и кого нет; нужна смена режима — не называем")
    func diffPersistence() async throws {
        let swapped = try #require(DisplayMapping.diff(snapshot: Screens.snapshot(Screens.swapped()), document: try await document()))
        #expect(swapped.persistence == .permanent, "все мониторы на месте и опознаны однозначно")
        #expect(swapped.sessionReasons.isEmpty)

        let partial = try #require(DisplayMapping.diff(
            snapshot: Screens.snapshot([Screens.builtin(), Screens.left(), Screens.middle()]), document: try await document()))
        #expect(partial.persistence == .session, "правой нет: постоянную запись слой не берёт")
        #expect(partial.sessionReasons == [.missing(["TriFold-R"])], "причина названа по имени: \(partial.sessionReasons)")

        var left = Screens.left()
        left.mode = Screens.panelMode(1600, 1000)
        let resize = try #require(DisplayMapping.diff(
            snapshot: Screens.snapshot([Screens.builtin(), left, Screens.middle(), Screens.right()]), document: try await document()))
        #expect(resize.persistence == nil, "нужна смена режима: чистая функция режимов не знает, способ выберет слой")

        let correct = try #require(DisplayMapping.diff(snapshot: Screens.snapshot(Screens.good()), document: try await document()))
        #expect(correct.isEmpty && correct.persistence == .permanent, "менять нечего: способ записи есть, но строка не показывается (карточка прячет её вместе с правками)")
    }

    @Test("Лишний монитор на пути: только до выхода из системы, причина — «подключён лишний монитор» по имени")
    func diffExtraMonitor() async throws {
        // Телевизор стоит там, куда встанет левая: план отодвигает его — постоянную запись слой не берёт.
        let tv = Screens.television().movedTo(CGPoint(x: -1000, y: -1280))
        let crowded = try #require(DisplayMapping.diff(snapshot: Screens.snapshot(Screens.good() + [tv]), document: try await document()))
        #expect(crowded.persistence == .session)
        #expect(crowded.sessionReasons == [.extra(["LG TV"])], "\(crowded.sessionReasons)")
    }

    @Test("Всё на местах — разница пуста; раскладки нет — «сравнивать не с чем»")
    func diffEmptyAndNothing() async throws {
        let snapshot = Screens.snapshot(Screens.good())
        #expect(DisplayMapping.diff(snapshot: snapshot, document: try await document())?.isEmpty == true)
        #expect(DisplayMapping.diff(snapshot: snapshot, document: LayoutDocument()) == nil)
    }

    @Test("Не хватает правой: «экрана сейчас нет» только для неё, остальные как есть")
    func diffMissing() async throws {
        let snapshot = Screens.snapshot([Screens.builtin(), Screens.left(), Screens.middle()])
        let diff = try #require(DisplayMapping.diff(snapshot: snapshot, document: try await document()))
        #expect(diff.changes.map(\.id) == ["правая/missing"])
        #expect(diff.changes.first?.name == "TriFold-R")
    }

    // MARK: Профили

    @Test("Список раскладок: подходящая набору — первой и «текущая»; экраны названы по паспорту, встроенный — по-русски")
    func summaries() async throws {
        let dir = TempDir()
        let store = LayoutStore(url: dir.file("layouts.json"), now: { Date(timeIntervalSince1970: 1_760_000_000) })
        try await store.saveCurrent(name: "Дом", snapshot: Screens.snapshot(Screens.good()))
        try await store.saveCurrent(name: "Поездка", snapshot: Screens.snapshot([Screens.builtin(), Screens.left()]))
        let document = await store.current()
        let rows = DisplayMapping.summaries(snapshot: Screens.snapshot([Screens.builtin(), Screens.left()]), document: document)
        #expect(rows.count == 2)
        #expect(rows[0].isCurrent && rows[0].screens.map(\.name).sorted() == ["TriFold-L", "Экран ноутбука"])
        #expect(!rows[1].isCurrent && rows[1].screens.count == 4)
        #expect(rows[0].id == DisplaySetFingerprint.make(for: [Screens.builtin(), Screens.left()]), "ключ — отпечаток набора")
        // У мониторов — где стоят и какого размера, как запомнено (для «Запомненных мониторов»: порядок слева направо и разрешения), и
        // какой из них — экран ноутбука.
        for screen in rows[1].screens {
            let display = try #require(Screens.good().first { DisplayMapping.label(for: $0) == screen.name })
            #expect(screen.frame == display.bounds, "\(screen.name): \(screen.frame as Any) против \(display.bounds)")
            #expect(screen.isBuiltIn == display.evidence.isBuiltin, "\(screen.name)")
        }
        #expect(rows[1].screens.filter(\.isBuiltIn).map(\.name) == ["Экран ноутбука"])
    }
}

extension DisplayMappingTests {
    @Test("Монитор набора стал видеоповтором, а другой ещё не пришёл: повтор не рисуется ни плиткой, ни призраком; недостающий — призраком")
    func mirroredMemberIsNoGhost() async throws {
        let doc = try await document()
        var mirroredRight = Screens.right()
        mirroredRight.mirrorOf = 4
        mirroredRight.bounds.origin = Screens.middle().bounds.origin
        mirroredRight.evidence.name = ""
        let canvas = DisplayMapping.canvas(
            snapshot: Screens.snapshot([Screens.builtin(), Screens.middle(), mirroredRight]), document: doc, waitingSince: nil)
        #expect(canvas.monitors.first { $0.slot == "левая" }?.isGhost == true, "левой нет — призрак")
        #expect(!canvas.monitors.contains { $0.slot == "правая" }, "правая подключена повтором: ни плитки, ни призрака")
    }

    @Test("Холст и второй вход: не решено — пометка местом средней; «прятать» и снова виден — «запомнено»; «другой монитор» — без пометки; спрятан — у средней «спрятан»")
    func canvasMarksDuplicate() {
        let kinds = DisplayConnections.classify(Screens.newTriple(), outputs: Screens.newTripleOutputs)
        func duplicateTile(_ document: LayoutDocument) -> CanvasMonitor? {
            DisplayMapping.canvas(snapshot: Screens.snapshot(Screens.newTriple()), document: document, waitingSince: nil, connections: kinds)
                .monitors.first { $0.slot == "средняя 2" }
        }
        let hide = DuplicateDecision(duplicate: Screens.phantom().key, original: Screens.newMiddle().key, hide: true, decidedAt: Date())
        var other = hide
        other.hide = false
        let undecided = duplicateTile(LayoutDocument())
        #expect(undecided?.duplicateOf == "средняя" && undecided?.duplicateHideRemembered == false && undecided?.isUndecidedDuplicate == true)
        let remembered = duplicateTile(LayoutDocument(duplicates: [hide]))
        #expect(remembered?.duplicateOf == "средняя" && remembered?.duplicateHideRemembered == true)
        let separate = duplicateTile(LayoutDocument(duplicates: [other]))
        #expect(separate != nil && separate?.duplicateOf == nil, "«это другой монитор» — обычная плитка")
        #expect(DisplayMapping.canvas(snapshot: Screens.snapshot(Screens.newTriple()), document: LayoutDocument(), waitingSince: nil)
            .monitors.allSatisfy { $0.duplicateOf == nil }, "без сведений о подключении второй вход не узнать — пометок нет")

        // Спрятан (повтор средней, имени нет): плитки нет, у средней — «спрятан»; без решения — просто повтор, пометки нет.
        let hiddenDisplays = Screens.newTriple(phantomMirrorOf: 2)
        let hiddenKinds = DisplayConnections.classify(hiddenDisplays, outputs: Screens.newTripleOutputs)
        let hidden = DisplayMapping.canvas(
            snapshot: Screens.snapshot(hiddenDisplays), document: LayoutDocument(duplicates: [hide]), waitingSince: nil, connections: hiddenKinds)
        #expect(!hidden.monitors.contains { $0.slot == "средняя 2" } && hidden.monitors.count == 4, "\(hidden.monitors.map(\.slot))")
        #expect(hidden.monitors.first { $0.slot == "средняя" }?.hiddenDuplicate == true)
        let plain = DisplayMapping.canvas(
            snapshot: Screens.snapshot(hiddenDisplays), document: LayoutDocument(), waitingSince: nil, connections: hiddenKinds)
        #expect(!plain.monitors.contains { $0.hiddenDuplicate })
    }
}

// MARK: - Отсутствующие рядом с подключёнными (07.11.2026)

extension DisplayMappingTests {
    /// Плитки на рабочем столе (подключённые).
    private func activeTiles(_ canvas: MonitorsCanvasModel) -> [CanvasMonitor] {
        canvas.monitors.filter { $0.presence == .active }
    }

    @Test("macOS поставила левую на место средней, а средней нет: пунктир средней не лежит ни на одной подключённой плитке, размер прежний")
    func ghostPushedFromUnderLiveTile() async throws {
        let snapshot = Screens.snapshot([Screens.builtin(), Screens.left(origin: CGPoint(x: 0, y: -1280)), Screens.right()])
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: Date(timeIntervalSince1970: 7))
        let ghost = try #require(canvas.monitor(for: "средняя"))
        #expect(ghost.isGhost)
        #expect(ghost.bounds.size == CGSize(width: 2048, height: 1280))
        for tile in activeTiles(canvas) {
            #expect(!AbsentMonitorLayout.overlaps(ghost.bounds, tile.bounds), "пунктир \(ghost.bounds) лежит на «\(tile.slot)» \(tile.bounds)")
        }
        #expect(ghost.bounds != CGRect(x: 0, y: -1280, width: 2048, height: 1280), "сохранённое место занято левой — пунктир рядом")
        #expect(canvas.bounds.contains(ghost.bounds), "рамка холста — по расставленным местам")
    }

    @Test("Сменился главный монитор (строка меню на левой): все координаты сдвинулись — пунктир правой сдвинут так же и стоит где стоял относительно остальных")
    func ghostsFollowTheMainDisplay() async throws {
        let shift = CGVector(dx: 2048, dy: 1280)
        let snapshot = Screens.snapshot(
            [
                Screens.builtin().movedTo(CGPoint(x: shift.dx, y: shift.dy)), Screens.left(origin: .zero),
                Screens.middle(origin: CGPoint(x: shift.dx, y: 0)),
            ],
            main: 2)
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        let ghost = try #require(canvas.monitor(for: "правая"))
        #expect(ghost.isGhost)
        #expect(ghost.bounds == CGRect(x: 2056, y: -1421, width: 2560, height: 1600).offsetBy(dx: shift.dx, dy: shift.dy), "\(ghost.bounds)")
        let laptop = try #require(canvas.monitor(for: "ноутбук"))
        #expect(ghost.bounds.minX - laptop.bounds.minX == 2056 && ghost.bounds.minY - laptop.bounds.minY == -1421, "как в сохранённой раскладке")
        for tile in activeTiles(canvas) {
            #expect(!AbsentMonitorLayout.overlaps(ghost.bounds, tile.bounds), "пунктир лежит на «\(tile.slot)»")
        }
    }

    @Test("Крышка закрыта, главной стала правая: выключенный ноутбук — там, где он стоит относительно панелей, а не поверх правой")
    func closedLidFollowsTheMainDisplay() async throws {
        let shift = CGVector(dx: -2056, dy: 1421)
        let snapshot = Screens.snapshot(
            [
                Screens.builtin(active: false), Screens.left(origin: CGPoint(x: -2048 + shift.dx, y: -1280 + shift.dy)),
                Screens.middle(origin: CGPoint(x: shift.dx, y: -1280 + shift.dy)), Screens.right(origin: .zero),
            ],
            main: 10)
        let canvas = DisplayMapping.canvas(snapshot: snapshot, document: try await document(), waitingSince: nil)
        let laptop = try #require(canvas.monitor(for: "ноутбук"))
        #expect(laptop.presence == .inactive)
        #expect(laptop.bounds == CGRect(x: 0, y: 0, width: 2056, height: 1329).offsetBy(dx: shift.dx, dy: shift.dy), "\(laptop.bounds)")
        for tile in activeTiles(canvas) {
            #expect(!AbsentMonitorLayout.overlaps(laptop.bounds, tile.bounds), "выключенный ноутбук лежит на «\(tile.slot)»")
        }
    }
}
