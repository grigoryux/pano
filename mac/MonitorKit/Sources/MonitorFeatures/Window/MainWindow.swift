import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Единственное окно программы: слева панели (Сейчас, Профили, Права, Журнал, Настройки), справа выбранная.
// Окно открывается только действием владельца (пункт меню или повторный запуск программы). Внизу сообщение об итоге
// действия, сверху — полоса «Перезапустить», если поверх открытой программы поставили новую сборку.
//
// Боковая панель — свои строки, а не `List`/`NavigationSplitView`: они стоят на AppKit, и лист состояний
// (`ImageRenderer`) нарисовал бы их «запрещающим знаком».
// ═══════════════════════════════════════════════════════════════════════════════

public struct MainWindow: View {
    /// Идентификатор сцены окна.
    public static let sceneID = "main"

    private let model: AppModel
    @Environment(\.staticRender) private var staticRender

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model)
                .frame(width: 200)
            Rectangle()
                .fill(Palette.hairline)
                .frame(width: 1)
            VStack(spacing: 0) {
                if let update = model.installedUpdate {
                    UpdateBar(update: update, relaunching: model.relaunching) { model.perform(.relaunch) }
                }
                PaneView(pane: model.selectedPane, model: model)
                    .id(model.selectedPane)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) {
                if let banner = model.banner {
                    BannerToast(banner: banner, onDismiss: { model.dismissBanner() })
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .motion(Motion.appear, value: model.banner)
            .motion(Motion.appear, value: model.selectedPane)
        }
        .frame(minWidth: 800, minHeight: 540)
        .containerBackground(.thinMaterial, for: .window)
        .onAppear { if !staticRender { model.windowAppeared() } }
        .onDisappear { if !staticRender { model.windowDisappeared() } }
    }

}

/// Содержимое одной панели окна. Открыто наружу для листов состояний: они рисуют панели по отдельности.
public struct PaneView: View {
    private let pane: Pane
    private let model: AppModel

    public init(pane: Pane, model: AppModel) {
        self.pane = pane
        self.model = model
    }

    public var body: some View {
        switch pane {
        case .now: NowPane(model: model)
        case .profiles: ProfilesPane(model: model)
        case .permissions: PermissionsPane(model: model)
        case .journal: JournalPane(model: model)
        case .settings: SettingsPane(model: model)
        }
    }
}

// MARK: - Боковая панель

struct SidebarView: View {
    let model: AppModel

    var body: some View {
        let presentation = model.presentation
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Pane.allCases) { pane in
                SidebarRow(
                    pane: pane,
                    selected: model.selectedPane == pane,
                    attention: pane == .permissions && model.permissionNeedsAttention
                ) {
                    model.selectedPane = pane
                }
            }
            Spacer(minLength: 16)
            Button {
                model.selectedPane = .now
            } label: {
                StatusPill(presentation.compact, tone: presentation.tone.palette, symbol: presentation.symbol)
            }
            .buttonStyle(.plain)
            .help(presentation.help)
            .accessibilityLabel("Состояние: \(presentation.title)")
            .registerFrame("sidebar.status")
            .padding(.leading, 4)
        }
        .padding(12)
        .padding(.top, 6)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.035))
    }
}

private struct SidebarRow: View {
    let pane: Pane
    let selected: Bool
    let attention: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                Text(pane.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer(minLength: 4)
                if attention {
                    StateDot(Palette.orange)
                        .accessibilityLabel("Нужно внимание")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(shape.fill(selected ? Color.primary.opacity(0.09) : Color.clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .registerFrame("sidebar.\(pane.rawValue)")
    }
}

// MARK: - Полоса «Перезапустить»

private struct UpdateBar: View {
    let update: InstalledUpdate
    let relaunching: Bool
    let relaunch: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Palette.blue)
            Text(update.version.map { "Установлена версия \($0) — программа работает со старой" } ?? "Установлена новая версия — программа работает со старой")
                .font(Typo.row)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(relaunching ? "Перезапускаю…" : "Перезапустить", action: relaunch)
                .buttonStyle(GlassButtonStyle(.prominent))
                .disabled(relaunching)
                .registerFrame("update.relaunch")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Palette.blue.opacity(0.10))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
    }
}
