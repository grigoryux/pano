import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Верх страницы. Слева крупно — одно: вопрос системы («Нужен доступ к окнам»), предложение взять прежние профили или что с выбранным
// профилем («Всё на месте», «2 окна не на месте»); ответы на вопрос — кнопкой и тихой ссылкой под текстом. Справа, на одном и том же месте
// при любом тексте, — «Запомнить» и «Вернуть» (рука промахивалась, когда они сдвигались) и «Возвращать после сна».
//
// Мышь над «Вернуть»: окна на макете ниже сами уезжают туда, куда встанут настоящие (через короткую паузу — пролёт мимо не опрашивает).
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskHeader: View {
    let model: AppModel

    var body: some View {
        let headline = model.headline
        HStack(alignment: .top, spacing: 24) {
            HeadlineView(model: model, headline: headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 10) {
                // Без выбранного профиля запоминать и возвращать не во что: запомнить — карточкой «Новый профиль».
                if model.activeArrangement != nil {
                    HeroButtons(model: model, main: headline.main)
                }
                AutoRestoreSwitch(model: model)
            }
            .fixedSize()
        }
        .motion(Motion.appear, value: headline)
        .accessibilityElement(children: .contain)
        .registerFrame("desk.header")
    }
}
