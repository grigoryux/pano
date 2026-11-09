import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная страница одной колонкой (владелец 09.11.2026), сверху вниз: полоса системного вопроса — только когда он есть
// (`SystemBannerView`); блок «Профили» (`ProfilesBlock`); «Сейчас на мониторах» — схема с окнами открытых столов (`CanvasSection`);
// «Мониторы» — карточки мониторов (яркость, разрешение, рабочие столы). Меню «···» карточки профиля страница рисует поверх себя
// (`profileMenuHost`). Живое окно прокручивается под шапкой с мягким краем; лист состояний (`ImageRenderer`) рисует `ScrollView`
// пустым, поэтому там — обычная колонка.
// Пока видно сообщение об итоге, внизу страницы — место под него: оно плывёт поверх низа окна и иначе закрывало бы последнюю карточку.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskContent: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 16) {
            if let banner = model.systemBanner {
                SystemBannerView(model: model, banner: banner)
                    .transition(.opacity)
            }
            ProfilesBlock(model: model)
            CanvasSection(model: model)
            MonitorsSection(model: model)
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
        .motion(Motion.appear, value: model.systemBanner == nil)
        .profileMenuHost(model: model)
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

/// «Мониторы»: карточки мониторов — мягкими вкладышами на подложке раздела.
struct MonitorsSection: View {
    let model: AppModel

    var body: some View {
        if !model.canvas.monitors.isEmpty {
            PageSection(title: "Мониторы") {
                ScreenCards(model: model)
                    .environment(\.insetCards, true)
            }
        }
    }
}
