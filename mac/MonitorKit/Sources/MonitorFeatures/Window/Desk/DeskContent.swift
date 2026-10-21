import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная страница одной колонкой: состояние и главные кнопки, строка расстановок (с числом окон выбранной), стол (экраны с окнами
// открытого стола), «что изменится» (когда просили), карточки экранов (яркость, разрешение и рабочие столы). Живое окно
// прокручивается под шапкой с мягким краем; лист состояний (`ImageRenderer`) рисует `ScrollView` пустым, поэтому там — обычная колонка.
// Пока видно сообщение об итоге, внизу страницы — место под него: оно плывёт поверх низа окна и иначе закрывало бы последнюю карточку.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskContent: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 16) {
            DeskStatusRow(model: model)
            ArrangementChips(model: model)
            DeskPlate(model: model)
            if let preview = model.preview {
                PreviewCard(preview: preview, model: model)
                    .transition(.opacity)
            }
            ScreenCards(model: model)
            if let banner = model.banner {
                // Место под сообщение об итоге — по его настоящей высоте (та же ширина, тот же перенос): оно плывёт поверх низа окна
                // (на 18 pt выше края), а прокрутив до конца, последнюю карточку видно над ним, а не под ним.
                BannerToast(banner: banner, placeholder: true)
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Metrics.pageMargin)
        .padding(.top, staticRender ? 6 : 12)
        .padding(.bottom, model.banner != nil ? 18 : 28)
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
