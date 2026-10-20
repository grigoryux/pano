import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Две карточки внизу главной страницы: сколько окон записано и видно, и последние события. Журнал целиком и профили — за
// значками в углу окна.
// ═══════════════════════════════════════════════════════════════════════════════

/// «Окна»: сколько записано для этого набора экранов и сколько программа сейчас видит.
struct WindowsCard: View {
    let model: AppModel

    var body: some View {
        let counts = model.windowState.counts
        Card(padding: 16, radius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Окна")
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    BigNumber("\(counts.saved)", unit: counts.saved == 0 ? "записано" : "записано для этого набора", size: 34)
                    Spacer(minLength: 0)
                }
                if let caption = counts.caption {
                    Text(caption)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.permissionNeedsAttention {
                    HintLine(text: "Без доступа окна не видны и не возвращаются.", symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
                } else if counts.saved == 0 {
                    HintLine(text: "Расставьте окна как нужно и нажмите «Запомнить».")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// «События»: последние строки журнала по-русски, свежие сверху.
struct EventsCard: View {
    let model: AppModel

    private static let shown = 4

    var body: some View {
        let entries = Array(JournalPresenter.entries(from: model.journal).prefix(Self.shown))
        Card(padding: 16, radius: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("События")
                        .font(Typo.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button {
                        model.selectedPane = .journal
                    } label: {
                        Text("Весь журнал")
                            .font(Typo.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .registerFrame("events.all")
                }
                if entries.isEmpty {
                    Text("Событий пока нет")
                        .font(Typo.row.weight(.regular))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                StateDot(entry.tone.palette, size: 7)
                                Text(entry.text)
                                    .font(Typo.row.weight(.regular))
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(RussianText.clock(entry.time, timeZone: model.timeZone))
                                    .font(Typo.number(11, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
