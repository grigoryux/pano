import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Журнал»: что происходило при переподключениях, новые события сверху, по дням. Строки собирает
// `JournalPresenter`. Выделяемого текста нет нарочно: в окне тестов нажатие по такому тексту виснет.
// ═══════════════════════════════════════════════════════════════════════════════

struct JournalPane: View {
    let model: AppModel
    @Environment(\.timeZone) private var timeZone
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        let entries = Array(JournalPresenter.entries(from: model.journal).prefix(staticRender ? 14 : 200))
        PaneContainer(title: "Журнал", subtitle: "Что происходило при переподключениях экранов. Новые события сверху.") {
            if entries.isEmpty {
                emptyState
            } else {
                let all = rows(entries)
                RowGroup {
                    ForEach(Array(all.enumerated()), id: \.element.id) { index, row in
                        if index > 0, row.isEntry, all[index - 1].isEntry { GroupDivider(inset: 74) }
                        rowView(row)
                    }
                }
            }
            HintLine(text: "В журнале нет названий приложений и заголовков окон — только числа, флаги и причины.", symbol: "lock")
        }
    }

    // MARK: Строки с разделителями дней

    private struct Row: Identifiable {
        enum Kind {
            case day(String)
            case entry(JournalEntry)
        }

        var id: String
        var kind: Kind

        var isEntry: Bool {
            if case .entry = kind { return true }
            return false
        }
    }

    private func rows(_ entries: [JournalEntry]) -> [Row] {
        var result: [Row] = []
        var lastDay: String?
        for entry in entries {
            let day = RussianText.dayName(entry.time, now: model.now, timeZone: timeZone)
            if day != lastDay {
                result.append(Row(id: "day-\(day)-\(entry.id)", kind: .day(day)))
                lastDay = day
            }
            result.append(Row(id: "entry-\(entry.id)", kind: .entry(entry)))
        }
        return result
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row.kind {
        case .day(let name):
            Text(name)
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        case .entry(let entry):
            entryView(entry)
        }
    }

    private func entryView(_ entry: JournalEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(RussianText.clockWithSeconds(entry.time, timeZone: timeZone))
                .font(Typo.number(11, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Image(systemName: entry.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(entry.tone.palette)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.text)
                    .font(Typo.row)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = entry.detail {
                    Text(detail)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.neutral)
                Text("Журнал пока пуст")
                    .font(Typo.title)
                Text("Первые строки появятся, когда экраны переподключатся.")
                    .font(Typo.row.weight(.regular))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}
