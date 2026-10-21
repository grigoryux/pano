import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Правая панель окна (расстановки, настройки, права) — родная боковая панель macOS (`.inspector`): в macOS 26 это стекло от
// края до края рядом со страницей, её ширину можно тянуть. Открывается значками в шапке, закрывается тем же значком, крестиком
// и Esc. Пока панель закрывается, она доигрывает последнюю панель, а не мигает главной страницей.
//
// ⚠️ Содержимое `.inspector` не видит окружения, поставленного на страницу ДО `.inspector` (замер DeskOS): всё нужное панели
// (заголовок не повторять, часовой пояс) ставится здесь, внутри.
// ═══════════════════════════════════════════════════════════════════════════════

struct InspectorPanel: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    /// Ширина панели: шире — лист прав и проверка записи не жмутся; уже — страница со столом остаётся главной.
    static let minWidth: CGFloat = 400
    static let idealWidth: CGFloat = 430
    static let maxWidth: CGFloat = 520

    var body: some View {
        let pane = model.inspectorPane
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(pane.title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { model.closeInspector() } label: {
                    Image(systemName: PanoIcon.close)
                        .font(.system(size: 16))
                }
                .buttonStyle(QuietIconButtonStyle())
                // Пока в строке открыт вопрос или поле имени, Esc отвечает «Отмена» им, а не закрывает панель.
                .keyboardShortcut(model.hasInlineQuestion ? nil : .cancelAction)
                .help("Закрыть")
                .accessibilityLabel("Закрыть")
                .registerFrame("inspector.close")
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .frame(height: 50)
            PaneView(pane: pane, model: model)
                .environment(\.inDrawer, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .registerFrame("inspector.root")
    }
}

/// Правая панель на листе состояний: настоящую боковую панель (`.inspector`, стекло от края до края) `ImageRenderer` не рисует,
/// поэтому — колонка той же ширины с подложкой-имитацией и тонкой границей слева.
struct StaticInspectorColumn: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        InspectorPanel(model: model)
            .frame(width: InspectorPanel.idealWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(scheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.42))
            .overlay(alignment: .leading) {
                Rectangle().fill(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)).frame(width: 1)
            }
    }
}
