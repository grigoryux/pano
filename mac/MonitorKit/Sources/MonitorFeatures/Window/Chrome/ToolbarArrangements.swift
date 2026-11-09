import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки — капсулами в шапке окна, сразу после «pano» (решение владельца 07.11.2026): `[✓ Первая] [Вторая] [+]`. Нажатие на
// капсулу — целиком (выбрать и поставить мониторы и окна), на выбранную — то же, что «Вернуть». У новых мониторов своих расстановок нет,
// а у прежних есть — их капсулы пунктиром: нажатие переносит все и включает нажатую; «+» тогда нет. Ни тех ни других —
// «+ Новая расстановка».
//
// Сколько капсул влезет, считает чистая `ArrangementStripFit` по ширине окна и страницы: у системной полосы инструментов нет приоритета
// видимости — лишнее она молча уносит в меню «»», и туда уехали бы «Расстановки» или «Настройки». Порядок отказа: всё → выбранная и
// сколько влезет по порядку, остальное «+N» (открывает панель «Расстановки») → без «+» → имя выбранной короче (до 44 pt) → полосы нет
// вовсе (значок «Расстановки» остаётся). Справа всегда 40 pt свободного места — за него окно тянут мышью.
//
// Капсулы свои (`ToolbarChipStyle`, без стекла AppKit и без градиентов): в настоящей полосе стекло под ними рисует macOS, в рисованной
// копии шапки (листы и тесты нажатий) — `drawnToolbarGlass`. Место под галочку («✓», «…») есть у каждой капсулы: занятая или выбранная
// не меняет ширину, и полоса не «прыгает».
// ═══════════════════════════════════════════════════════════════════════════════

/// Какие капсулы расстановок видны в шапке окна при этой ширине — чистый расчёт (рамки рисованной шапки совпадают с ним до точки).
struct ArrangementStripFit: Equatable {
    struct Item: Equatable, Identifiable {
        var chip: ArrangementStrip.Chip
        /// Ширина капсулы (у выбранной в самом тесном случае — короче её имени).
        var width: CGFloat
        var id: String { chip.id }
    }

    /// Что показывать (`nil` — расстановок нет ни у этих мониторов, ни у прежних: только «+ Новая расстановка»).
    var strip: ArrangementStrip?
    /// Видимые капсулы по порядку создания.
    var visible: [Item] = []
    /// Не влезли — за «+N».
    var hidden: [ArrangementStrip.Chip] = []
    /// «+» в конце (запомнить как новую).
    var showsNew = false
    /// «+» с подписью «Новая расстановка» (расстановок нет вовсе).
    var newIsLabelled = false
    /// Не влезает даже выбранная с самым коротким именем — полосы нет.
    var collapsed = false
    /// Сколько места было у полосы.
    var available: CGFloat = 0

    /// Ширина полосы целиком, с полями; свёрнутая — 0.
    var width: CGFloat {
        guard !collapsed else { return 0 }
        return Self.measure(
            widths: visible.map(\.width), more: hidden.count, new: showsNew ? Self.newWidth(labelled: newIsLabelled) : nil)
    }

    // MARK: Размеры капсул

    /// Высота капсулы и полосы: капсула в полосе — с полями 3 pt (как выбранный значок в капсуле «Расстановки · Настройки»).
    static let chipHeight: CGFloat = 28
    static let inset: CGFloat = 3
    static var stripHeight: CGFloat { chipHeight + inset * 2 }
    /// Между капсулами: при 2 pt пунктирные контуры капсул прежних мониторов сходились и читались одной рваной фигурой.
    static let spacing: CGFloat = 4
    static let chipPadding: CGFloat = 10
    /// Место под «✓» / «…» — у каждой капсулы (13 pt и 4 pt до имени).
    static let iconSlot: CGFloat = 13
    static let iconGap: CGFloat = 4
    /// Длинное имя обрезается многоточием: капсула не шире 140 pt.
    static let maximumChip: CGFloat = 140
    /// Короче имя выбранной не сжимается: «Перв…» ещё читается.
    static let minimumName: CGFloat = 44
    static let plusWidth: CGFloat = 32
    static let newTitle = "Новая расстановка"

    // MARK: Размеры шапки

