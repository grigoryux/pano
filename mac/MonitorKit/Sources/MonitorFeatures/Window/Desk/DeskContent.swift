import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная страница одной колонкой, сверху вниз: что сейчас и главные действия (`DeskHeader`), «Профили» (`ProfilesBlock`), макет стола
// (`DeskStage`), модули мониторов (`ScreenCards`). В окне обычного размера всё видно сразу: макету достаётся вся высота, которую не заняли
// остальные (`DeskColumn`), — окно выше, и мониторы крупнее. Макет уже не ужать (маленькое окно, много мониторов) — страница прокручивается
// под шапкой с мягким краем.
// Меню «···» карточки профиля страница рисует поверх себя (`profileMenuHost`). Лист состояний (`ImageRenderer`) рисует `ScrollView` пустым,
// поэтому там — обычная колонка.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskContent: View {
    let model: AppModel
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        if staticRender {
            column(height: nil)
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        column(height: proxy.size.height)
                        if let banner = model.banner {
                            // Пока видно сообщение об итоге, под страницей — место по его высоте: сообщение плывёт поверх низа окна, и,
                            // прокрутив, последний модуль видно над ним. Само содержимое не сдвигается и макет не ужимается.
                            BannerToast(banner: banner, placeholder: true)
                                .padding(.bottom, 18)
                                .hidden()
                                .accessibilityHidden(true)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
    }

    /// - Parameter height: видимая высота страницы; `nil` — лист состояний, макет своей высоты.
    private func column(height: CGFloat?) -> some View {
        DeskColumn(height: height.map { $0 - Self.top - Self.bottom }) {
            DeskHeader(model: model)
            ProfilesBlock(model: model)
                .deskGap(22)
            DeskStage(model: model)
                .deskGap(20)
                .layoutValue(key: DeskColumn.TakesFreeHeight.self, value: true)
            ScreenCards(model: model)
                .deskGap(14)
        }
        .motion(Motion.appear, value: Shape(model))
        .padding(.top, Self.top)
        .padding(.horizontal, Metrics.pageMargin)
        .padding(.bottom, Self.bottom)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .profileMenuHost(model: model)
        .snapshotFlightHost(model: model)
    }

    private static let top: CGFloat = 10
    private static let bottom: CGFloat = 20

    /// От чего зависит высота частей страницы: сменилось — соседи съезжаются и расступаются плавно, а не перескакивают.
    private struct Shape: Equatable {
        var headline: DeskHeadline.Kind
        var hasAnswers: Bool
        var hasDetail: Bool
        var missing: Int
        var profiles: Int
        var monitors: Int

        @MainActor
        init(_ model: AppModel) {
            let headline = model.headline
            self.headline = headline.kind
            hasAnswers = headline.primary != nil || headline.secondary != nil
            hasDetail = headline.detail != nil
            missing = model.lastMissing.count
            profiles = model.arrangements.count
            monitors = model.canvas.monitors.count
        }
    }
}

/// Колонка страницы: у всех — своя высота, а один (макет) берёт, что осталось от видимой высоты окна, но не меньше своей наименьшей.
/// Обычная колонка в прокрутке даёт каждому «идеальную» высоту, и макет во всю ширину выталкивал модули мониторов за нижний край окна.
struct DeskColumn: Layout {
    /// Сколько высоты видно; `nil` — у всех своя.
    var height: CGFloat?

    /// Зазор над этим видом.
    struct GapAbove: LayoutValueKey {
        static let defaultValue: CGFloat = 0
    }

    struct TakesFreeHeight: LayoutValueKey {
        static let defaultValue = false
    }

    private func heights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        var heights = subviews.map { subview -> CGFloat in
            // Вид, которому нечего показать (модулей нет), зазора тоже не занимает — его высота ноль.
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        guard let height, let free = subviews.firstIndex(where: { $0[TakesFreeHeight.self] }) else { return heights }
        let others = heights.enumerated().filter { $0.offset != free }.reduce(0) { $0 + $1.element }
        let lowest = subviews[free].sizeThatFits(ProposedViewSize(width: width, height: 0)).height
        heights[free] = max(lowest, height - others - gaps(subviews, heights))
        return heights
    }

    private func gaps(_ subviews: Subviews, _ heights: [CGFloat]) -> CGFloat {
        zip(subviews, heights).reduce(0) { $0 + ($1.1 > 0 ? $1.0[GapAbove.self] : 0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 660
        let heights = heights(subviews, width: width)
        return CGSize(width: width, height: heights.reduce(0, +) + gaps(subviews, heights))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights(subviews, width: bounds.width)) {
            if height > 0 { y += subview[GapAbove.self] }
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

private extension View {
    func deskGap(_ gap: CGFloat) -> some View {
        layoutValue(key: DeskColumn.GapAbove.self, value: gap)
    }
}
