import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Крупная строка (`DeskHeadline`): значок состояния, само состояние в несколько слов, под ним — подпись с тихим «Отменить» у возврата и
// ответы на вопрос: главный — синей стеклянной кнопкой, второй — ссылкой рядом. Один вид у страницы и у панели из строки меню — разнится
// только размер.
// ═══════════════════════════════════════════════════════════════════════════════

struct HeadlineView: View {
    let model: AppModel
    let headline: DeskHeadline
    var place: HeadlinePlace = .page

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: isPage ? 10 : 8) {
            Image(systemName: headline.symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(headline.tone.palette)
                .contentTransition(.symbolEffect(.replace))
                // Место — по самому широкому значку (два монитора): слова стоят на одной линии при любом состоянии.
                .frame(width: isPage ? 36 : 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: isPage ? 5 : 3) {
                title
                    .accessibilityAddTraits(.isHeader)
                detail
                answers
            }
        }
        .registerFrame(blockID)
        .accessibilityElement(children: .contain)
    }

    // MARK: Размер

    private var isPage: Bool { place == .page }
    private var detailSize: CGFloat { isPage ? 13 : 12 }

    /// Круглые значки — в рост заголовка; у широких («монитор с восклицательным знаком») тот же кегль вдвое шире, им — мельче.
    private var symbolSize: CGFloat {
        let round = headline.symbol.contains("circle")
        return isPage ? (round ? 26 : 21) : (round ? 20 : 16)
    }

    // MARK: Части

    /// Крупно — пока влезает в строку; уже — мельче, самое длинное — в две строки.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            Text(headline.title).font(Typo.headline(isPage ? 28 : 20)).lineLimit(1)
            Text(headline.title).font(Typo.headline(isPage ? 24 : 17)).lineLimit(1)
            Text(headline.title).font(Typo.headline(isPage ? 21 : 16)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .contentTransition(.numericText())
        .modifier(OptionalFrame(id: textID))
    }

    /// Подпись; когда она о возврате и его можно отменить — с тихим «· Отменить».
    @ViewBuilder
    private var detail: some View {
        let text = headline.detail.map {
            Text($0)
                .font(.system(size: detailSize))
                .foregroundStyle(.secondary)
        }
        if canUndo {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    text?.lineLimit(1)
                    if text != nil {
                        Text("·").font(.system(size: detailSize)).foregroundStyle(.tertiary)
                    }
                    undo
                }
                VStack(alignment: .leading, spacing: 3) {
                    text?.fixedSize(horizontal: false, vertical: true)
                    undo
                }
            }
        } else {
            text?.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var undo: some View {
        UndoLink(model: model, tellsReturn: headline.tellsReturn, size: detailSize, frameID: isPage ? "action.undo" : "popover.undo")
    }

    /// На странице вернулись не все окна — «Отменить» стоит под списком «Не вернула N окон»; в панели списка нет.
    private var canUndo: Bool {
        headline.kind == .profile && model.presentation.offersUndo && (!isPage || model.lastMissing.isEmpty)
            && (model.availability.undo || model.activity == .undoing)
    }

    /// Ответы на вопрос: главный — синей кнопкой, второй — тихой ссылкой.
    @ViewBuilder
    private var answers: some View {
        if headline.primary != nil || headline.secondary != nil {
            HStack(alignment: .center, spacing: isPage ? 10 : 6) {
                if let primary = headline.primary {
                    Button(model.callToActionTitle(primary)) { model.perform(primary.command) }
                        .buttonStyle(.panoGlass(prominent: true))
                        .controlSize(.large)
                        .disabled(!isEnabled(primary))
                        .help(offerHint(model.carryOverHint ?? "Профили встанут на эти мониторы — окна не сдвинутся"))
                        .registerFrame(answerID(primary: true))
                }
                if let secondary = headline.secondary {
                    Button { model.perform(secondary.command) } label: {
                        Text(model.callToActionTitle(secondary))
                            .font(.system(size: detailSize, weight: .medium))
                    }
                    .buttonStyle(QuietLinkButtonStyle())
                    .disabled(!isEnabled(secondary))
                    .help(offerHint("Больше не предлагать — профили прежних мониторов останутся у них"))
                    .registerFrame(answerID(primary: false))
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
        guard isPage else { return "popover.status" }
        return switch headline.kind {
        case .question: "banner"
        case .offer: "profiles.offer"
        case .profile: "profiles.status"
        }
    }

    private var textID: String? { isPage && headline.kind == .question ? "banner.text" : nil }

    private func answerID(primary: Bool) -> String {
        guard isPage else { return primary ? "status.callToAction" : "status.secondaryAction" }
        return headline.kind == .offer
            ? (primary ? "profiles.offer.take" : "profiles.offer.decline")
            : (primary ? "banner.primary" : "banner.secondary")
    }
}
