import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Шапка окна — системная полоса инструментов в строке светофора (как у DeskOS): слева слово «pano» и сразу за ним капсулы расстановок
// (`ToolbarArrangements`: сколько влезет — считает `ArrangementStripFit`), справа отдельной стеклянной кнопкой «Права», за ней капсула
// «Расстановки · Настройки». «Перезапустить» появляется слева от них, только когда поверх открытой программы поставили новую сборку.
// Стекло кнопок рисует сама macOS 26.
//
// Что в шапке — чистое описание `WindowToolbarSpec` (проверяется без экрана). Кнопки — отдельные виды, которые стоят и в
// настоящей полосе (`chrome: .system`, рисует система), и в рисованной строке `WindowHeaderRow` (`chrome: .drawn`): её рисуют
// листы состояний (настоящую полосу рисует система, листу её не видно) и тесты нажатий (у невидимого окна тестов без рамки
// полосы инструментов нет вовсе). Действие у обеих одно и то же.
// ═══════════════════════════════════════════════════════════════════════════════

/// Что стоит в шапке окна.
public struct WindowToolbarSpec: Sendable, Equatable {
    public enum Access: Sendable, Equatable {
        /// Доступ выдан: тихий значок.
        case granted
        /// Нужен доступ (не выдан или выдан прежней сборке): заметная оранжевая кнопка с подписью.
        case needsAttention
        /// Ещё не проверено.
        case unknown
    }

    /// Подпись «Перезапустить» — только если поверх открытой программы поставили новую сборку.
    public var relaunch: String?
    public var access: Access
    /// Значки панелей справа, по порядку.
    public var panes: [Pane]
    /// Какая панель открыта справа (`nil` — ни одна).
    public var selected: Pane?
    /// Капсулы расстановок слева, сразу после «pano»; `nil` — капсул нет.
    public var arrangements: ArrangementStrip?

    public static let paneOrder: [Pane] = [.profiles, .settings]

    public static func make(
        permission: PermissionState, installedUpdate: InstalledUpdate?, selectedPane: Pane, arrangements: ArrangementStrip? = nil
    ) -> WindowToolbarSpec {
        let access: Access = switch permission {
        case .granted: .granted
        case .notGranted, .grantedToEarlierBuild: .needsAttention
        case .unknown: .unknown
        }
        return WindowToolbarSpec(
            relaunch: installedUpdate.map { _ in "Перезапустить" },
            access: access,
            panes: paneOrder,
            selected: selectedPane == .now ? nil : selectedPane,
            arrangements: arrangements
        )
    }
}

/// Капсулы расстановок в шапке окна — чистое описание (виды рисуют его в настоящей полосе, в её копии для листов и тестов и в панели из
/// строки меню). Расстановки этого набора мониторов (`.current`): нажатие ставит всё, как в ней, по выбранной — то же, что «Вернуть»;
/// в конце — «+» (запомнить как новую; можно ли нажать — `AppModel.canSaveNewArrangement`). У новых мониторов своих нет, а у прежних
/// есть (`.predecessor`) — их серые капсулы: нажатие переносит все и включает нажатую; «+» нет.
public struct ArrangementStrip: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// Расстановки подключённого набора.
        case current
        /// Расстановки прежних мониторов (набор `setID`), которые ещё не перенесены.
        case predecessor(setID: String)
    }

    public struct Chip: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        /// Выбрана (у прежних мониторов — была выбрана там: её возьмёт «Перенести»).
        public var isActive: Bool
        /// Сколько окон и на скольких столах (`nil` — столы неизвестны): для подсказки, не для строки.
        public var windows: Int
        public var desktops: Int?
        /// Что делает нажатие.
        public var command: AppCommand

        public init(id: String, name: String, isActive: Bool, windows: Int, desktops: Int?, command: AppCommand) {
            self.id = id
            self.name = name
            self.isActive = isActive
            self.windows = windows
            self.desktops = desktops
            self.command = command
        }
    }

    public var source: Source
    public var chips: [Chip]
    /// В конце — «+» (только у расстановок подключённого набора).
    public var offersNew: Bool
    /// Капсулы можно нажать сейчас (доступно и ничего другого не идёт). Занятая капсула — `AppModel.applyingArrangement`.
    public var enabled: Bool
    /// Почему нельзя (подсказка при наведении); `nil` — можно или ждём своего же действия.
    public var hint: String?

    public init(source: Source, chips: [Chip], offersNew: Bool, enabled: Bool, hint: String?) {
        self.source = source
        self.chips = chips
        self.offersNew = offersNew
        self.enabled = enabled
        self.hint = hint
    }
}

extension ArrangementStrip.Chip {
    /// «6 окон на 2 столах» — для подсказки капсулы.
    public var summary: String { ArrangementInfo.summary(windows: windows, desktops: desktops) }
}

extension ArrangementInfo {
    /// «9 окон на 4 столах» (подсказка капсулы и строка расстановки в правой панели).
    public var summary: String { Self.summary(windows: windowCount, desktops: desktops) }

