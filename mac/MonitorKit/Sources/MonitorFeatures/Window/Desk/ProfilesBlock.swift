import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// «Профили» — всё о профилях в одном месте наверху страницы (владелец 09.11.2026: «эта фича щас в трёх местах вместо одного нормально
// понятно реализованного блока»): карточки с картинкой стола — нажатие включает профиль, «···» — его действия, последняя — «Новый
// профиль»; ряд с переносом. После «Вернуть» или нажатия на карточку, если вернулись не все окна, под ними — список «Не вернула N окон»:
// значок и имя программы, причина словами, «Отменить — поставить окна, как было до «Вернуть»» и «Скрыть».
// Что с выбранным профилем и предложение взять прежние — крупно наверху (`DeskHeader`).
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfilesBlock: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Профили")
            ProfileGrid {
                ForEach(model.arrangements) { item in
                    ProfileCard(model: model, item: item)
                        .transition(.opacity)
                }
                NewProfileCard(model: model)
            }
            .motion(Motion.glide, value: model.arrangements.map(\.id))
            .profileRing(selected: model.activeArrangement?.id)
            .registerFrame("profiles.cards")
            if !model.lastMissing.isEmpty {
                MissingWindowsList(model: model)
                    .padding(.top, 4)
                    .transition(.opacity)
            }
        }
        .motion(Motion.appear, value: model.lastMissing.isEmpty)
        .accessibilityElement(children: .contain)
        .registerFrame("profiles.block")
    }
}

// MARK: - «Не вернула N окон»

/// Какие окна «Вернуть» не поставил и почему: значок и имя программы из системы, сколько окон, если больше одного, и причина словами — что
/// будет дальше. Справа сверху — «Отменить — поставить окна, как было до «Вернуть»» и «Скрыть».
private struct MissingWindowsList: View {
    let model: AppModel

    var body: some View {
        let rows = MissingWindowsPresenter.rows(model.lastMissing, autoRestore: model.settings.autoRestore)
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    title
                    Spacer(minLength: 0)
                    undo
                    hide
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        title
                        Spacer(minLength: 0)
                        hide
                    }
                    undo
                }
            }
            MissingRows {
                ForEach(rows) { row in
                    MissingWindowLine(row: row, icons: model.icons)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 13)
        .plate()
        .accessibilityElement(children: .contain)
        .registerFrame("missing.list")
    }

    private var title: some View {
        Text(MissingWindowsPresenter.title(model.lastMissing) ?? "")
            .font(.system(size: 13, weight: .semibold))
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var hide: some View {
        Button { model.dismissLastMissing() } label: {
            Text(MissingWindowsPresenter.hide)
                .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(QuietLinkButtonStyle())
        .fixedSize()
        .help("Свернуть список")
        .registerFrame("missing.hide")
    }

    private var undo: some View {
        let busy = model.activity == .undoing
        let enabled = model.availability.undo && (model.activity == nil || busy)
        return Button { model.perform(.undo) } label: {
            Text(busy ? Activity.undoing.title : MissingWindowsPresenter.undo)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(enabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(enabled ? "Вернуть окна, как стояли до этого возврата" : "Отменять нечего")
        .registerFrame("missing.undo")
    }
}

/// Строки списка: в широком окне — в две колонки (читаются слева направо), иначе в одну. Список временный, и макету под ним нужно место.
private struct MissingRows: Layout {
    /// Причина («окно на рабочем столе 2: встанет само, когда перейдёте туда») помещается в одну строку.
    private static let columnWidth: CGFloat = 400
    private static let spacing: CGFloat = 20
    private static let rowSpacing: CGFloat = 9

    private func columns(_ width: CGFloat, count: Int) -> Int {
        count > 1 && width >= Self.columnWidth * 2 + Self.spacing ? 2 : 1
    }

    private func cell(_ width: CGFloat, columns: Int) -> CGFloat {
        (width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func rowHeights(_ subviews: Subviews, columns: Int, cell: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.columnWidth
        let columns = columns(width, count: subviews.count)
        let heights = rowHeights(subviews, columns: columns, cell: cell(width, columns: columns))
        return CGSize(width: width, height: heights.reduce(0, +) + Self.rowSpacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(bounds.width, count: subviews.count)
        let cell = cell(bounds.width, columns: columns)
        var y = bounds.minY
        for (row, height) in rowHeights(subviews, columns: columns, cell: cell).enumerated() {
            for (column, index) in (row * columns..<min((row + 1) * columns, subviews.count)).enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + Self.spacing), y: y), proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + Self.rowSpacing
        }
    }
}

/// Строка списка: настоящий значок программы, имя («Программа», если система его не знает) и «· 2 окна», под ними — причина.
private struct MissingWindowLine: View {
    let row: MissingWindowRow
    let icons: any AppIconProviding

    var body: some View {
        let name = MissingWindowsPresenter.appName(icons.name(forBundleID: row.bundleID))
        let count = row.count.map { " · \($0)" } ?? ""
        HStack(alignment: .center, spacing: 10) {
            AppIconView(bundleID: row.bundleID, size: 28, icons: icons)
                .registerFrame("missing.icon.\(row.id)")
            VStack(alignment: .leading, spacing: 1) {
                Text("\(Text(name).fontWeight(.medium))\(Text(count).foregroundStyle(.secondary))")
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(row.reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name)\(count): \(row.reason)")
        .registerFrame("missing.row.\(row.id)")
    }
}
