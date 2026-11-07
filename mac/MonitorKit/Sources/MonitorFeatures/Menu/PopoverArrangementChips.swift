import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки в панели из строки меню — те же капсулы, что в шапке окна (`ArrangementChipButton`): нажатие ставит всё, как в ней, по
// выбранной — то же, что «Вернуть»; у новых мониторов — капсулы прежних пунктиром (перенести и включить). Строкой с переносом, у каждой
// своя мягкая подложка (общей полосы-стекла здесь нет). Без «+» и «+N»: запомнить новую и переименовать — в окне.
// ═══════════════════════════════════════════════════════════════════════════════

struct PopoverArrangementChips: View {
    let model: AppModel

    var body: some View {
        if let strip = model.arrangementStrip, !strip.chips.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(strip.chips) { chip in
                    ArrangementChipButton(
                        model: model, chip: chip, strip: strip, place: .popover, width: ArrangementStripFit.chipWidth(chip.name),
                        frameID: "popover.arrangement.\(chip.id)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Расстановки")
        }
    }
}
