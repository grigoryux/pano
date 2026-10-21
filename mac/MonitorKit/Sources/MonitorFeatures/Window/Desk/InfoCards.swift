import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточка внизу главной страницы: сколько окон запомнено и на скольких столах. Профили — за значком в шапке окна.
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
                    HintLine(text: "Без доступа PANO видит окна, но не может их двигать.", symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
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
        let desktops = Set(model.canvas.ghosts.compactMap(\.desktopID)).count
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
