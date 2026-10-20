import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная страница одной колонкой: стол с действиями, «что изменится» (когда просили), карточки экранов, окна и события.
// Живое окно прокручивается; лист состояний (`ImageRenderer`) рисует `ScrollView` пустым, поэтому там — обычная колонка.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskContent: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 14) {
            DeskHero(model: model)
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
        .padding(.horizontal, 20)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .motion(Motion.appear, value: model.preview)
        if staticRender {
            column.frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView {
                column
            }
        }
    }
}
