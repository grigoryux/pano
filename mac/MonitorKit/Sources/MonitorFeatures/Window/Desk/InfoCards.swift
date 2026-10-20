import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Две карточки внизу главной страницы: сколько окон запомнено (и на скольких столах) и последние события. Журнал целиком и
// профили — за значками в шапке окна.
// ═══════════════════════════════════════════════════════════════════════════════

/// «Окна»: сколько запомнено для этого набора экранов, на скольких столах, и что сейчас на экранах и на других столах.
struct WindowsCard: View {
    let model: AppModel

    var body: some View {
        let counts = model.windowState.counts
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Окна")
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    BigNumber("\(counts.saved)", unit: savedUnit(counts.saved), size: 30)
                    Spacer(minLength: 0)
                }
                if let line = nowLine {
                    Text(line)
                        .font(.system(size: 12))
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

    /// «запомнено на 3 столах»: столы записей известны только у записей со столом.
    private func savedUnit(_ saved: Int) -> String {
        guard saved > 0 else { return "запомнено" }
        let desktops = Set(model.canvas.ghosts.compactMap { ghost in ghost.desktopID.map { "\(ghost.slot.rawValue)/\($0)" } }).count
        guard desktops > 1 else { return "запомнено для этого набора" }
        return "запомнено на \(desktops) \(RussianText.plural(desktops, one: "столе", few: "столах", many: "столах"))"
    }

    /// Что сейчас: окна на открытых столах и на других столах (когда столы известны), иначе — сколько окон видит программа.
    private var nowLine: String? {
        let desks = model.canvas.desks
        guard desks.source != .none, !desks.screens.isEmpty else { return model.windowState.counts.caption }
        let here = desks.screens.reduce(0) { $0 + $1.currentWindows }
        let elsewhere = desks.screens.reduce(0) { $0 + $1.elsewhereWindows }
        guard here + elsewhere > 0 else { return nil }
        return elsewhere == 0
            ? "Сейчас на экранах \(RussianText.windows(here))"
            : "Сейчас на экранах \(RussianText.windows(here)), на других столах — \(elsewhere)"
    }
}

/// «События»: последние строки журнала по-русски, свежие сверху.
struct EventsCard: View {
    let model: AppModel

    private static let shown = 4

    var body: some View {
        let entries = Array(JournalPresenter.entries(from: model.journal).prefix(Self.shown))
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("События")
                        .font(Typo.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button("Весь журнал") { model.selectedPane = .journal }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(QuietLinkButtonStyle())
                        .registerFrame("events.all")
                }
                if entries.isEmpty {
                    Text("Событий пока нет")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: entry.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(entry.tone.palette)
                                    .frame(width: 14)
                                Text(entry.text)
                                    .font(.system(size: 12))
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
