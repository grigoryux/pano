import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточки экранов: имя, место и как монитор подключён («левая · напрямую», «правая · через DisplayLink»); яркость (системный
// ползунок с солнцами, серый — это уровень, а не выбор); разрешение (системный список; погашен — почему, при наведении); рабочие
// столы ЭТОГО экрана по порядку Mission Control — у каждого экрана macOS свои столы — со значками приложений из системы.
// Открытый стол отмечен, строка стола показывает его окна на плитке экрана (повторное нажатие — вернуться к открытому).
// Яркость — затемнение картинки поверх экрана: подсветкой самих панелей программа управлять не может (они не отвечают на
// команды, правая идёт через DisplayLink). У монитора через DisplayLink видно, что это значит для человека: после сна он приходит
// позже (полное пояснение — при наведении).
//
// Сначала подключённые (карточки ряда — одной высоты), затем с новой строки — маленькие карточки тех, с кем делать нечего, кроме как
// подождать или решить: второй вход монитора, неподключённые, выключенные. Маленькая — имя, «4 окна ждут», подсказка про DisplayLink;
// она не тянется на высоту ряда: раньше пустая карточка «не подключён» стояла высотой с соседние (владелец 07.11.2026).
// ═══════════════════════════════════════════════════════════════════════════════

struct ScreenCards: View {
    let model: AppModel

    var body: some View {
        let sections = Self.sections(model.canvas.monitors)
        let live = Set(sections.live.map(\.slot))
        if !sections.live.isEmpty || !sections.quiet.isEmpty {
            // Карточки одного ряда подключённых — одной высоты (по самой высокой): нижний край ряда ровный, а не «рваный».
            CardGrid(minWidth: 214, maxWidth: 380, spacing: 14, breakBefore: sections.live.count) {
                ForEach(sections.live + sections.quiet) { monitor in
                    ScreenCard(
                        model: model, monitor: monitor, desktops: model.canvas.desktops(for: monitor.slot),
                        fillsHeight: live.contains(monitor.slot))
                }
            }
        }
    }

    /// Внешние экраны слева направо, встроенный — последним.
    static func ordered(_ monitors: [CanvasMonitor]) -> [CanvasMonitor] {
        let external = monitors.filter { !$0.isBuiltIn }.sorted { ($0.bounds.minX, $0.bounds.minY) < ($1.bounds.minX, $1.bounds.minY) }
        return external + monitors.filter(\.isBuiltIn)
    }

    /// Подключённые (полные карточки) и остальные (маленькие): второй вход монитора, затем неподключённые, затем выключенные — каждая
    /// группа слева направо, встроенный последним.
    static func sections(_ monitors: [CanvasMonitor]) -> (live: [CanvasMonitor], quiet: [CanvasMonitor]) {
        let all = ordered(monitors)
        let duplicates = all.filter { $0.presence == .active && $0.duplicateOf != nil }
        let live = all.filter { $0.presence == .active && $0.duplicateOf == nil }
        return (live, duplicates + all.filter(\.isGhost) + all.filter { $0.presence == .inactive })
    }
}

/// Сетка карточек: колонок столько, сколько влезает по ширине (карточка не уже `minWidth` и не шире `maxWidth`); высота ряда — по
/// самой высокой карточке, полные карточки растягиваются до неё, маленькие (`fillsHeight: false`) остаются своей высоты.
///
/// `breakBefore` делит сетку на две части: вторая (маленькие карточки) начинается с новой строки, ряды каждой части режутся отдельно,
/// а колонки у обеих общие — по большей части, — чтобы маленькие карточки стояли ровно под полными той же ширины.
struct CardGrid: Layout {
    var minWidth: CGFloat
    var maxWidth: CGFloat
    var spacing: CGFloat
    /// С какой карточки начинается вторая часть; `nil` (или край) — часть одна.
    var breakBefore: Int?

    init(minWidth: CGFloat, maxWidth: CGFloat, spacing: CGFloat, breakBefore: Int? = nil) {
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.spacing = spacing
        self.breakBefore = breakBefore
    }

    /// Самая узкая ячейка: не уже `minWidth` и не уже, чем позволяет содержимое карточек (системный ползунок не сжимается меньше
    /// своего минимума). Иначе карточка распирала ячейку: зазоры между карточками сжимались, а крайняя заходила в поле страницы
    /// (замер 21.10.2026 в настоящем окне).
    private func narrowest(_ subviews: Subviews) -> CGFloat {
        subviews.reduce(minWidth) { max($0, $1.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width) }
    }

    /// Части сетки (номера карточек): одна или две.
    private func sections(_ count: Int) -> [Range<Int>] {
        guard let cut = breakBefore, cut > 0, cut < count else { return [0..<count] }
        return [0..<cut, cut..<count]
    }

    /// Колонок — по большей части: в меньшей карточки той же ширины, просто ряд короче.
    private func columns(for width: CGFloat, count: Int, narrowest: CGFloat) -> Int {
        let largest = sections(count).map(\.count).max() ?? 0
        guard largest > 0, width.isFinite else { return 1 }
        return max(1, min(largest, Int((width + spacing) / (narrowest + spacing))))
    }

    private func cellWidth(for width: CGFloat, columns: Int, narrowest: CGFloat) -> CGFloat {
        max(narrowest, min(maxWidth, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
    }

    /// Ряды: у каждой части свои, вторая часть — с новой строки.
    private func rows(_ count: Int, columns: Int) -> [Range<Int>] {
        sections(count).flatMap { section in
            stride(from: section.lowerBound, to: section.upperBound, by: columns).map { $0..<min($0 + columns, section.upperBound) }
        }
    }

    private func rowHeights(_ subviews: Subviews, rows: [Range<Int>], cell: CGFloat) -> [CGFloat] {
        rows.map { row in
            subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let narrowest = narrowest(subviews)
        let width = proposal.width ?? (narrowest * 2 + spacing)
        let columns = columns(for: width, count: subviews.count, narrowest: narrowest)
        let rows = rows(subviews.count, columns: columns)
        let heights = rowHeights(subviews, rows: rows, cell: cellWidth(for: width, columns: columns, narrowest: narrowest))
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let narrowest = narrowest(subviews)
        let columns = columns(for: bounds.width, count: subviews.count, narrowest: narrowest)
        let cell = cellWidth(for: bounds.width, columns: columns, narrowest: narrowest)
        let rows = rows(subviews.count, columns: columns)
        var y = bounds.minY
        for (row, height) in zip(rows, rowHeights(subviews, rows: rows, cell: cell)) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + spacing), y: y),
                    proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + spacing
        }
    }
}

/// Карточка одного экрана. Открыта наружу для листов состояний: они рисуют карточки с разными столами по отдельности.
public struct ScreenCard: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?
    /// Растянуться на высоту ряда сетки (карточки ряда — одной высоты).
    var fillsHeight = false

    public init(model: AppModel, monitor: CanvasMonitor, desktops: ScreenDesktops?) {
        self.model = model
        self.monitor = monitor
        self.desktops = desktops
    }

    init(model: AppModel, monitor: CanvasMonitor, desktops: ScreenDesktops?, fillsHeight: Bool) {
        self.init(model: model, monitor: monitor, desktops: desktops)
        self.fillsHeight = fillsHeight
    }

    /// Полная карточка — только у подключённого монитора с картинкой: второй вход, неподключённый и выключенный — маленькие.
    private var isFull: Bool { monitor.presence == .active && monitor.duplicateOf == nil }

    public var body: some View {
        // Маленькая карточка — шапка и одна-две строки: «не подключён» уже сказано подписью под именем.
        Card(padding: isFull ? 14 : 12, fillsHeight: fillsHeight) {
            VStack(alignment: .leading, spacing: isFull ? 14 : 8) {
                header
                if isFull {
                    VStack(alignment: .leading, spacing: 8) {
                        brightness
                        resolution
                    }
                    DesktopList(model: model, slot: monitor.slot, desktops: desktops)
                    if monitor.link == .displayLink {
                        displayLinkLine
                    }
                } else if monitor.presence == .active {
                    duplicateLines
                } else {
                    waiting
                }
            }
        }
        .accessibilityElement(children: .contain)
        .registerFrame("screen.card.\(monitor.slot.rawValue)")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: monitor.isBuiltIn ? PanoIcon.builtInDisplay : PanoIcon.externalDisplay)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(monitor.isGhost ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(monitor.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                caption
            }
            Spacer(minLength: 0)
        }
    }

    /// Что «через DisplayLink» значит для человека — словами, а не меткой у имени; подробно — при наведении. Внизу карточки, чтобы
    /// ползунки и списки соседних карточек ряда стояли на одной высоте.
    private var displayLinkLine: some View {
        HintLine(text: "После сна включается позже — PANO подождёт", symbol: "info.circle")
            .help(Self.displayLinkNote)
            .registerFrame("monitor.displayLinkNote.\(monitor.slot.rawValue)")
    }

    /// Подпись под именем: место и как подключён. Рамка для тестов — только у подписи, где сказано, как подключён.
    @ViewBuilder
    private var caption: some View {
        let words = Self.caption(
            for: monitor, showsSize: (model.modeOptions[monitor.slot] ?? []).isEmpty,
            unrecognized: monitor.isGhost && monitor.slot == model.unrecognizedSlot)
        if monitor.presence == .active, monitor.duplicateOf != nil {
            // В узкой карточке «второй вход · через DisplayLink» обрезалось («…через Display…», 760 pt): тогда — «второй вход», а как он
            // подключён, говорят состояние вверху и подсказка при наведении.
            ViewThatFits(in: .horizontal) {
                captionText(words)
                captionText("второй вход")
            }
            .help(words.capitalizedFirst)
            .registerFrame("monitor.link.\(monitor.slot.rawValue)")
        } else if Self.linkWords(for: monitor) != nil {
            captionText(words).registerFrame("monitor.link.\(monitor.slot.rawValue)")
        } else {
            captionText(words)
        }
    }

    private func captionText(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// Монитор не подключён или выключен: одной строкой — чьи окна и сколько их ждёт (вернутся вместе с ним; как — при наведении), и
    /// выключенный DisplayLink Manager, без которого монитор не появится вовсе.
    @ViewBuilder
    private var waiting: some View {
        let ghosts = model.canvas.ghosts.filter { $0.slot == monitor.slot }
        if !ghosts.isEmpty {
            var seen = Set<String>()
            let apps = ghosts.compactMap(\.bundleID).filter { seen.insert($0).inserted }.map { AppOnScreen(bundleID: $0) }
            HStack(spacing: 6) {
                AppIconRow(apps: apps, icons: model.icons, size: 16, limit: 4)
                Text(RussianText.windowsWaiting(ghosts.count))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            // Обещание — по режиму: с «Возвращать после сна» окна встанут сами, без него — по «Вернуть».
            .help(model.settings.autoRestore
                  ? "Вернутся, когда монитор подключится"
                  : "Вернутся по «Вернуть», когда монитор подключится")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RussianText.windowsWaiting(ghosts.count))
            .registerFrame("screen.waiting.\(monitor.slot.rawValue)")
        }
        if monitor.link == .displayLink, model.canvas.displayLink?.isOff == true {
            // Без DisplayLink Manager этот монитор не появится вовсе; включить — кнопкой в состоянии вверху.
            HintLine(text: "Выключен DisplayLink Manager", symbol: PanoIcon.displayLink, tone: Palette.orange)
                .help("Выключен DisplayLink Manager — без него этот монитор не появится")
                .registerFrame("monitor.displayLinkOff.\(monitor.slot.rawValue)")
        }
    }

    /// Второй вход монитора (тот же монитор ещё раз, через DisplayLink): окна на нём не видны. Яркости, разрешения и столов нет — это не
    /// отдельный монитор. Кнопки «Спрятать» и «Это другой монитор» — только когда строка состояния говорит о другом: призыв на странице
    /// один. Владелец уже решил прятать, а macOS показала его снова, — вопроса нет: PANO спрячет его сама.
    @ViewBuilder
    private var duplicateLines: some View {
        if monitor.duplicateHideRemembered {
            HintLine(
                text: model.settings.autoRestore ? "PANO спрячет его сама" : "PANO спрячет его по «Вернуть»", symbol: PanoIcon.duplicate)
                .registerFrame("duplicate.note.\(monitor.slot.rawValue)")
        } else {
            HintLine(text: "Окна на нём не видны", symbol: PanoIcon.duplicate, tone: Palette.orange)
                .help("Второй вход через DisplayLink: macOS считает его отдельным монитором и ставит на него окна, а картинки на нём нет")
                .registerFrame("duplicate.note.\(monitor.slot.rawValue)")
            if model.presentation.callToAction?.command != .hideDuplicate(monitor.slot) {
                duplicateButtons
            }
        }
    }

    /// «Спрятать» (обычная кнопка: синяя на странице — у строки состояния) и «Это другой монитор» тихой ссылкой; в узкой карточке ссылка
    /// уходит на вторую строку.
    private var duplicateButtons: some View {
        let slot = monitor.slot
        let hide = StatusCallToAction(title: "Спрятать", command: .hideDuplicate(slot))
        let keep = StatusCallToAction(title: "Это другой монитор", command: .notDuplicate(slot))
        return FlowLayout(spacing: 8, lineSpacing: 4) {
            Button(model.callToActionTitle(hide)) { model.perform(hide.command) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.activity != nil || !model.availability.isEnabled(hide.command))
                .help("Сделать его видеоповтором \(model.canvas.monitor(for: monitor.duplicateOf ?? slot)?.name ?? monitor.name) — и после сна PANO будет прятать его сама")
                .registerFrame("duplicate.hide.\(slot.rawValue)")
            Button { model.perform(keep.command) } label: {
                Text(model.callToActionTitle(keep))
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
            }
            .buttonStyle(QuietLinkButtonStyle())
            .disabled(model.activity != nil || !model.availability.isEnabled(keep.command))
            .help("Это правда отдельный монитор — больше не спрашивать")
            .registerFrame("duplicate.keep.\(slot.rawValue)")
        }
    }

    /// Разрешение: системный список (на листе — рисованная копия). Выбор ставит разрешение и сразу запоминает его вместе с положением
    /// мониторов набора — иначе «Возвращать после сна» вернуло бы прежнее. Погашен — почему, при наведении.
    @ViewBuilder
    private var resolution: some View {
        let options = model.modeOptions[monitor.slot] ?? []
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                // Значок и список под ползунком яркости, по тому же левому краю (подпись «Разрешение» в узкой карточке сжималась бы в
                // столбик букв; что это за список, говорят значок, подсказка и озвучка).
                HStack(spacing: 8) {
                    Image(systemName: PanoIcon.resolution)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    PanoPopUp(
                        items: options.map { .init(id: $0.id, title: Self.modeTitle($0)) },
                        selection: options.first(where: \.isCurrent)?.id,
                        accessibilityLabel: "Разрешение экрана \(monitor.name)",
                        width: Self.resolutionWidth,
                        onSelect: { id in model.perform(.setMode(monitor.slot, id)) }
                    )
                    .disabled(model.activity != nil || !model.canSetMode)
                    // Погашен — подсказка говорит почему (слой экранов всё равно отказал бы, а список отскакивал бы назад).
                    .help(model.modeUnavailableReason ?? (monitor.link == .displayLink
                        ? "Разрешение — список даёт DisplayLink Manager. Выбранное сразу запомнится"
                        : "Разрешение — выбранное сразу запомнится"))
                    .registerFrame("resolution.\(monitor.slot.rawValue)")
                    Spacer(minLength: 0)
                }
                // Погашенному списку своей строки нет: почему — при наведении, а что нажать, говорит состояние вверху («Сначала
                // «Запомнить»» на каждой карточке было повтором, владелец 07.11.2026). Под списком — только «Меняю разрешение…».
                if model.activity == .settingMode, model.changingModeSlot == monitor.slot {
                    // Своей строкой под списком: рядом с ним в узкой карточке места нет.
                    Text(Activity.settingMode.title)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 22)
                }
            }
        }
    }

    /// Ширина списка разрешений: помещается в карточку шириной 214 (− поля 2×14 − значок 14 − зазор 8), то есть и в самую узкую
    /// (её задаёт строка яркости). По содержимому нельзя: системный список берёт ширину самого длинного пункта
    /// («1280×800 · Retina · по умолчанию», 261 pt) и распирал карточки.
    static let resolutionWidth: CGFloat = 164

    /// «2048×1280», «1280×800 · Retina · по умолчанию» — размер тем же видом, что в подписи карточки.
    static func modeTitle(_ option: DisplayModeOption) -> String {
        var title = RussianText.size(option.width, option.height)
        if option.isHiDPI { title += " · Retina" }
        if option.isDefault { title += " · по умолчанию" }
        return title
    }

    /// Подпись под именем: «левая · напрямую», «правая · через DisplayLink», у встроенного — только место («ноутбук»), у
    /// неподключённого — «правая · ждём» / «правая · не подключён», подключённого, но не узнанного (`unrecognized`) — «средняя · не узнан».
    /// У второго входа — «второй вход · через DisplayLink»: место «средняя 2» владельцу ничего не говорит, имя — то же, что у оригинала.
    /// Размер — только когда списка разрешений нет (`showsSize`): иначе он уже виден в списке.
    static func caption(for monitor: CanvasMonitor, showsSize: Bool, unrecognized: Bool = false) -> String {
        if monitor.presence == .active, monitor.duplicateOf != nil {
            return ["второй вход", linkWords(for: monitor) ?? "через DisplayLink"].joined(separator: " · ")
        }
        var parts = [monitor.slot.rawValue]
        switch monitor.presence {
        case .active:
            if let link = linkWords(for: monitor) { parts.append(link) }
            if showsSize { parts.append(RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))) }
        case .inactive:
            parts.append("выключен")
        case .ghost(let waiting):
            parts.append(unrecognized ? "не узнан" : waiting == nil ? "не подключён" : "ждём")
        }
        return parts.joined(separator: " · ")
    }

    /// Как подключён — словами («напрямую», «через DisplayLink»); `nil` — не говорим: встроенный, не подключён, неизвестно.
    static func linkWords(for monitor: CanvasMonitor) -> String? {
        guard monitor.presence == .active, !monitor.isBuiltIn else { return nil }
        switch monitor.link {
        case .direct: return "напрямую"
        case .displayLink: return "через DisplayLink"
        case .otherDriver: return "через драйвер"
        case .unknown: return nil
        }
    }

    static let dimmingNote = "Яркость — затемнение картинки: подсветкой самих мониторов программа управлять не может"

    /// Что значит «работает через DisplayLink» — подсказка у строки о следствии на карточке монитора.
    static let displayLinkNote = "Через DisplayLink: картинку передаёт по USB программа DisplayLink Manager. После сна такой монитор включается позже — PANO подождёт."

    /// Только у подключённого экрана: затемнять нечего, а ползунок, который нельзя двинуть, — лишний шум. Эта строка задаёт самую
    /// узкую карточку: системный ползунок с солнцами не сжимается уже ~150 pt (замер 21.10.2026), сетка это учитывает сама
    /// (`CardGrid.narrowest`).
    private var brightness: some View {
        let slot = monitor.slot
        let value = model.brightness(for: slot)
        return HStack(spacing: 8) {
            PanoSlider(
                value: Binding(
                    get: { Double(model.brightness(for: slot)) },
                    set: { model.setBrightness(Int($0.rounded()), for: slot, persist: false) }
                ),
                in: Double(AppModel.minimumBrightness)...100,
                step: Double(DimmingRules.step),
                showsSuns: true,
                // Серый, как в панели из строки меню: это уровень, а не выбор, и синий здесь спорил бы с главной кнопкой страницы.
                tint: Color.secondary,
                accessibilityLabel: "Яркость экрана \(monitor.name)",
                valueText: { "\(Int($0.rounded())) процентов" },
                onEditingChanged: { editing in
                    if !editing { model.persistDimming() }
                }
            )
            .registerFrame("brightness.\(slot.rawValue)")
            .help(Self.dimmingNote)
            // Место — по самому широкому числу: ползунок не прыгает при смене «100 %» на «99 %», а число не сжимается в «10…».
            ZStack(alignment: .trailing) {
                Text("100 %").hidden()
                Text("\(value) %").contentTransition(.numericText())
            }
            .font(Typo.number(12, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }
}

/// Рабочие столы экрана по порядку: номер (открытый — залит цветом акцента), значки приложений, «пусто». Строка показывает
/// окна этого стола на плитке. Ниже — окна «на всех столах» и те, чей стол неизвестен.
struct DesktopList: View {
    let model: AppModel
    let slot: SlotID
    let desktops: ScreenDesktops?

    private static let maxRows = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            if let desktops, !desktops.desktops.isEmpty {
                ForEach(desktops.desktops.prefix(Self.maxRows)) { desktop in
                    row(desktop)
                }
                if desktops.desktops.count > Self.maxRows {
                    Text("и ещё \(desktops.desktops.count - Self.maxRows) \(RussianText.plural(desktops.desktops.count - Self.maxRows, one: "стол", few: "стола", many: "столов"))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 30)
                }
                if !desktops.everywhere.isEmpty {
                    extraRow("На всех столах", apps: desktops.everywhere, frame: "everywhere")
                }
                if !desktops.unknown.isEmpty {
                    extraRow(desktops.desktops.contains(where: { $0.number != nil }) ? "Стол неизвестен" : "Где-то ещё", apps: desktops.unknown, frame: "unknown")
                }
            } else if let desktops, !desktops.unknown.isEmpty || !desktops.everywhere.isEmpty {
                extraRow("Где-то ещё", apps: desktops.unknown + desktops.everywhere, frame: "unknown")
            } else {
                // Нет сведений о столах этого экрана (набор экранов ещё собирается или не опознан) — это не «окон нет».
                Text(desktops == nil ? "Столы пока неизвестны" : "Окон не видно")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        guard let desktops, desktops.desktops.contains(where: { $0.number != nil || $0.kind == .fullScreen }) else { return "Сейчас на экране" }
        return desktops.sharedAcrossScreens ? "Рабочие столы (общие)" : "Рабочие столы"
    }

    @ViewBuilder
    private func row(_ desktop: DesktopOnScreen) -> some View {
        if desktop.number != nil || desktop.kind == .fullScreen {
            let viewed = model.viewedDesktops[slot] == desktop.id
            let onTile = viewed || (desktop.isCurrent && model.viewedDesktops[slot] == nil)
            Button {
                model.viewDesktop(desktop.id, on: slot)
            } label: {
                HStack(spacing: 8) {
                    DesktopBadge(desktop: desktop, onTile: onTile, icons: model.icons)
                    if desktop.kind == .fullScreen {
                        // Приложение стола во весь экран уже стоит значком вместо номера.
                        Text("во весь экран")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        AppIconRow(apps: desktop.apps, icons: model.icons, size: 18, limit: 5, empty: "пусто")
                            .layoutPriority(1)
                    }
                    Spacer(minLength: 4)
                    if desktop.isCurrent {
                        Text("открыт")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(viewed ? 0.14 : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewed ? "Показать открытый стол" : "Показать окна этого стола")
            .accessibilityLabel(accessibility(desktop, viewed: viewed))
            .accessibilityAddTraits(viewed ? .isSelected : [])
            .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        } else {
            // Стол без номера (столов не знаем): просто окна на экране сейчас. Не кнопка — показывать на плитке нечего другого,
            // а выключенная кнопка рисовала бы значки бледными, как будто окна недоступны.
            HStack(spacing: 8) {
                AppIconRow(apps: desktop.apps, icons: model.icons, size: 18, limit: 5, empty: "окон не видно")
                    .layoutPriority(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(desktop.isEmpty ? "Сейчас на экране окон не видно" : "Сейчас на экране: \(RussianText.windows(desktop.windowCount))")
            .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        }
    }

    private func extraRow(_ title: String, apps: [AppOnScreen], frame: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize()
            AppIconRow(apps: apps, icons: model.icons, size: 16, limit: 5, empty: "")
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(RussianText.windows(apps.reduce(0) { $0 + $1.windows }))")
        .registerFrame("desk.extra.\(slot.rawValue).\(frame)")
    }

    private func accessibility(_ desktop: DesktopOnScreen, viewed: Bool) -> String {
        var text = DesktopNames.long(desktop).capitalizedFirst
        if desktop.isCurrent { text += ", открыт" } else if viewed { text += ", показан на плитке" }
        text += desktop.isEmpty ? ", пусто" : ", \(RussianText.windows(desktop.windowCount))"
        return text
    }
}

/// Номер стола в скруглённом квадрате, как точки-номера на плитке: стол, который показывает плитка, залит цветом акцента, открытый
/// (когда плитка показывает другой) обведён. У стола во весь экран вместо номера — значок его приложения.
private struct DesktopBadge: View {
    let desktop: DesktopOnScreen
    let onTile: Bool
    let icons: any AppIconProviding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            if case .fullScreen = desktop.kind, let app = desktop.apps.first {
                AppIconView(bundleID: app.bundleID, size: 18, icons: icons)
                if onTile { shape.strokeBorder(Color.accentColor, lineWidth: 1.5).frame(width: 22, height: 22) }
            } else {
                shape.fill(onTile ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.08)))
                if desktop.isCurrent, !onTile {
                    shape.strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                }
                switch desktop.kind {
                case .regular(let number):
                    Text(number.map(String.init) ?? "•")
                        .font(Typo.number(11, weight: .semibold))
                        .foregroundStyle(onTile ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                case .fullScreen:
                    Image(systemName: PanoIcon.fullScreen)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(onTile ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                }
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// Значки приложений в строку (не внахлёст: внахлёст они читались как один размытый значок), «+N», если не поместились. Значков
/// столько, сколько влезает в отведённую ширину (не больше `limit`): в узкой карточке стол с шестью приложениями и подписью
/// «открыт» вылезал за край карточки. Соседям по строке ряд ставится с `layoutPriority(1)` — ему достаётся вся ширина до них.
struct AppIconRow: View {
    let apps: [AppOnScreen]
    let icons: any AppIconProviding
    var size: CGFloat = 18
    var limit = 5
    var empty = ""

    var body: some View {
        if apps.isEmpty {
            if !empty.isEmpty {
                // Обычным второстепенным цветом: третичный на подложке карточки почти не читался (1,9:1).
                Text(empty)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        } else {
            // Первый вариант, который влез: от `limit` значков вниз до одного.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: min(limit, apps.count), through: 1, by: -1)), id: \.self) { shown in
                    strip(shown)
                }
            }
        }
    }

    private func strip(_ shown: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(apps.prefix(shown)) { app in
                AppIconView(bundleID: app.bundleID, size: size, icons: icons)
            }
            if apps.count > shown {
                Text("+\(apps.count - shown)")
                    .font(Typo.number(11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)
            }
        }
        // Вариант не сжимается: иначе «+2» сжималось в ноль (замер на живом столе) — лишнее уходит в «+N» целыми значками.
        .fixedSize()
    }
}
