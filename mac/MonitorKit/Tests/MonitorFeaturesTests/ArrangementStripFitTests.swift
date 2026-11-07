import Foundation
import MonitorCore
import MonitorDesign
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Сколько капсул расстановок влезает в шапку окна — без экрана: у системной полосы инструментов нет приоритета видимости, и лишнее она
// молча унесла бы в меню «»» вместе с «Настройками». Порядок отказа: всё → выбранная и следующие по порядку, остальное «+N» → без «+» →
// имя выбранной короче (до 44 pt) → полосы нет. И как выглядит капсула: подсказки, озвучка, галочка, «…», пунктир.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Шапка окна: сколько капсул расстановок влезает")
struct ArrangementStripFitTests {
    typealias Fit = ArrangementStripFit

    static let long = "Длинное имя расстановки ровно сорок букв"
    static let six = ["Работа", "Монтаж", long, "Вечер", "Пятая", "Шестая"]

    func strip(
        _ names: [String], active: Int?, offersNew: Bool = true, source: ArrangementStrip.Source = .current, enabled: Bool = true
    ) -> ArrangementStrip {
        let chips = names.enumerated().map { index, name in
            ArrangementStrip.Chip(
                id: "a\(index)", name: name, isActive: index == active, windows: 3, desktops: nil, command: .applyArrangement("a\(index)"))
        }
        return ArrangementStrip(source: source, chips: chips, offersNew: offersNew, enabled: enabled, hint: enabled ? nil : "Подождите пару секунд")
    }

