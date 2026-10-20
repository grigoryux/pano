import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Единственное окно программы — одна страница, как у DeskOS: сверху имя и капсула значков, ниже стол с двумя главными кнопками,
// карточки экранов (яркость и приложения), окна и события. Профили, журнал, настройки и права открываются справа поверх страницы
// (значки в углу), а не уводят с неё. Окно открывается только действием владельца (пункт меню или повторный запуск программы).
// Внизу сообщение об итоге действия, сверху — полоса «Перезапустить», если поверх открытой программы поставили новую сборку.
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
        VStack(spacing: 0) {
            if let update = model.installedUpdate {
                UpdateBar(update: update, relaunching: model.relaunching) { model.perform(.relaunch) }
            }
            DeskHeader(model: model)
                .modifier(WindowDragArea(enabled: !staticRender))
            // Ящик лежит под верхней строкой: значки в углу остаются на виду и переключают разделы, не закрывая ящик.
            DeskContent(model: model)
                .overlay { DrawerLayer(model: model) }
        }
        .frame(minWidth: 860, minHeight: 620)
        .overlay(alignment: .bottom) {
            if let banner = model.banner {
                BannerToast(banner: banner, onDismiss: { model.dismissBanner() })
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(Motion.appear, value: model.banner)
        .motion(Motion.appear, value: model.selectedPane)
        .containerBackground(.thinMaterial, for: .window)
        .onAppear { if !staticRender { model.windowAppeared() } }
        .onDisappear { if !staticRender { model.windowDisappeared() } }
    }
}

/// Окно двигается за верхнюю строку (полосы заголовка у него нет). Жест лежит ПОД строкой, а не на ней: кнопки и значки сверху получают
/// свои нажатия первыми, а за пустое место строки окно тянется. На листах состояний жеста нет.
private struct WindowDragArea: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.background {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(WindowDragGesture())
            }
        } else {
            content
        }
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
        case .now: DeskContent(model: model)
        case .profiles: ProfilesPane(model: model)
        case .permissions: PermissionsPane(model: model)
        case .journal: JournalPane(model: model)
        case .settings: SettingsPane(model: model)
        }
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
