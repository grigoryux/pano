import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Капсулы расстановок в шапке окна «как человек»: рисованная копия шапки (`WindowHeaderRow`) над настоящим окном программы в невидимом
// окне тестов, нажатия настоящими событиями мыши. Нажатие доходит до службы — один раз. И место: на ширинах окна от 660 до 1600, с двумя
// и шестью расстановками, с «Нужен доступ» и «Перезапустить» капсулы не налезают ни друг на друга, ни на «pano» и кнопки справа, справа
// от них остаётся 40 pt под перетаскивание окна, а рамки совпадают с чистым расчётом `ArrangementStripFit` до точки.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Шапка окна: капсулы расстановок — нажатия и место", .serialized, .timeLimit(.minutes(1)))
struct ToolbarArrangementsTests {
    typealias Fit = ArrangementStripFit
    private typealias F = MonitorFixtures

    private func restores(_ rig: ModelRig) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
    }

    private func adopts(_ rig: ModelRig) -> [FakeWindowControl.Call] {
        rig.windows.calls.filter { if case .adoptArrangements = $0 { true } else { false } }
    }

    /// Шесть расстановок у подключённого набора (выбрана четвёртая, с именем в 40 знаков).
    static func manyInfos() -> [WindowProfileInfo] {
        var infos = MonitorFixtures.windowProfiles()
        infos[0].arrangements = MonitorFixtures.manyArrangements()
        return infos
    }

    /// Новые мониторы уже запомнены, слой окон подтвердил их набор, а расстановок у него нет: в шапке — капсулы прежних.
    private func knownRig() -> ModelRig {
        let rig = ModelRig(
            display: DisplayLayerState(status: .idle, hasProfile: true, setIsComplete: true),
            windows: WindowLayerState(
                status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false, confirmedSetID: F.newSetID))
        rig.displays.monitors = F.replacedSet
        rig.displays.profileList = F.replacedSetProfiles()
        rig.windows.infoList = F.replacedSetWindowProfiles()
        return rig
    }

    // MARK: Нажатия

    @Test("Нажатие на выбранную — «Вернуть» («Вернула на места»), на другую — включить её («Включила расстановку «Монтаж»»): каждое — одно обращение к службе")
    func chipsReapplyAndSwitch() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        #expect(await window.click("toolbar.arrangement.arr-work"))
        #expect(await eventually { restores(rig) == 1 })
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .selectArrangement = $0 { true } else { false } }, "выбранную выбирать не нужно")
        #expect(rig.model.banner?.text == "Вернула на места", "\(rig.model.banner as Any)")

        #expect(await window.click("toolbar.arrangement.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(restores(rig) == 2, "включить — значит сразу поставить окна")
        #expect(rig.windows.calls.filter { $0 == .selectArrangement("arr-edit") }.count == 1)
        #expect(rig.model.activeArrangement?.id == "arr-edit")
        #expect(rig.model.banner?.text == "Включила расстановку «Монтаж»", "\(rig.model.banner as Any)")
    }

    @Test("«+N»: открывает панель «Расстановки» (там все); повторное нажатие её не закрывает и ничего не ставит")
    func moreOpensTheArrangementsPane() async throws {
        let rig = ModelRig()
        rig.windows.infoList = Self.manyInfos()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 946, height: 900))
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let spec = rig.model.toolbarSpec
        let fit = Fit.layout(strip: spec.arrangements, windowWidth: 946, pageWidth: 946, spec: spec)
        #expect(!fit.hidden.isEmpty, "шесть расстановок в 946 pt не влезают")
        #expect(await window.click("toolbar.arrangement.more"))
        #expect(await eventually { rig.model.selectedPane == .profiles })
        await window.settle(400)
        #expect(await window.click("toolbar.arrangement.more"), "«+N» на месте и при открытой панели")
        await window.settle(200)
        #expect(rig.model.selectedPane == .profiles, "второе нажатие панель не закрывает")
        await rig.model.waitForActions()
        #expect(rig.windows.calls.isEmpty, "«+N» ничего не ставит")
    }

    @Test("Новые мониторы: капсулы прежних — без «+»; нажатие переносит все и включает нажатую — один перенос и один возврат окон, дальше капсулы свои")
    func predecessorChipCarriesOverAndApplies() async throws {
        let rig = knownRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let strip = try #require(rig.model.toolbarSpec.arrangements)
        #expect(strip.source == .predecessor(setID: F.oldSetID) && !strip.offersNew)
        #expect(await window.frame("toolbar.arrangement.arr-first") != nil)
        #expect(window.frames.frame("toolbar.arrangement.new") == nil, "перенос — без «+»")
        #expect(await window.click("toolbar.arrangement.arr-second"))
        #expect(await eventually { !adopts(rig).isEmpty })
        await rig.model.waitForActions()
        #expect(adopts(rig) == [.adoptArrangements(F.oldSetID, "arr-second")])
        #expect(restores(rig) == 1, "и окна сразу встали по «Второй»")
        #expect(rig.model.banner?.text == "Перенесла и включила «Вторая»", "\(rig.model.banner as Any)")
        await window.settle(400)
        #expect(rig.model.toolbarSpec.arrangements?.source == .current)
        let active = try #require(rig.model.activeArrangement)
        #expect(active.name == "Вторая")
        #expect(await window.frame("toolbar.arrangement.\(active.id)") != nil, "капсулы теперь свои")
        #expect(await window.frame("toolbar.arrangement.new") != nil, "и «+» на месте")
        #expect(await window.gone("toolbar.arrangement.arr-first"), "серых капсул прежних больше нет")
    }

    @Test("Пока капсула ставит расстановку, на ней «…», остальные и «+» погашены, и повторные нажатия до служб не доходят")
    func busyChipIgnoresClicks() async throws {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        let gate = Gate()
        rig.displays.applyGate = gate
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(window.frames.frame("toolbar.arrangement.arr-edit.busy") == nil, "пока ничего не идёт — «…» нет")
        #expect(await window.click("toolbar.arrangement.arr-edit"))
        #expect(await eventually { rig.displays.calls.contains(.applyNow) }, "мониторы стоят не так — капсула сначала ставит их")
        #expect(rig.model.activity == .applyingArrangement && rig.model.applyingArrangement?.id == "arr-edit")
        #expect(await window.frame("toolbar.arrangement.arr-edit.busy") != nil, "на занятой капсуле — «…»")
        let strip = try #require(rig.model.toolbarSpec.arrangements)
        #expect(!strip.enabled)
        let other = try #require(strip.chips.first { $0.id == "arr-work" })
        #expect(!ArrangementChipLook.make(chip: other, strip: strip, applying: rig.model.applyingArrangement, activity: rig.model.activity).enabled)
        _ = await window.click("toolbar.arrangement.arr-work")
        _ = await window.click("toolbar.arrangement.arr-edit")
        _ = await window.click("toolbar.arrangement.new")
        await window.settle(200)
        #expect(rig.windows.calls.filter { if case .selectArrangement = $0 { true } else { false } }.count == 1, "\(rig.windows.calls)")
        #expect(rig.displays.calls.filter { $0 == .applyNow }.count == 1)
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
        await gate.open()
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "одно нажатие — один возврат окон")
        #expect(rig.model.banner?.text == "Включила расстановку «Монтаж»", "\(rig.model.banner as Any)")
        #expect(await window.gone("toolbar.arrangement.arr-edit.busy"), "закончила — «…» нет")
    }

    @Test("Расстановок нет ни у этих мониторов, ни у прежних: в шапке «+ Новая расстановка» с подписью — она запоминает первую, и появляется её капсула")
    func emptyStateOffersNewArrangement() async throws {
        let rig = ModelRig()
        var infos = F.windowProfiles()
        infos[0].arrangements = []
        rig.windows.infoList = infos
        await rig.start()
        #expect(rig.model.toolbarSpec.arrangements == nil)
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        let new = try #require(await window.frame("toolbar.arrangement.new"))
        #expect(abs(new.width - Fit.newWidth(labelled: true)) < 1, "с подписью «Новая расстановка»: \(new.width)")
        #expect(await window.click("toolbar.arrangement.new"))
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Первая")) })
        await rig.model.waitForActions()
        #expect(rig.model.arrangements.map(\.name) == ["Первая"])
        await window.settle(400)
        let id = try #require(rig.model.arrangements.first?.id)
        #expect(await window.frame("toolbar.arrangement.\(id)") != nil, "появилась капсула «Первая»")
        let plus = try #require(await window.frame("toolbar.arrangement.new"))
        #expect(abs(plus.width - Fit.plusWidth) < 1, "а «+» — уже без подписи")
    }

    // MARK: «Переименовать…» и «Удалить…»

    @Test("«Переименовать…» и «Удалить…» с капсулы: сначала панель «Расстановки», потом поле имени или вопрос — и они остаются; в обратном порядке смена панели их стирает")
    func editingEntryPoints() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(300)

        // Обратный порядок — так нельзя: смена панели снимает все вопросы, и поле пропало бы сразу.
        rig.model.beginRename("arr-edit")
        #expect(rig.model.renamingArrangement == "arr-edit")
        rig.model.selectedPane = .profiles
        #expect(rig.model.renamingArrangement == nil, "поле, начатое до смены панели, стёрто — поэтому сначала панель")
        rig.model.selectedPane = .now

        rig.model.openArrangementRename("arr-edit")
        #expect(rig.model.selectedPane == .profiles)
        #expect(rig.model.renamingArrangement == "arr-edit" && rig.model.arrangementDraft == "Монтаж")
        await window.settle(400)
        #expect(await window.frame("arrangement.saveName") != nil, "поле имени открыто в панели справа")

        rig.model.selectedPane = .now
        rig.model.openArrangementDeletion("arr-work")
        #expect(rig.model.selectedPane == .profiles && rig.model.pendingArrangementDeletion == "arr-work")
        #expect(rig.model.renamingArrangement == nil)
        await window.settle(400)
        #expect(await window.frame("arrangement.question") != nil, "вопрос «Удалить?» — в строке расстановки")

        rig.model.openArrangementRename("нет-такой")
        #expect(rig.model.renamingArrangement == nil && rig.model.pendingArrangementDeletion == "arr-work", "чужой номер ничего не начинает")
    }

    // MARK: Место

    @Test("На странице капсул нет — они в шапке: ни одной рамки «arrangement.*», а заголовок состояния стоит там же, есть расстановки или нет")
    func pageHasNoChipRow() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.selectedPane == .now)
        #expect(window.frames.ids.filter { $0.hasPrefix("arrangement.") }.isEmpty, "\(window.frames.ids)")
        #expect(await window.frame("toolbar.arrangement.arr-work") != nil)
        let with = try #require(await window.frame("status.text"))

        let bare = ModelRig()
        var infos = F.windowProfiles()
        infos[0].arrangements = []
        bare.windows.infoList = infos
        await bare.start()
        let bareWindow = stage(bare)
        defer { bareWindow.close(); bare.model.stop() }
        await bareWindow.settle(400)
        let without = try #require(await bareWindow.frame("status.text"))
        #expect(abs(with.minY - without.minY) < 0.5, "строки капсул на странице нет: \(with.minY) против \(without.minY)")
    }

    @Test("Правая панель открыта — капсулы не заходят на неё: до края страницы остаётся 40 pt; закрыли бы — влезло бы больше")
    func stripStaysOnThePage() async throws {
        let rig = ModelRig()
        rig.windows.infoList = Self.manyInfos()
        await rig.start()
        rig.model.selectedPane = .settings
        let window = stage(rig, size: NSSize(width: 1120, height: 900))
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let page = 1120 - InspectorPanel.idealWidth
        let spec = rig.model.toolbarSpec
        let fit = Fit.layout(strip: spec.arrangements, windowWidth: 1120, pageWidth: page, spec: spec)
        #expect(!fit.collapsed && !fit.hidden.isEmpty, "\(fit)")
        let strip = try #require(await window.frame("toolbar.arrangements"))
        #expect(strip.maxX + Fit.dragGap <= page + 0.5, "полоса \(strip) — на странице шириной \(page)")
        for item in fit.visible {
            #expect(window.frames.frame("toolbar.arrangement.\(item.id)") != nil, "«\(item.chip.name)» видна")
        }
        let wide = Fit.layout(strip: spec.arrangements, windowWidth: 1120, pageWidth: 1120, spec: spec)
        #expect(wide.visible.count > fit.visible.count, "без панели влезло бы больше: \(wide.visible.count) против \(fit.visible.count)")
    }

    enum Crowd: String, CaseIterable, Sendable {
        /// Две расстановки, доступ выдан.
        case two
        /// Шесть, одна — с именем в 40 знаков.
        case many
        /// Шесть, а справа ещё «Нужен доступ» и «Перезапустить».
        case manyCrowded
    }

    @Test("Капсулы в шапке на ширинах 660–1600: в пределах шапки, после «pano», справа 40 pt до кнопок, не налезают; выбранная видна; рамки = расчёт", arguments: [660.0, 718.0, 760.0, 946.0, 1120.0, 1320.0, 1600.0], Crowd.allCases)
    func stripFits(width: Double, crowd: Crowd) async throws {
        let rig = crowd == .manyCrowded
            ? ModelRig(permission: .notGranted, installedCheck: { InstalledUpdate(version: "0.1.0 (75)") })
            : ModelRig()
        if crowd != .two { rig.windows.infoList = Self.manyInfos() }
        await rig.start()
        let window = stage(rig, size: NSSize(width: width, height: 700))
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let spec = rig.model.toolbarSpec
        #expect((spec.relaunch != nil) == (crowd == .manyCrowded) && (spec.access == .needsAttention) == (crowd == .manyCrowded))
        let fit = Fit.layout(strip: spec.arrangements, windowWidth: width, pageWidth: width, spec: spec)
        let wordmark = try #require(await window.frame("toolbar.wordmark"))
        let access = try #require(await window.frame("toolbar.access"))
        let relaunch = window.frames.frame("toolbar.relaunch")
        #expect((relaunch != nil) == (crowd == .manyCrowded))
        let right = min(access.minX, relaunch?.minX ?? .infinity)
        let count = spec.arrangements?.chips.count ?? 0

        if fit.collapsed {
            // Не влезает даже выбранная с самым коротким именем — полосы нет, значок «Расстановки» справа остаётся.
            let smallest = Fit.measure(widths: [Fit.chipPadding * 2 + Fit.iconSlot + Fit.iconGap + Fit.minimumName], more: count - 1, new: nil)
            #expect(fit.available < smallest, "свернулась, хотя место было: \(fit.available) против \(smallest)")
            #expect(window.frames.frame("toolbar.arrangements") == nil)
            #expect(window.frames.ids.filter { $0.hasPrefix("toolbar.arrangement.") }.isEmpty, "\(window.frames.ids)")
            #expect(await window.frame("toolbar.pane.profiles") != nil)
            return
        }
        let strip = try #require(await window.frame("toolbar.arrangements"))
        #expect(strip.minY >= -0.5 && strip.maxY <= WindowHeaderRow.height + 0.5, "в пределах шапки: \(strip)")
        #expect(strip.minX >= wordmark.maxX + Fit.gap - 1, "после «pano»: \(strip) против \(wordmark)")
        #expect(strip.maxX + Fit.dragGap <= right + 0.5, "справа 40 pt до кнопок: \(strip) против \(right)")
        #expect(abs(strip.width - fit.width) < 1, "ширина полосы — как в расчёте: \(strip.width) против \(fit.width)")

        var x = strip.minX + Fit.inset
        var parts: [CGRect] = []
        for item in fit.visible {
            let frame = try #require(window.frames.frame("toolbar.arrangement.\(item.id)"), "«\(item.chip.name)» видна по расчёту")
            #expect(abs(frame.width - item.width) < 1 && abs(frame.minX - x) < 1, "«\(item.chip.name)»: \(frame) против \(x) + \(item.width)")
            #expect(frame.minY >= strip.minY - 0.5 && frame.maxY <= WindowHeaderRow.height + 0.5)
            parts.append(frame)
            x = frame.maxX + Fit.spacing
        }
        for chip in fit.hidden {
            #expect(window.frames.frame("toolbar.arrangement.\(chip.id)") == nil, "«\(chip.name)» за «+N»")
        }
        let more = window.frames.frame("toolbar.arrangement.more")
        #expect((more != nil) == !fit.hidden.isEmpty)
        let new = window.frames.frame("toolbar.arrangement.new")
        #expect((new != nil) == fit.showsNew)
        if let active = spec.arrangements?.chips.first(where: \.isActive) {
            #expect(fit.visible.contains { $0.id == active.id }, "выбранная видна всегда")
        }
        parts += [more, new].compactMap { $0 }
        for (index, first) in parts.enumerated() {
            #expect(first.maxX <= right - Fit.dragGap + 0.5 && first.minX >= wordmark.maxX)
            for second in parts[(index + 1)...] {
                #expect(!first.insetBy(dx: 0.5, dy: 0.5).intersects(second.insetBy(dx: 0.5, dy: 0.5)), "\(first) налезает на \(second)")
            }
        }
    }
}