    @Test("Всё влезает — все капсулы по порядку и «+»; ширина полосы — капсулы, промежутки и поля")
    func allFit() {
        let fit = Fit.layout(strip: strip(["Первая", "Вторая"], active: 0), available: 1000)
        #expect(fit.visible.map(\.id) == ["a0", "a1"] && fit.hidden.isEmpty && fit.showsNew && !fit.newIsLabelled && !fit.collapsed)
        #expect(fit.visible.map(\.width) == [Fit.chipWidth("Первая"), Fit.chipWidth("Вторая")])
        let expected = Fit.inset * 2 + Fit.chipWidth("Первая") + Fit.chipWidth("Вторая") + Fit.plusWidth + Fit.spacing * 2
        #expect(abs(fit.width - expected) < 0.001, "\(fit.width) против \(expected)")
        #expect(Fit.chipWidth("Первая") == Fit.chipPadding * 2 + Fit.iconSlot + Fit.iconGap + Fit.textWidth("Первая") + 1,
                "место под галочку есть у каждой капсулы")
    }

    @Test("Не влезает — выбранная видна, даже если она последняя; остальные по порядку, пока влезают, дальше «+N»")
    func overflowKeepsTheActiveEvenWhenLast() {
        let names = ["Первая", "Вторая", "Третья", "Четвёртая", "Пятая", "Шестая"]
        let widths = names.map(Fit.chipWidth)
        let available = Fit.measure(widths: [widths[0], widths[5]], more: 4, new: Fit.plusWidth) + 1
        let fit = Fit.layout(strip: strip(names, active: 5), available: available)
        #expect(fit.visible.map(\.id) == ["a0", "a5"], "выбранная и первая по порядку: \(fit.visible.map(\.id))")
        #expect(fit.hidden.map(\.id) == ["a1", "a2", "a3", "a4"], "за «+4»")
        #expect(fit.showsNew && fit.width <= available)
        #expect(fit.visible.map(\.width) == [widths[0], widths[5]], "имена не сжаты")

        let none = Fit.layout(strip: strip(names, active: nil), available: available)
        #expect(none.visible.first?.id == "a0", "выбранной нет — держится первая")
    }

    @Test("Сначала уходит «+», и только потом сжимается имя выбранной")
    func plusGoesBeforeTheNameShrinks() {
        let widths = Self.six.map(Fit.chipWidth)
        let withPlus = Fit.measure(widths: [widths[2]], more: 5, new: Fit.plusWidth)
        let fit = Fit.layout(strip: strip(Self.six, active: 2), available: withPlus - 1)
        #expect(fit.visible.map(\.id) == ["a2"] && fit.hidden.count == 5)
        #expect(!fit.showsNew, "«+» ушёл")
        #expect(fit.visible.first?.width == widths[2], "а имя выбранной — целиком")
        #expect(fit.width <= withPlus - 1)
    }

    @Test("Совсем тесно — имя выбранной короче, но не меньше 44 pt; ещё теснее — полосы нет вовсе")
    func thenShrinkThenCollapse() throws {
        let widths = Self.six.map(Fit.chipWidth)
        #expect(widths[2] == Fit.maximumChip)
        let full = Fit.measure(widths: [widths[2]], more: 5, new: nil)
        let shrunk = Fit.layout(strip: strip(Self.six, active: 2), available: full - 30)
        let active = try #require(shrunk.visible.first)
        #expect(shrunk.visible.count == 1 && active.id == "a2" && !shrunk.showsNew && !shrunk.collapsed)
        #expect(abs(active.width - (widths[2] - 30)) < 0.5, "имя короче на нехватку: \(active.width)")
        #expect(shrunk.width <= full - 30)

        let smallest = Fit.chipPadding * 2 + Fit.iconSlot + Fit.iconGap + Fit.minimumName
        let tightest = Fit.measure(widths: [smallest], more: 5, new: nil)
        let edge = Fit.layout(strip: strip(Self.six, active: 2), available: tightest)
        #expect(!edge.collapsed && edge.visible.first?.width == smallest, "44 pt имени ещё помещаются")
        let gone = Fit.layout(strip: strip(Self.six, active: 2), available: tightest - 1)
        #expect(gone.collapsed && gone.visible.isEmpty && gone.width == 0, "меньше 44 pt — полосы нет, значок «Расстановки» остаётся")
    }

    @Test("Пока что-то идёт (капсулы погашены, на занятой «…»), видно то же самое: место под «…» и «✓» есть у каждой капсулы")
    func busyDoesNotChangeVisibility() {
        for available in [180.0, 260.0, 400.0, 700.0] {
            let idle = Fit.layout(strip: strip(Self.six, active: 2), available: available)
            let busy = Fit.layout(strip: strip(Self.six, active: 2, enabled: false), available: available)
            #expect(idle.visible == busy.visible, "при \(available) pt")
            #expect(idle.hidden == busy.hidden && idle.showsNew == busy.showsNew && idle.collapsed == busy.collapsed)
            #expect(idle.width == busy.width)
        }
    }

    @Test("Имя длиннее 140 pt — капсула не шире 140 (имя с многоточием); короткое — по ширине имени")
    func namesCappedAt140() {
        #expect(Self.long.count == 40, "предельная длина имени у слоя окон")
        #expect(Fit.chipWidth(Self.long) == 140)
        #expect(Fit.chipWidth("Работа") < 100 && Fit.chipWidth("Работа") > Fit.chipPadding * 2 + Fit.iconSlot + Fit.iconGap)
        let fit = Fit.layout(strip: strip([Self.long, "Работа"], active: 0), available: 2000)
        #expect(fit.visible.allSatisfy { $0.width <= 140 })
    }

    @Test("Расстановок нет: «+ Новая расстановка»; тесно — один «+»; совсем тесно — ничего")
    func emptyOffersLabelledNew() {
        let roomy = Fit.layout(strip: nil, available: 300)
        #expect(roomy.showsNew && roomy.newIsLabelled && roomy.visible.isEmpty && !roomy.collapsed)
        #expect(roomy.width == Fit.inset * 2 + Fit.newWidth(labelled: true))
        let tight = Fit.layout(strip: nil, available: Fit.newWidth(labelled: true))
        #expect(tight.showsNew && !tight.newIsLabelled, "без подписи")
        #expect(Fit.layout(strip: nil, available: Fit.plusWidth).collapsed)
    }

    @Test("Расстановки прежних мониторов: «+» нет ни при какой ширине, «+N» — есть")
    func predecessorHasNoPlus() {
        let predecessor = strip(Self.six, active: 0, offersNew: false, source: .predecessor(setID: "old"))
        for available in [120.0, 300.0, 2000.0] {
            let fit = Fit.layout(strip: predecessor, available: available)
            #expect(!fit.showsNew, "при \(available) pt")
        }
        #expect(!Fit.layout(strip: predecessor, available: 300).hidden.isEmpty)
    }

    @MainActor
    @Test("Место под полосу: окно без «pano», кнопок справа и места под перетаскивание; при открытой правой панели — по краю страницы")
    func availableSpace() {
        let calm = WindowToolbarSpec.make(permission: .granted, installedUpdate: nil, selectedPane: .now)
        #expect(abs(Fit.leading - (14 + 64 + 12 + 2790 * 14 / 636.0 + 12)) < 0.01, "\(Fit.leading)")
        #expect(Fit.trailing(calm) == CGFloat(14 + 80 + 12 + 40), "значок прав и два значка панелей")
        let reserve = Fit.dragGap + Fit.safety
        #expect(reserve == 56)
        let window = Fit.available(windowWidth: 1120, pageWidth: 1120, spec: calm)
        #expect(abs(window - (1120 - Fit.leading - Fit.trailing(calm) - reserve)) < 0.001)
        let pane = Fit.available(windowWidth: 1120, pageWidth: 1120 - InspectorPanel.idealWidth, spec: calm)
        #expect(abs(pane - (690 - Fit.leading - reserve)) < 0.001, "правая панель открыта — полоса не заходит на неё")
        let crowded = WindowToolbarSpec.make(permission: .notGranted, installedUpdate: InstalledUpdate(version: "0.1.0 (75)"), selectedPane: .now)
        #expect(Fit.trailing(crowded) > Fit.trailing(calm) + 150, "«Нужен доступ» и «Перезапустить» — с подписями: \(Fit.trailing(crowded))")
        let system = Fit.available(windowWidth: 1120, pageWidth: 1120, spec: calm, chrome: .system)
        #expect(abs(system - (window - Fit.systemWordmarkPadding)) < 0.001, "в настоящей полосе у «pano» ещё поля")
    }
}

