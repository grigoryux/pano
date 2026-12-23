import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Модули мониторов внизу страницы, как в Пункте управления: имя и как подключён («через DisplayLink»), разрешение справа (системный
// список), рабочие столы этого монитора картинками (`DesktopStrip`), яркость (системный ползунок с солнцами; серый — это уровень, а не
// выбор). Яркость — затемнение картинки поверх экрана: подсветкой самих панелей программа управлять не может (они не отвечают на команды,
// правая идёт через DisplayLink).
//
// Сначала подключённые (модули ряда — одной высоты, ползунки — на одной линии), за ними — маленькие, те, с кем делать нечего, кроме как
// подождать или решить: второй вход монитора, неподключённые, выключенные. Маленький — имя, «4 окна ждут», подсказка про DisplayLink; он не
// тянется на высоту ряда: пустая карточка «не подключён» высотой с соседние выглядела поломкой (владелец 07.11.2026).
// ═══════════════════════════════════════════════════════════════════════════════

struct ScreenCards: View {
    let model: AppModel

    var body: some View {
        let sections = Self.sections(model.canvas.monitors)
        let monitors = sections.live + sections.quiet
        if !monitors.isEmpty {
            let live = Set(sections.live.map(\.slot))
            CardGrid {
                ForEach(monitors) { monitor in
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

    /// Подключённые (полные модули) и остальные (маленькие): второй вход монитора, затем неподключённые, затем выключенные — каждая
    /// группа слева направо, встроенный последним.
    static func sections(_ monitors: [CanvasMonitor]) -> (live: [CanvasMonitor], quiet: [CanvasMonitor]) {
        let all = ordered(monitors)
        let duplicates = all.filter { $0.presence == .active && $0.duplicateOf != nil }
        let live = all.filter { $0.presence == .active && $0.duplicateOf == nil }
        return (live, duplicates + all.filter(\.isGhost) + all.filter { $0.presence == .inactive })
    }
}

/// Сетка модулей: колонок столько, сколько влезает по ширине (модуль не уже `minWidth` и не шире `maxWidth`), но не больше, чем модулей.
/// Высота ряда — по самому высокому; полные модули растягиваются до неё, маленькие остаются своей высоты у верхнего края ряда.
struct CardGrid: Layout {
    /// Имя, «через DisplayLink» и список разрешений помещаются в одну строку.
    var minWidth: CGFloat = 240
    var maxWidth: CGFloat = 460
    var spacing: CGFloat = 12

    /// Как стоят модули при этой ширине.
    private struct Plan {
        var cell: CGFloat
        var rows: [Range<Int>]
        var heights: [CGFloat]
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? (minWidth * 2 + spacing)
        return CGSize(width: width, height: plan(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = plan(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in zip(plan.rows, plan.heights) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (plan.cell + spacing), y: y),
                    proposal: ProposedViewSize(width: plan.cell, height: height))
            }
            y += height + spacing
        }
    }

    /// В ряд — сколько влезает. Последний модуль остался бы один под полным рядом («сирота») — ряды короче, если страница от этого не
    /// вырастет: четыре монитора встают два на два, а не три и один; а тихая карточка отсутствующего под четырьмя модулями остаётся под
    /// ними — ради неё переносить целый модуль вниз незачем.
    private func plan(_ subviews: Subviews, width: CGFloat) -> Plan {
        guard !subviews.isEmpty else { return Plan(cell: 0, rows: [], heights: [], height: 0) }
        let narrowest = narrowest(subviews)
        let fitting = max(1, min(subviews.count, Int((width + spacing) / (narrowest + spacing))))
        let dense = plan(subviews, width: width, columns: fitting, narrowest: narrowest)
        guard fitting > 2, subviews.count % fitting == 1 else { return dense }
        for columns in (2..<fitting).reversed() where subviews.count % columns != 1 {
            let even = plan(subviews, width: width, columns: columns, narrowest: narrowest)
            // Модули шире — столы на них чуть крупнее, поэтому «не вырастет» — с запасом в десятую.
            if even.height <= dense.height * 1.1 { return even }
        }
        return dense
    }

    private func plan(_ subviews: Subviews, width: CGFloat, columns: Int, narrowest: CGFloat) -> Plan {
        // Модуль не тянется без предела: ползунок и столы одного монитора на всю страницу разъехались бы по краям.
        let cell = max(narrowest, min(maxWidth, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
        let rows = stride(from: 0, to: subviews.count, by: columns).map { $0..<min($0 + columns, subviews.count) }
        let heights = rows.map { row in
            subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
        return Plan(cell: cell, rows: rows, heights: heights, height: heights.reduce(0, +) + spacing * CGFloat(rows.count - 1))
    }

    /// Самая узкая ячейка: не уже `minWidth` и не уже, чем позволяет содержимое модулей (системный ползунок не сжимается меньше
    /// своего минимума). Иначе модуль распирал ячейку: зазоры сжимались, а крайний заходил в поле страницы (замер 21.10.2026 в настоящем
    /// окне).
    private func narrowest(_ subviews: Subviews) -> CGFloat {
        subviews.reduce(minWidth) { max($0, $1.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width) }
    }
}

/// Модуль одного монитора. Открыт наружу для листов состояний: они рисуют модули с разными столами по отдельности.
public struct ScreenCard: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?
    /// Растянуться на высоту ряда сетки (модули ряда — одной высоты).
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

    /// Полный модуль — только у подключённого монитора с картинкой: второй вход, неподключённый и выключенный — маленькие.
    private var isFull: Bool { monitor.presence == .active && monitor.duplicateOf == nil }

    public var body: some View {
        Group {
            if isFull {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        names
                        Spacer(minLength: 0)
                        resolution
                    }
                    DesktopStrip(model: model, monitor: monitor, desktops: desktops)
                        .padding(.top, 13)
                    // Ползунок — у нижнего края: у соседних модулей ряда ползунки стоят на одной линии.
                    Spacer(minLength: 11)
                    brightness
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    quietNames
                    if monitor.presence == .active { duplicateLines } else { waiting }
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .plate()
        .accessibilityElement(children: .contain)
        .registerFrame("screen.card.\(monitor.slot.rawValue)")
    }

    // MARK: Имя и подключение

    private var name: some View {
        Text(monitor.name)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            // Длинное имя из паспорта теряет середину, а не конец: у двух похожих мониторов отличается как раз конец. Целиком — в подсказке.
            .truncationMode(.middle)
            .minimumScaleFactor(0.85)
            .help(monitor.name)
    }

    /// Имя, под ним — как подключён; пока ставится разрешение — «Меняю разрешение…» на том же месте.
    private var names: some View {
        VStack(alignment: .leading, spacing: 1) {
            name
            if model.activity == .settingMode, model.changingModeSlot == monitor.slot {
                words(Activity.settingMode.title)
            } else {
                caption
            }
        }
    }

    /// Маленький модуль: имя и «не подключён» одной строкой, а не помещаются — двумя.
    private var quietNames: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                name.fixedSize()
                caption
            }
            VStack(alignment: .leading, spacing: 1) {
                name
                caption
            }
        }
    }

    /// Рамка для тестов — только у подписи, где сказано, как подключён.
    @ViewBuilder
    private var caption: some View {
        let text = Self.caption(
            for: monitor, sharesName: model.canvas.monitors.contains { $0.slot != monitor.slot && $0.name == monitor.name },
            unrecognized: monitor.isGhost && monitor.slot == model.unrecognizedSlot)
        if monitor.presence == .active, monitor.duplicateOf != nil {
            // Как подключён второй вход, говорят состояние вверху и подсказка при наведении.
            words(text)
                .help("Второй вход, \(Self.linkWords(for: monitor) ?? "через DisplayLink")")
                .registerFrame("monitor.link.\(monitor.slot.rawValue)")
        } else if Self.linkWords(for: monitor) != nil {
            words(text)
                // Что «через DisplayLink» значит для человека: после сна он приходит позже.
                .help(monitor.link == .displayLink ? Self.displayLinkNote : "")
                .registerFrame("monitor.link.\(monitor.slot.rawValue)")
        } else {
            words(text)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// Под именем — одно: «напрямую», «через DisplayLink», «встроенный», «второй вход», «ждём», «не узнан», «не подключён», «выключен».
    /// Место («левая») — только когда по имени монитор не узнать: у двоих оно одно и то же или о подключении сказать нечего.
    static func caption(for monitor: CanvasMonitor, sharesName: Bool = false, unrecognized: Bool = false) -> String {
        let place = monitor.slot.rawValue
        let state: String
        switch monitor.presence {
        case .active:
            if monitor.duplicateOf != nil { return "второй вход" }
            guard let known = monitor.isBuiltIn ? "встроенный" : linkWords(for: monitor) else { return place }
            state = known
        case .inactive:
            state = "выключен"
        case .ghost(let waiting):
            state = unrecognized ? "не узнан" : waiting == nil ? "не подключён" : "ждём"
        }
        return sharesName ? "\(place) · \(state)" : state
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

    /// Что значит «через DisplayLink» — подсказка у подписи.
    static let displayLinkNote = "Картинку передаёт по USB программа DisplayLink Manager. После сна такой монитор включается позже — PANO подождёт."

    // MARK: Разрешение

    /// Разрешение: системный список (на листе — рисованная копия). Выбор ставит разрешение и сразу запоминает его вместе с положением
    /// мониторов набора — иначе «Возвращать после сна» вернуло бы прежнее. Погашен — почему, при наведении. Списка нет — просто размер.
    @ViewBuilder
    private var resolution: some View {
        let options = model.modeOptions[monitor.slot] ?? []
        if options.isEmpty {
            words(RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded())))
                .fixedSize()
                .padding(.top, 2)
        } else {
            PanoPopUp(
                items: options.map {
                    .init(id: $0.id, title: Self.modeTitle($0), short: RussianText.size($0.width, $0.height))
                },
                selection: options.first(where: \.isCurrent)?.id,
                accessibilityLabel: "Разрешение экрана \(monitor.name)",
                width: Self.resolutionWidth,
                onSelect: { id in model.perform(.setMode(monitor.slot, id)) }
            )
            .controlSize(.small)
            .disabled(model.activity != nil || !model.canSetMode)
            // Погашен — подсказка говорит почему (слой экранов всё равно отказал бы, а список отскакивал бы назад).
            .help(model.modeUnavailableReason ?? (monitor.link == .displayLink
                ? "Разрешение — список даёт DisplayLink Manager. Выбранное сразу запомнится"
                : "Разрешение — выбранное сразу запомнится"))
            .registerFrame("resolution.\(monitor.slot.rawValue)")
        }
    }

    /// Ширина списка разрешений: «2560×1600» и стрелки. По содержимому нельзя: системный список берёт ширину самого длинного пункта
    /// («1280×800 · Retina · по умолчанию», 261 pt) и распирал карточки.
    static let resolutionWidth: CGFloat = 98

    /// «2048×1280», «1280×800 · Retina · по умолчанию» — пункт открытого списка; на самой кнопке — только размер.
    static func modeTitle(_ option: DisplayModeOption) -> String {
        var title = RussianText.size(option.width, option.height)
        if option.isHiDPI { title += " · Retina" }
        if option.isDefault { title += " · по умолчанию" }
        return title
    }

    // MARK: Яркость

    static let dimmingNote = "Яркость — затемнение картинки: подсветкой самих мониторов программа управлять не может"

    /// Только у подключённого экрана: затемнять нечего, а ползунок, который нельзя двинуть, — лишний шум. Эта строка задаёт самый
    /// узкий модуль: системный ползунок с солнцами не сжимается уже ~150 pt (замер 21.10.2026), сетка это учитывает сама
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
            .controlSize(.small)
            .registerFrame("brightness.\(slot.rawValue)")
            .help(Self.dimmingNote)
            // Место — по самому широкому числу: ползунок не прыгает при смене «100 %» на «99 %», а число не сжимается в «10…».
            ZStack(alignment: .trailing) {
                Text("100 %").hidden()
                Text("\(value) %").contentTransition(.numericText())
            }
            .font(Typo.number(11, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }

    // MARK: Монитора нет

    /// Монитор не подключён или выключен: одной строкой — чьи окна и сколько их ждёт (вернутся вместе с ним; как — при наведении), и
    /// выключенный DisplayLink Manager, без которого монитор не появится вовсе.
    @ViewBuilder
    private var waiting: some View {
        let ghosts = model.canvas.ghosts.filter { $0.slot == monitor.slot }
        if !ghosts.isEmpty {
            var seen = Set<String>()
            let apps = ghosts.compactMap(\.bundleID).filter { seen.insert($0).inserted }.map { AppOnScreen(bundleID: $0) }
            HStack(spacing: 7) {
                AppIconRow(apps: apps, icons: model.icons, size: 18, limit: 5)
                Text(RussianText.windowsWaiting(ghosts.count))
                    .font(.system(size: 11))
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

    // MARK: Второй вход

    /// Второй вход монитора (тот же монитор ещё раз, через DisplayLink): окна на нём не видны. Яркости, разрешения и столов нет — это не
    /// отдельный монитор. Кнопки «Спрятать» и «Это другой монитор» — только когда наверху крупно сказано о другом: призыв на странице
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

    /// «Спрятать» (обычная кнопка: синяя на странице — наверху) и «Это другой монитор» тихой ссылкой; в узком модуле ссылка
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
}
