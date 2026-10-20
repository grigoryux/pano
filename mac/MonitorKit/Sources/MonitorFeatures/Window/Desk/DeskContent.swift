import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная страница одной колонкой: состояние и главные кнопки, стол (экраны с окнами открытого стола), «что изменится» (когда
// просили), карточки экранов (яркость и рабочие столы), окна и события. Живое окно прокручивается под шапкой с мягким краем;
// лист состояний (`ImageRenderer`) рисует `ScrollView` пустым, поэтому там — обычная колонка.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskContent: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 16) {
            DeskStatusRow(model: model)
            DeskPlate(model: model)
            if let preview = model.preview {
                PreviewCard(preview: preview, model: model)
                    .transition(.opacity)
            }
            ScreenCards(model: model)
            HStack(alignment: .top, spacing: 14) {
                WindowsCard(model: model)
                EventsCard(model: model)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Metrics.pageMargin)
        .padding(.top, staticRender ? 6 : 12)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .motion(Motion.appear, value: model.preview)
        if staticRender {
            column.frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView {
                column
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }
}