@MainActor
@Suite("Шапка окна: как выглядит капсула расстановки")
struct ArrangementChipLookTests {
    @Test("Своя другая — «Включить расстановку «Монтаж» · 6 окон на 2 столах»; выбранная — «✓», акцент и «Вернуть, как в расстановке …»")
    func currentChips() throws {
        let model = AppModel.showcase { _ in }
        let strip = try #require(model.arrangementStrip)
        #expect(strip.source == .current && strip.enabled && strip.offersNew)
        let work = try #require(strip.chips.first { $0.id == "arr-work" })
        let edit = try #require(strip.chips.first { $0.id == "arr-edit" })
        let active = ArrangementChipLook.make(chip: work, strip: strip, applying: nil, activity: nil)
        #expect(active.mark == .check && active.selected && !active.dashed && active.enabled)
        #expect(active.help == "Вернуть, как в расстановке «Работа» · 9 окон на 4 столах")
        #expect(active.accessibilityLabel == "Работа, включена")
        let other = ArrangementChipLook.make(chip: edit, strip: strip, applying: nil, activity: nil)
        #expect(other.mark == .none && !other.selected && !other.dashed)
        #expect(other.help == "Включить расстановку «Монтаж» · 6 окон на 2 столах")
        #expect(other.accessibilityLabel == "Монтаж")
        #expect(edit.command == .applyArrangement("arr-edit"))
    }

