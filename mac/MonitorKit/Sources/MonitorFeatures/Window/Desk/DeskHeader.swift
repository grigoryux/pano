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
                    HStack(spacing: 10) {
                        HeroButton(
                            model: model, command: .remember, title: "Запомнить", symbol: PanoIcon.remember, activity: .remembering,
                            prominent: headline.main == .remember)
                        HeroButton(
                            model: model, command: .restore, title: "Вернуть", symbol: PanoIcon.restore, activity: .restoringAll,
                            prominent: headline.main == .restore)
                            .onHover { inside in
                                if inside { model.beginReturnPreview() } else { model.endReturnPreview() }
                            }
                    }
                }
                AutoRestoreSwitch(model: model, compact: true)
            }
            .fixedSize()
        }
        .motion(Motion.appear, value: headline)
        .accessibilityElement(children: .contain)
        .registerFrame("desk.header")
    }
}

// MARK: - Крупная строка

private struct HeadlineView: View {
    let model: AppModel
    let headline: DeskHeadline

    /// Круглые значки — в рост заголовка; у широких («монитор с восклицательным знаком») тот же кегль вдвое шире, им — мельче.
    private var symbolSize: CGFloat { headline.symbol.contains("circle") ? 26 : 21 }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: headline.symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(headline.tone.palette)
                .contentTransition(.symbolEffect(.replace))
                // Место — по самому широкому значку (два монитора): слова стоят на одной линии при любом состоянии.
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                title
                    .accessibilityAddTraits(.isHeader)
                detail
                answers
            }
        }
        .modifier(OptionalFrame(id: blockID))
        .accessibilityElement(children: .contain)
    }

    /// Крупно — пока влезает в строку; узкое окно — мельче, самое узкое — в две строки.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            Text(headline.title).font(Typo.headline()).lineLimit(1)
            Text(headline.title).font(Typo.headline(24)).lineLimit(1)
            Text(headline.title).font(Typo.headline(21)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .contentTransition(.numericText())
        .modifier(OptionalFrame(id: textID))
    }

    /// Подпись; когда она о возврате и его можно отменить (а списка «Не вернула» нет — у него своя «Отменить»), — тихое «· Отменить».
    @ViewBuilder
    private var detail: some View {
        let text = headline.detail.map {
            Text($0)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        if canUndo {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    text?.lineLimit(1)
                    if text != nil {
                        Text("·").font(.system(size: 13)).foregroundStyle(.tertiary)
                    }
                    UndoLink(model: model)
                }
                VStack(alignment: .leading, spacing: 3) {
                    text?.fixedSize(horizontal: false, vertical: true)
                    UndoLink(model: model)
                }
            }
        } else {
            text?.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canUndo: Bool {
        headline.kind == .profile && model.presentation.offersUndo && model.lastMissing.isEmpty
            && (model.availability.undo || model.activity == .undoing)
    }

    /// Ответы на вопрос: главный — синей кнопкой, второй — тихой ссылкой.
    @ViewBuilder
    private var answers: some View {
        if headline.primary != nil || headline.secondary != nil {
            HStack(alignment: .center, spacing: 10) {
                if let primary = headline.primary {
                    Button(model.callToActionTitle(primary)) { model.perform(primary.command) }
                        .buttonStyle(.panoGlass(prominent: true))
                        .controlSize(.large)
                        .disabled(!isEnabled(primary))
                        .help(offerHint(model.carryOverHint ?? "Профили встанут на эти мониторы — окна не сдвинутся"))
                        .registerFrame(headline.kind == .offer ? "profiles.offer.take" : "banner.primary")
                }
                if let secondary = headline.secondary {
                    Button { model.perform(secondary.command) } label: {
                        Text(model.callToActionTitle(secondary))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(QuietLinkButtonStyle())
                    .disabled(!isEnabled(secondary))
                    .help(offerHint("Больше не предлагать — профили прежних мониторов останутся у них"))
                    .registerFrame(headline.kind == .offer ? "profiles.offer.decline" : "banner.secondary")
                }
            }
            .fixedSize()
            .padding(.top, 6)
        }
    }

    private func isEnabled(_ action: StatusCallToAction) -> Bool {
        guard model.activity == nil else { return false }
        if headline.kind == .offer { return action != headline.primary || model.canCarryOver }
        return model.availability.isEnabled(action.command)
    }

    private func offerHint(_ text: String) -> String {
        headline.kind == .offer ? text : ""
    }

    // MARK: Имена рамок для тестов

    private var blockID: String {
        switch headline.kind {
        case .question: "banner"
        case .offer: "profiles.offer"
        case .profile: "profiles.status"
        }
    }

    private var textID: String? { headline.kind == .question ? "banner.text" : nil }
}