    /// «9 окон на 4 столах»; столы неизвестны или стол один — только окна.
    public static func summary(windows: Int, desktops: Int?) -> String {
        var text = RussianText.windows(windows)
        if let desktops, desktops > 1 {
            text += " на \(desktops) \(RussianText.plural(desktops, one: "столе", few: "столах", many: "столах"))"
        }
        return text
    }
}

extension AppModel {
    public var toolbarSpec: WindowToolbarSpec {
        WindowToolbarSpec.make(
            permission: permission, installedUpdate: installedUpdate, selectedPane: selectedPane, arrangements: arrangementStrip)
    }
}

/// Где стоит кнопка шапки: в настоящей полосе (рисует система) или в рисованной строке (листы и тесты).
enum ToolbarChrome {
    case system
    case drawn
}

// MARK: - Кнопки шапки

/// «Права»: знак Универсального доступа. Нужен доступ — обычная кнопка шапки с подписью «Нужен доступ», значок и текст оранжевые
/// (тёмный оранжевый в светлой теме, светлый — в тёмной: контраст с подложкой ≥ 4,5:1). Белое на оранжевом (`.borderedProminent`
/// с оранжевым оттенком) читалось плохо: 2,0:1 в тёмной теме и 2,8:1 в светлой (проверка дизайна 21.10.2026).
struct ToolbarAccessButton: View {
    let model: AppModel
    let chrome: ToolbarChrome

    var body: some View {
        let spec = model.toolbarSpec
        let attention = spec.access == .needsAttention
        let selected = spec.selected == .permissions
        let help = attention ? "Нужен доступ к окнам — открыть «Права»" : "Права"
        switch chrome {
        case .system:
            if attention {
                Button { model.togglePane(.permissions) } label: {
                    AccessAttentionLabel()
                }
                .help(help)
            } else {
                Toggle(isOn: Binding(get: { selected }, set: { _ in model.togglePane(.permissions) })) {
                    Label("Права", systemImage: PanoIcon.access)
                }
                .toggleStyle(.button)
                .help(help)
            }
        case .drawn:
            Button { model.togglePane(.permissions) } label: {
                if attention {
                    AccessAttentionLabel()
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .drawnToolbarGlass(selected: selected)
                        .contentShape(Capsule())
                } else {
                    Image(systemName: PanoIcon.access)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        .frame(width: 40, height: 34)
                        .drawnToolbarGlass(selected: selected)
                }
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
            .registerFrame("toolbar.access")
        }
    }
}

/// «Нужен доступ»: значок и текст оранжевым для текста (`Palette.orangeText`) — цвет стоит у самих значка и текста, поэтому стиль
/// кнопки шапки его не перекрашивает.
struct AccessAttentionLabel: View {
    /// Подпись кнопки — по ней же полоса расстановок считает, сколько места занято справа.
    static let title = "Нужен доступ"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: PanoIcon.access)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.orangeText)
            Text(Self.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.orangeText)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Значок панели справа: «Расстановки», «Настройки». Повторное нажатие закрывает панель.
struct ToolbarPaneButton: View {
    let model: AppModel
    let pane: Pane
    let chrome: ToolbarChrome

