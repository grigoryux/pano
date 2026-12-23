import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Шапка окна — системная полоса инструментов в строке светофора (как у DeskOS): слева слово «pano», справа «⚙» — «Настройки» правой
// панелью (владелец 09.11.2026: «тут только настройки вообще оставить можно»; значка «Права» и капсул профилей в шапке больше нет —
// доступ к окнам живёт строкой в «Настройках» и крупным вопросом наверху страницы, пока не выдан, профили — блоком на странице). «Перезапустить» появляется слева
// от «⚙», только когда поверх открытой программы поставили новую сборку. Стекло кнопок рисует сама macOS 26.
//
// Что в шапке — чистое описание `WindowToolbarSpec` (проверяется без экрана). Кнопки — отдельные виды, которые стоят и в
// настоящей полосе (`chrome: .system`, рисует система), и в рисованной строке `WindowHeaderRow` (`chrome: .drawn`): её рисуют
// листы состояний (настоящую полосу рисует система, листу её не видно) и тесты нажатий (у невидимого окна тестов без рамки
// полосы инструментов нет вовсе). Действие у обеих одно и то же.
// ═══════════════════════════════════════════════════════════════════════════════

/// Что стоит в шапке окна.
public struct WindowToolbarSpec: Sendable, Equatable {
    /// Подпись «Перезапустить» — только если поверх открытой программы поставили новую сборку.
    public var relaunch: String?
    /// Значки панелей справа, по порядку.
    public var panes: [Pane]
    /// Какая панель открыта справа (`nil` — ни одна).
    public var selected: Pane?

    public static let paneOrder: [Pane] = [.settings]

    public static func make(installedUpdate: InstalledUpdate?, selectedPane: Pane) -> WindowToolbarSpec {
        WindowToolbarSpec(
            relaunch: installedUpdate.map { _ in "Перезапустить" },
            panes: paneOrder,
            selected: selectedPane == .now ? nil : selectedPane
        )
    }
}

extension AppModel {
    public var toolbarSpec: WindowToolbarSpec {
        WindowToolbarSpec.make(installedUpdate: installedUpdate, selectedPane: selectedPane)
    }
}

/// Где стоит кнопка шапки: в настоящей полосе (рисует система) или в рисованной строке (листы и тесты).
enum ToolbarChrome {
    case system
    case drawn
}

// MARK: - Кнопки шапки

/// Значок панели справа: «Настройки». Повторное нажатие закрывает панель.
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
                    .frame(width: WindowHeaderRow.buttonSide, height: WindowHeaderRow.buttonSide)
                    .drawnToolbarGlass(selected: selected)
                    .contentShape(Circle())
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
                    .frame(height: WindowHeaderRow.buttonSide)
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

    var body: some ToolbarContent {
        let spec = model.toolbarSpec
        ToolbarItem(placement: .navigation) {
            // Поля сверху и снизу на выносной элемент «p»: он внутри рамки элемента полосы (не обрежется), а строчные по центру.
            PanoWordmark(xHeight: 14)
                .padding(.vertical, PanoWordmark.descender(xHeight: 14))
                .padding(.horizontal, 8)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible)
        if spec.relaunch != nil {
            ToolbarItem(placement: .primaryAction) {
                ToolbarRelaunchButton(model: model, chrome: .system)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            ForEach(spec.panes) { pane in
                ToolbarPaneButton(model: model, pane: pane, chrome: .system)
            }
        }
    }
}

// MARK: - Рисованная строка шапки

/// Рисованная копия шапки: листы состояний (настоящую полосу рисует система) и тесты нажатий (у невидимого окна тестов полосы
/// инструментов нет). Слева место под светофор и слово «pano», справа те же кнопки, что в настоящей полосе.
public struct WindowHeaderRow: View {
    private let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    /// Высота строки светофора у окна с полосой инструментов macOS 26. Все размеры шапки — замер настоящей полосы (24.12.2026): светофор
    /// кончается на 79, слово «pano» начинается со 104, круглая кнопка 36 стоит в 8 от края окна.
    public static let height: CGFloat = 52
    static let buttonSide: CGFloat = 36
    static let leading: CGFloat = 104
    static let trailing: CGFloat = 8
    static let gap: CGFloat = 12

    public var body: some View {
        let spec = model.toolbarSpec
        HStack(spacing: 0) {
            // Слева — светофор системы (на листе его рисует макет окна).
            PanoWordmark(xHeight: 14)
                .padding(.vertical, PanoWordmark.descender(xHeight: 14))
                .registerFrame("toolbar.wordmark")
            // Свободное место — за него окно тянут мышью.
            Spacer(minLength: 40)
            HStack(spacing: Self.gap) {
                if spec.relaunch != nil {
                    ToolbarRelaunchButton(model: model, chrome: .drawn)
                }
                ForEach(spec.panes) { pane in
                    ToolbarPaneButton(model: model, pane: pane, chrome: .drawn)
                }
            }
        }
        .padding(.leading, Self.leading)
        .padding(.trailing, Self.trailing)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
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
            // Дуги — круговые: у капсулы с непрерывными углами снимок слоёв рисует обводку с хвостами у краёв.
            .overlay(
                Capsule(style: .circular)
                    .strokeBorder(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false))
    }
}
