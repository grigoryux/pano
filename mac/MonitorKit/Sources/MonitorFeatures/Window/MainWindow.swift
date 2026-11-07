import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Единственное окно программы — одна страница, как у DeskOS, но родная для macOS 26: стекло окна до самого верха, шапка —
// системная полоса инструментов в строке светофора (слово «pano», капсулы расстановок и значки), правая панель — системная боковая
// (`.inspector`).
// Расстановки, настройки и права открываются справа по значкам шапки и не уводят со страницы. Внизу — сообщение об итоге
// действия. Окно открывается только действием владельца (пункт панели из строки меню или повторный запуск программы).
//
// На листе состояний (`staticRender`) системные полоса, боковая панель и стекло не рисуются — их место занимают рисованные копии
// (`WindowHeaderRow`, `StaticInspectorColumn`, `StaticWindowGlass`).
// ═══════════════════════════════════════════════════════════════════════════════

public struct MainWindow: View {
    /// Идентификатор сцены окна.
    public static let sceneID = "main"
    /// Наименьшая ширина страницы (без правой панели): стол и четыре карточки экранов ещё читаются.
    public static let pageMinWidth: CGFloat = 660

    private let model: AppModel
    @Environment(\.staticRender) private var staticRender
    /// Ширина окна и страницы (без правой панели): по ним полоса инструментов решает, сколько капсул расстановок влезет.
    @State private var windowWidth: CGFloat = 1120
    @State private var pageWidth: CGFloat = 1120

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if staticRender {
            staticWindow
        } else {
            liveWindow
        }
    }

    /// Страница и сообщение об итоге поверх её низа (не поверх правой панели).
    private var page: some View {
        DeskContent(model: model)
            .frame(minWidth: Self.pageMinWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) {
                if let banner = model.banner {
                    BannerToast(banner: banner, onDismiss: { model.dismissBanner() })
                        .padding(.horizontal, 24)
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .motion(Motion.appear, value: model.banner)
    }

    private var liveWindow: some View {
        page
            .frame(minHeight: 560)
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { pageWidth = $0 }
            .background(WindowGlass(amount: model.settings.windowGlass))
            .inspector(isPresented: inspectorShown) {
                InspectorPanel(model: model)
                    .inspectorColumnWidth(min: InspectorPanel.minWidth, ideal: InspectorPanel.idealWidth, max: InspectorPanel.maxWidth)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { windowWidth = $0 }
            // Полоса — после боковой панели: так её кнопки остаются у правого края окна и при открытой панели.
            .toolbar { WindowToolbar(model: model, width: windowWidth, pageWidth: pageWidth) }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .onAppear { model.windowAppeared() }
            .onDisappear { model.windowDisappeared() }
    }

    private var staticWindow: some View {
        VStack(spacing: 0) {
            WindowHeaderRow(model: model)
            HStack(alignment: .top, spacing: 0) {
                page
                if model.selectedPane != .now {
                    StaticInspectorColumn(model: model)
                }
            }
        }
        .background(StaticWindowGlass(amount: model.settings.windowGlass))
        // Рисованное окно — один слой: тень, которую макет листа кладёт на окно, падает от окна целиком, а не от каждой плитки, окна
        // на плитке и карточки (без этого `.shadow` снаружи давал каждому из них широкую мягкую тень — «градиентные полосы» на листах).
        .compositingGroup()
    }

    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { model.selectedPane != .now },
            set: { shown in if !shown { model.closeInspector() } }
        )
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
        case .settings: SettingsPane(model: model)
        }
    }
}