    var body: some View {
        let selected = model.toolbarSpec.selected == pane
        switch chrome {
        case .system:
            Toggle(isOn: Binding(get: { selected }, set: { _ in model.togglePane(pane) })) {
                Label(pane.title, systemImage: pane.symbol)
            }
            .toggleStyle(.button)
            .help(pane.title)
        case .drawn:
            Button { model.togglePane(pane) } label: {
                Image(systemName: pane.symbol)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                    .frame(width: 40, height: 34)
                    .background(Capsule().fill(Color.primary.opacity(selected ? 0.10 : 0)).padding(3))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(pane.title)
            .accessibilityLabel(pane.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .registerFrame("toolbar.pane.\(pane.rawValue)")
        }
    }
}

/// «Перезапустить»: поверх открытой программы поставили новую сборку.
struct ToolbarRelaunchButton: View {
    let model: AppModel
    let chrome: ToolbarChrome

    var body: some View {
        let title = model.relaunching ? "Перезапускаю…" : (model.toolbarSpec.relaunch ?? "Перезапустить")
        let help = model.installedUpdate?.version.map { "Стоит версия \($0) — перезапустите, чтобы она заработала" }
            ?? "Стоит новая версия — перезапустите, чтобы она заработала"
        switch chrome {
        case .system:
            Button { model.perform(.relaunch) } label: {
                Label(title, systemImage: PanoIcon.relaunch)
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.relaunching)
            .help(help)
        case .drawn:
            Button { model.perform(.relaunch) } label: {
                Label(title, systemImage: PanoIcon.relaunch)
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(.plain)
            .disabled(model.relaunching)
            .help(help)
            .registerFrame("toolbar.relaunch")
        }
    }
}

// MARK: - Настоящая полоса инструментов

/// Содержимое системной полосы инструментов окна.
struct WindowToolbar: ToolbarContent {
    let model: AppModel
    /// Ширина окна и страницы (окно без правой панели) — из `MainWindow`: по ним `ArrangementStripFit` решает, сколько капсул
    /// расстановок влезет (у системной полосы нет приоритета видимости — лишнее она унесла бы в меню «»», вместе с «Настройками»).
    let width: CGFloat
    let pageWidth: CGFloat

    var body: some ToolbarContent {
        let spec = model.toolbarSpec
        let fit = ArrangementStripFit.layout(strip: spec.arrangements, windowWidth: width, pageWidth: pageWidth, spec: spec, chrome: .system)
        ToolbarItem(placement: .navigation) {
            // Поля сверху и снизу на выносной элемент «p»: он внутри рамки элемента полосы (не обрежется), а строчные по центру.
            PanoWordmark(xHeight: 14)
                .padding(.vertical, PanoWordmark.descender(xHeight: 14))
                .padding(.horizontal, 8)
        }
        .sharedBackgroundVisibility(.hidden)
        // Капсулы расстановок — сразу за «pano»; не влезает даже выбранная — полосы нет (значок «Расстановки» справа остаётся).
        if !fit.collapsed {
            ToolbarSpacer(.fixed, placement: .navigation)
            ToolbarItem(placement: .navigation) {
                ToolbarArrangements(model: model, chrome: .system, fit: fit)
                    .fixedSize()
            }
        }
        ToolbarSpacer(.flexible)
        if spec.relaunch != nil {
            ToolbarItem(placement: .primaryAction) {
                ToolbarRelaunchButton(model: model, chrome: .system)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        // «Права» — своей стеклянной кнопкой: это состояние, а не раздел.
        ToolbarItem(placement: .primaryAction) {
            ToolbarAccessButton(model: model, chrome: .system)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            ForEach(spec.panes) { pane in
                ToolbarPaneButton(model: model, pane: pane, chrome: .system)
            }
        }
    }
}

// MARK: - Рисованная строка шапки

/// Рисованная копия шапки: листы состояний (настоящую полосу рисует система) и тесты нажатий (у невидимого окна тестов полосы
/// инструментов нет). Слева место под светофор, слово «pano» и капсулы расстановок, справа те же кнопки, что в настоящей полосе.
/// Ширину строки даёт `GeometryReader` (листы рисуют его за один проход); страница — строка без правой панели, когда та открыта.
public struct WindowHeaderRow: View {
    private let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    /// Высота строки светофора у окна с полосой инструментов macOS 26.
    public static let height: CGFloat = 52

    public var body: some View {
        GeometryReader { proxy in
            row(width: proxy.size.width)
        }
        .frame(height: Self.height)
    }

    private func row(width: CGFloat) -> some View {
        let spec = model.toolbarSpec
        let page = model.selectedPane == .now ? width : width - InspectorPanel.idealWidth
        let fit = ArrangementStripFit.layout(strip: spec.arrangements, windowWidth: width, pageWidth: page, spec: spec)
        return HStack(spacing: 0) {
            // Светофор системы (на листе его рисует макет окна).
            Color.clear.frame(width: ArrangementStripFit.trafficLights, height: 1)
            PanoWordmark(xHeight: 14)
                .padding(.vertical, PanoWordmark.descender(xHeight: 14))
                .registerFrame("toolbar.wordmark")
                .padding(.leading, ArrangementStripFit.gap)
            if !fit.collapsed {
                ToolbarArrangements(model: model, chrome: .drawn, fit: fit)
                    .fixedSize()
                    .padding(.leading, ArrangementStripFit.gap)
            }
            // Свободное место — за него окно тянут мышью.
            Spacer(minLength: ArrangementStripFit.dragGap)
            HStack(spacing: ArrangementStripFit.gap) {
                if spec.relaunch != nil {
                    ToolbarRelaunchButton(model: model, chrome: .drawn)
                }
                ToolbarAccessButton(model: model, chrome: .drawn)
                HStack(spacing: 0) {
                    ForEach(spec.panes) { pane in
                        ToolbarPaneButton(model: model, pane: pane, chrome: .drawn)
                    }
                }
                .drawnToolbarGlass(selected: false)
            }
        }
        .padding(.horizontal, ArrangementStripFit.edgePadding)
        .frame(width: width, height: Self.height)
    }
}

extension View {
    /// Рисованная капсула стекла полосы инструментов (листы и тесты): ровная заливка и тонкий край, без градиентов.
    func drawnToolbarGlass(selected: Bool) -> some View {
        modifier(DrawnToolbarGlass(selected: selected))
    }
}

private struct DrawnToolbarGlass: ViewModifier {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background(Capsule().fill(dark ? Color.white.opacity(selected ? 0.16 : 0.10) : Color.white.opacity(selected ? 0.9 : 0.7)))
            .overlay(Capsule().strokeBorder(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
    }
}