    static let edgePadding: CGFloat = 14
    /// Светофор окна.
    static let trafficLights: CGFloat = 64
    static let gap: CGFloat = 12
    /// Слово «pano» при высоте строчных 14 pt (≈ 61,4 pt).
    static var wordmarkWidth: CGFloat { PanoLogoGeometry.canvas.width * 14 / PanoLogoGeometry.xHeight }
    /// В настоящей полосе у «pano» ещё поля по 8 pt (выносной элемент «p» не обрезается).
    static let systemWordmarkPadding: CGFloat = 16
    /// Свободное место справа от капсул: за него окно тянут мышью.
    static let dragGap: CGFloat = 40
    /// Запас на то, что система ставит элементы полосы чуть иначе, чем рисованная копия.
    static let safety: CGFloat = 16
    static let paneButton: CGFloat = 40
    /// Значок и поля у кнопки шапки с подписью («Нужен доступ», «Перезапустить»).
    static let labelledButtonExtra: CGFloat = 50

    /// От края окна до полосы: поле, светофор, «pano».
    static var leading: CGFloat { edgePadding + trafficLights + gap + wordmarkWidth + gap }

    /// Кнопки справа: панели, «Права» (значок или «Нужен доступ»), «Перезапустить», промежутки и поле.
    static func trailing(_ spec: WindowToolbarSpec) -> CGFloat {
        let access = spec.access == .needsAttention ? textWidth(AccessAttentionLabel.title) + labelledButtonExtra : paneButton
        var width = edgePadding + paneButton * CGFloat(spec.panes.count) + gap + access
        if let relaunch = spec.relaunch { width += gap + textWidth(relaunch) + labelledButtonExtra }
        return width
    }

    /// Место под полосу: в окне — между «pano» и кнопками справа, на странице — до правой панели (полоса не заходит на неё), и там и
    /// там — с местом, за которое тянут окно, и запасом.
    static func available(windowWidth: CGFloat, pageWidth: CGFloat, spec: WindowToolbarSpec, chrome: ToolbarChrome = .drawn) -> CGFloat {
        let lead = leading + (chrome == .system ? systemWordmarkPadding : 0)
        let reserve = dragGap + safety
        return min(windowWidth - lead - trailing(spec) - reserve, pageWidth - lead - reserve)
    }

    // MARK: Ширина подписей

    /// Ширина подписи шрифтом капсулы (13 pt, полужирный — им пишется выбранная; остальные уже).
    static func textWidth(_ text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Капсула расстановки: поля, место под галочку, имя; не шире 140 pt.
    static func chipWidth(_ name: String) -> CGFloat {
        min(maximumChip, chipPadding * 2 + iconSlot + iconGap + textWidth(name) + 1)
    }

    /// «+N».
    static func moreWidth(_ count: Int) -> CGFloat {
        chipPadding * 2 + textWidth("+\(count)") + 1
    }

    /// «+» или «+ Новая расстановка».
    static func newWidth(labelled: Bool) -> CGFloat {
        labelled ? chipPadding * 2 + iconSlot + iconGap + textWidth(newTitle) + 1 : plusWidth
    }

    /// Полоса из капсул этой ширины, «+N» и «+»: поля и промежутки.
    static func measure(widths: [CGFloat], more: Int, new: CGFloat?) -> CGFloat {
        var parts = widths
        if more > 0 { parts.append(moreWidth(more)) }
        if let new { parts.append(new) }
        guard !parts.isEmpty else { return 0 }
        return inset * 2 + parts.reduce(0, +) + spacing * CGFloat(parts.count - 1)
    }

    // MARK: Расчёт

    /// Сколько капсул видно при этой ширине окна и страницы (страница — окно без правой панели).
    static func layout(
        strip: ArrangementStrip?, windowWidth: CGFloat, pageWidth: CGFloat, spec: WindowToolbarSpec, chrome: ToolbarChrome = .drawn
    ) -> ArrangementStripFit {
        layout(strip: strip, available: available(windowWidth: windowWidth, pageWidth: pageWidth, spec: spec, chrome: chrome))
    }

    /// То же по готовому месту: всё → выбранная (нет выбранной — первая) и следующие по порядку, пока влезают, остальное «+N» → то же
    /// без «+» → только выбранная с именем короче (до 44 pt) и «+N» → свернуть.
    static func layout(strip: ArrangementStrip?, available: CGFloat) -> ArrangementStripFit {
        var fit = ArrangementStripFit(strip: strip, available: available)
        guard let strip, !strip.chips.isEmpty else {
            for labelled in [true, false] where measure(widths: [], more: 0, new: newWidth(labelled: labelled)) <= available {
                fit.showsNew = true
                fit.newIsLabelled = labelled
                return fit
            }
            fit.collapsed = true
            return fit
        }
        let chips = strip.chips
        let widths = chips.map { chipWidth($0.name) }
        let plus: CGFloat? = strip.offersNew ? plusWidth : nil
        if measure(widths: widths, more: 0, new: plus) <= available {
            fit.visible = chips.indices.map { Item(chip: chips[$0], width: widths[$0]) }
            fit.showsNew = strip.offersNew
            return fit
        }
        let keep = chips.firstIndex(where: \.isActive) ?? 0
        func total(_ shown: Set<Int>, _ new: CGFloat?) -> CGFloat {
            measure(widths: shown.sorted().map { widths[$0] }, more: chips.count - shown.count, new: new)
        }
        let tails: [CGFloat?] = strip.offersNew ? [plus, nil] : [nil]
        for new in tails {
            var shown: Set<Int> = [keep]
            guard total(shown, new) <= available else { continue }
            for index in chips.indices where index != keep {
                let candidate = shown.union([index])
                guard total(candidate, new) <= available else { break }
                shown = candidate
            }
            fit.visible = shown.sorted().map { Item(chip: chips[$0], width: widths[$0]) }
            fit.hidden = chips.indices.filter { !shown.contains($0) }.map { chips[$0] }
            fit.showsNew = new != nil
            return fit
        }
        // Только выбранная, и та с именем короче: место за вычетом полей и «+N».
        let room = (available - measure(widths: [0], more: chips.count - 1, new: nil)).rounded(.down)
        if room >= chipPadding * 2 + iconSlot + iconGap + minimumName {
            fit.visible = [Item(chip: chips[keep], width: min(widths[keep], room))]
            fit.hidden = chips.indices.filter { $0 != keep }.map { chips[$0] }
            return fit
        }
        fit.collapsed = true
        return fit
    }
}

// MARK: - Как выглядит капсула

/// Вид капсулы расстановки — чистое решение по описанию полосы и тому, что идёт сейчас (те же правила у шапки и панели из строки меню).
struct ArrangementChipLook: Equatable {
    enum Mark: Equatable {
        case none
        /// Выбранная расстановка этих мониторов.
        case check
        /// Её сейчас ставят (переключаю, возвращаю, переношу).
        case busy
    }