    @Test("Погашенная — подсказка говорит почему (слова модели); занятая — «…» и что идёт; «…» только пока действие правда идёт")
    func disabledAndBusy() throws {
        let locked = AppModel.showcase { $0.permission = .notGranted }
        let strip = try #require(locked.arrangementStrip)
        #expect(!strip.enabled && strip.hint == locked.applyArrangementHint && strip.hint != nil)
        let chip = try #require(strip.chips.last)
        let look = ArrangementChipLook.make(chip: chip, strip: strip, applying: nil, activity: nil)
        #expect(!look.enabled && look.help == strip.hint)

        let busyModel = AppModel.showcase { $0.activity = .applyingArrangement }
        let busyStrip = try #require(busyModel.arrangementStrip)
        let edit = try #require(busyStrip.chips.first { $0.id == "arr-edit" })
        let applying = ArrangementApply(id: "arr-edit", kind: .switching)
        let busy = ArrangementChipLook.make(chip: edit, strip: busyStrip, applying: applying, activity: .applyingArrangement)
        #expect(busy.mark == .busy && busy.help == "Переключаю…" && busy.accessibilityLabel == "Монтаж, переключаю…")
        #expect(!busyStrip.enabled, "пока идёт действие, капсулы не нажать")
        let work = try #require(busyStrip.chips.first { $0.id == "arr-work" })
        #expect(ArrangementChipLook.make(chip: work, strip: busyStrip, applying: applying, activity: .applyingArrangement).mark == .check,
                "у соседней — своя галочка, без «…»")
        #expect(ArrangementChipLook.make(chip: edit, strip: busyStrip, applying: applying, activity: nil).mark == .none,
                "действие кончилось — «…» нет")
    }

    @Test("Прежние мониторы — пунктир, приглушённо, без галочки (даже у выбранной там); подсказка — «Перенести на эти мониторы и включить «Вторая»»")
    func predecessorChips() throws {
        let model = AppModel.showcase {
            $0.display = MonitorFixtures.replacedSetDisplay
            $0.windows = MonitorFixtures.replacedSetWindowState
            $0.canvas = MonitorFixtures.replacedSet
            $0.windowProfiles = MonitorFixtures.replacedSetWindowProfiles()
            $0.profiles = ProfileRow.merge(display: MonitorFixtures.replacedSetProfiles(), windows: MonitorFixtures.replacedSetWindowProfiles())
        }
        let strip = try #require(model.arrangementStrip)
        #expect(strip.source == .predecessor(setID: MonitorFixtures.oldSetID) && !strip.offersNew)
        let first = try #require(strip.chips.first)
        let second = try #require(strip.chips.last)
        #expect(first.isActive, "«Первая» была выбрана у прежних")
        let firstLook = ArrangementChipLook.make(chip: first, strip: strip, applying: nil, activity: nil)
        #expect(firstLook.dashed && !firstLook.selected && firstLook.mark == .none)
        let look = ArrangementChipLook.make(chip: second, strip: strip, applying: nil, activity: nil)
        #expect(look.help == "Перенести на эти мониторы и включить «Вторая»")
        #expect(look.accessibilityLabel == "Вторая, с прежних мониторов")
        #expect(second.command == .carryOverArrangements(from: MonitorFixtures.oldSetID, apply: "arr-second"))
    }

    @Test("Подсказки «+N» и «+»: кто за «+N»; что делает «+» или почему его не нажать")
    func moreAndNewHelp() throws {
        let model = AppModel.showcase { _ in }
        let chips = try #require(model.arrangementStrip).chips
        #expect(MoreArrangementsChip.help(chips) == "Ещё «Работа», «Монтаж» — все расстановки справа")
        #expect(NewArrangementChip.help(model) == "Запомнить как новую расстановку")
        let locked = AppModel.showcase { $0.permission = .notGranted }
        #expect(NewArrangementChip.help(locked) == "Нужен доступ к окнам — без него расстановка была бы пустой")
    }
}
