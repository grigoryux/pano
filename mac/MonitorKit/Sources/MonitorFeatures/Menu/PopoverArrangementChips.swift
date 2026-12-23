import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// «Профили» в панели из строки меню — компактными капсулами с именами (владелец 09.11.2026): нажатие — профиль целиком (как карточка в
// окне), по выбранному — то же, что «Вернуть». Строкой с переносом, у каждой своя мягкая подложка; выбрали другой — цвет переезжает к нему,
// как кольцо у карточек. Без «Новый профиль», меню «···» и предложения взять профили прежних мониторов: это — в окне. Что сказать при
// наведении и озвучке — то же решение, что у карточки (`ProfileLook`).
// ═══════════════════════════════════════════════════════════════════════════════

struct PopoverArrangementChips: View {
    let model: AppModel
    @Namespace private var selection

    var body: some View {
        let items = model.arrangements
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Профили")
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(items) { item in
                        PopoverProfileChip(model: model, item: item, selection: selection)
                    }
                }
                .motion(Motion.glide, value: items.first(where: \.isActive)?.id)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Профили")
        }
    }
}

/// Капсула профиля: «✓» у выбранного, «…» у занятого, имя (длинное — с многоточием, капсула не шире 150 pt).
private struct PopoverProfileChip: View {
    let model: AppModel
    let item: ArrangementInfo
    let selection: Namespace.ID

    static let maximumWidth: CGFloat = 150

    var body: some View {
        let look = ProfileLook.make(
            item: item, canApply: model.canApplyArrangement, hint: model.applyArrangementHint, applying: model.applyingArrangement,
            activity: model.activity)
        Button {
            model.perform(.applyArrangement(item.id))
        } label: {
            HStack(spacing: 4) {
                if look.busy {
                    Image(systemName: PanoIcon.busy).font(.system(size: 10, weight: .bold))
                } else if look.selected {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                }
                Text(item.name)
                    .font(.system(size: 12, weight: look.selected ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(look.selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .frame(maxWidth: Self.maximumWidth)
            .fixedSize()
        }
        .buttonStyle(ChipStyle(selected: look.selected, busy: look.busy, selection: selection))
        .disabled(!look.enabled)
        .help(look.help)
        .accessibilityLabel(look.accessibilityLabel)
        .accessibilityAddTraits(look.selected ? .isSelected : [])
        .registerFrame("popover.arrangement.\(item.id)")
    }
}

/// Капсула: мягкая заливка (у выбранной — цветом акцента), при наведении и нажатии — плотнее; недоступная — полупрозрачная, занятая —
/// нет: она работает.
private struct ChipStyle: ButtonStyle {
    let selected: Bool
    let busy: Bool
    let selection: Namespace.ID

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, selected: selected, busy: busy, selection: selection)
    }
}

private struct ChipBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let busy: Bool
    let selection: Namespace.ID
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let lift = configuration.isPressed ? 0.08 : (hovering && isEnabled ? 0.04 : 0)
        configuration.label
            .background {
                ZStack {
                    Capsule().fill(Color.primary.opacity(selected ? 0 : 0.06 + lift))
                    if selected {
                        Capsule().fill(Color.accentColor.opacity(0.16 + lift))
                            .matchedGeometryEffect(id: "выбранный", in: selection)
                    }
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled || busy ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}