    var mark: Mark
    /// Выбранная своя: галочка, текст цветом акцента, мягкая заливка.
    var selected: Bool
    /// Расстановка прежних мониторов: пунктир, приглушённый текст, без галочки.
    var dashed: Bool
    var enabled: Bool
    var help: String
    var accessibilityLabel: String

    static func make(chip: ArrangementStrip.Chip, strip: ArrangementStrip, applying: ArrangementApply?, activity: Activity?) -> ArrangementChipLook {
        let predecessor = strip.source != .current
        let busy = activity != nil && applying?.id == chip.id
        let selected = !predecessor && chip.isActive
        let help: String
        if busy, let applying {
            help = applying.title
        } else if !strip.enabled, let hint = strip.hint {
            help = hint
        } else if predecessor {
            help = "Перенести на эти мониторы и включить «\(chip.name)»"
        } else if chip.isActive {
            help = "Вернуть, как в расстановке «\(chip.name)» · \(chip.summary)"
        } else {
            help = "Включить расстановку «\(chip.name)» · \(chip.summary)"
        }
        var label = chip.name
        if busy, let applying {
            label += ", " + applying.title.lowercased()
        } else if predecessor {
            label += ", с прежних мониторов"
        } else if chip.isActive {
            label += ", включена"
        }
        return ArrangementChipLook(
            mark: busy ? .busy : (selected ? .check : .none), selected: selected, dashed: predecessor, enabled: strip.enabled,
            help: help, accessibilityLabel: label)
    }
}

/// Где стоит капсула: в шапке окна (общая полоса-стекло) или в панели из строки меню (своя подложка у каждой).
enum ArrangementChipPlace {
    case toolbar
    case popover
}

// MARK: - Капсула

/// Капсула одной расстановки: нажатие — её команда (`ArrangementStrip.Chip.command`). У своих расстановок — «Переименовать…» и
/// «Удалить…» в контекстном меню и действиями озвучки: оба открывают панель «Расстановки» с полем имени или вопросом.
struct ArrangementChipButton: View {
    let model: AppModel
    let chip: ArrangementStrip.Chip
    let strip: ArrangementStrip
    var place: ArrangementChipPlace = .toolbar
    /// Ширина из расчёта полосы (`ArrangementStripFit.chipWidth` или сжатая у выбранной).
    let width: CGFloat
    /// Рамка для тестов; `nil` — не записывать (настоящая полоса).
    var frameID: String?

    var body: some View {
        let look = ArrangementChipLook.make(chip: chip, strip: strip, applying: model.applyingArrangement, activity: model.activity)
        Button {
            model.perform(chip.command)
        } label: {
            ArrangementChipLabel(title: chip.name, look: look, width: width, busyFrameID: frameID.map { "\($0).busy" })
        }
        .buttonStyle(ToolbarChipStyle(selected: look.selected, dashed: look.dashed, busy: look.mark == .busy, resting: place == .popover))
        .disabled(!look.enabled)
        .help(look.help)
        .accessibilityLabel(look.accessibilityLabel)
        .accessibilityAddTraits(look.selected ? .isSelected : [])
        .modifier(ChipEditing(model: model, chipID: chip.id, editable: strip.source == .current))
        .modifier(OptionalFrame(id: frameID))
    }
}

/// Подпись капсулы: «✓» или «…» (если есть) и имя, по центру заданной ширины; длинное имя — с многоточием.
private struct ArrangementChipLabel: View {
    let title: String
    let look: ArrangementChipLook
    let width: CGFloat
    var busyFrameID: String?

    var body: some View {
        HStack(spacing: ArrangementStripFit.iconGap) {
            switch look.mark {
            case .check:
                mark("checkmark")
            case .busy:
                mark(PanoIcon.busy).modifier(OptionalFrame(id: busyFrameID))
            case .none:
                EmptyView()
            }
            Text(title)
                .font(.system(size: 13, weight: look.selected ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(look.selected ? AnyShapeStyle(Color.accentColor) : (look.dashed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
        .padding(.horizontal, ArrangementStripFit.chipPadding)
        .frame(width: width)
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .bold))
            .frame(width: ArrangementStripFit.iconSlot)
    }
}

/// «+N»: открывает панель «Расстановки» (повторное нажатие её не закрывает — там все расстановки).
struct MoreArrangementsChip: View {
    let model: AppModel
    let hidden: [ArrangementStrip.Chip]
    var frameID: String?

    var body: some View {
        Button {
            model.selectedPane = .profiles
        } label: {
            Text("+\(hidden.count)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: ArrangementStripFit.moreWidth(hidden.count))
        }
        .buttonStyle(ToolbarChipStyle())
        .help(Self.help(hidden))
        .accessibilityLabel("Ещё \(RussianText.profiles(hidden.count)) — открыть «Расстановки»")
        .modifier(OptionalFrame(id: frameID))
    }

    /// «Ещё «Пятая», «Шестая» — все расстановки справа».
    static func help(_ hidden: [ArrangementStrip.Chip]) -> String {
        "Ещё " + hidden.map { "«\($0.name)»" }.joined(separator: ", ") + " — все расстановки справа"
    }
}

/// «+» (запомнить как новую) или, пока расстановок нет вовсе, «+ Новая расстановка».
struct NewArrangementChip: View {
    let model: AppModel
    let labelled: Bool
    var frameID: String?

    var body: some View {
        let busy = model.activity == .savingArrangement
        let symbol = busy ? PanoIcon.busy : "plus"
        Button {
            model.perform(.createProfile(name: ""))
        } label: {
            if labelled {
                HStack(spacing: ArrangementStripFit.iconGap) {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: ArrangementStripFit.iconSlot)
                    Text(ArrangementStripFit.newTitle)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, ArrangementStripFit.chipPadding)
                .frame(width: ArrangementStripFit.newWidth(labelled: true))
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: ArrangementStripFit.plusWidth)
            }
        }
        .buttonStyle(ToolbarChipStyle(busy: busy))
        .disabled(model.activity != nil || !model.canSaveNewArrangement)
        .help(Self.help(model))
        .accessibilityLabel(busy ? Activity.savingArrangement.title : "Новая расстановка: запомнить, как всё стоит сейчас")
        .modifier(OptionalFrame(id: frameID))
    }

    /// Подсказка «+»: что сделает или почему не нажать.
    static func help(_ model: AppModel) -> String {
        if model.permission != .granted { return "Нужен доступ к окнам — без него расстановка была бы пустой" }
        if !model.canSaveNewArrangement { return model.layoutHint ?? "Подождите пару секунд" }
        return "Запомнить как новую расстановку"
    }
}

// MARK: - Полоса

/// Полоса капсул в шапке окна по готовому расчёту: в настоящей полосе (`.system`, стекло рисует macOS) и в рисованной копии шапки
/// (`.drawn`, листы и тесты нажатий — со своей капсулой-стеклом и рамками для тестов).
struct ToolbarArrangements: View {
    let model: AppModel
    let chrome: ToolbarChrome
    let fit: ArrangementStripFit

    var body: some View {
        let drawn = chrome == .drawn
        HStack(spacing: ArrangementStripFit.spacing) {
            if let strip = fit.strip {
                ForEach(fit.visible) { item in
                    ArrangementChipButton(
                        model: model, chip: item.chip, strip: strip, width: item.width, frameID: drawn ? "toolbar.arrangement.\(item.id)" : nil)
                }
                if !fit.hidden.isEmpty {
                    MoreArrangementsChip(model: model, hidden: fit.hidden, frameID: drawn ? "toolbar.arrangement.more" : nil)
                }
            }
            if fit.showsNew {
                NewArrangementChip(model: model, labelled: fit.newIsLabelled, frameID: drawn ? "toolbar.arrangement.new" : nil)
            }
        }
        .padding(ArrangementStripFit.inset)
        .frame(height: ArrangementStripFit.stripHeight)
        .modifier(StripGlass(drawn: drawn))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Расстановки")
        .modifier(OptionalFrame(id: drawn ? "toolbar.arrangements" : nil))
    }
}

/// Стекло под полосой: в рисованной копии — своё, в настоящей полосе его рисует macOS.
private struct StripGlass: ViewModifier {
    let drawn: Bool

    func body(content: Content) -> some View {
        if drawn {
            content.drawnToolbarGlass(selected: false)
        } else {
            content
        }
    }
}

// MARK: - Стиль капсулы

/// Капсула полосы расстановок — по образцу тихой кнопки-значка (`QuietIconButtonStyle`): ровная мягкая заливка при наведении (6 %) и
/// нажатии (14 %), у выбранной — постоянная (10 %), как у открытого значка панели; недоступная — полупрозрачная, а занятая («…») — нет:
/// она работает. Пунктир прежних мониторов — поверх и не ловит нажатий (`allowsHitTesting(false)`).
struct ToolbarChipStyle: ButtonStyle {
    var selected = false
    var dashed = false
    var busy = false
    /// Своя подложка у каждой капсулы (панель из строки меню: общей полосы-стекла там нет).
    var resting = false

    func makeBody(configuration: Configuration) -> some View {
        ToolbarChipBody(configuration: configuration, style: self)
    }
}

private struct ToolbarChipBody: View {
    let configuration: ButtonStyleConfiguration
    let style: ToolbarChipStyle
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .frame(height: ArrangementStripFit.chipHeight)
            .background(Capsule().fill(Color.primary.opacity(fill)))
            .overlay {
                if style.dashed {
                    Capsule()
                        .strokeBorder(Palette.neutral, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled || style.busy ? 1 : 0.4)
            .onHover { hovering = $0 }
    }

    private var fill: Double {
        if configuration.isPressed { return 0.14 }
        if style.selected { return 0.10 }
        if hovering, isEnabled { return 0.06 }
        return style.resting && !style.dashed ? 0.05 : 0
    }
}

// MARK: - Вспомогательное

/// «Переименовать…» и «Удалить…» у своей расстановки: контекстным меню (не на листе: `ImageRenderer` его не рисует) и действиями озвучки.
private struct ChipEditing: ViewModifier {
    let model: AppModel
    let chipID: String
    let editable: Bool
    @Environment(\.staticRender) private var staticRender

    func body(content: Content) -> some View {
        if editable {
            let actions = content
                .accessibilityAction(named: "Переименовать") { model.openArrangementRename(chipID) }
                .accessibilityAction(named: "Удалить") { model.openArrangementDeletion(chipID) }
            if staticRender {
                actions
            } else {
                actions.contextMenu {
                    Button("Переименовать…") { model.openArrangementRename(chipID) }
                    Button("Удалить…", role: .destructive) { model.openArrangementDeletion(chipID) }
                }
            }
        } else {
            content
        }
    }
}

/// Рамка для тестов, если имя задано (в настоящей полосе — нет).
struct OptionalFrame: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content.registerFrame(id)
        } else {
            content
        }
    }
}
