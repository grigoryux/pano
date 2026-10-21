import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки подключённого набора экранов — строкой капсул на главной странице и в панели из строки меню: выбранная залита
// цветом акцента, другая включается одним нажатием (выбрать и сразу вернуть окна, как в ней), последняя капсула — «Запомнить как
// новую». Переименовать и удалить — в правой панели «Расстановки». Пока расстановок нет, строки нет: первую создаёт «Запомнить».
// ═══════════════════════════════════════════════════════════════════════════════

struct ArrangementChips: View {
    let model: AppModel
    /// Панель из строки меню: мельче и без подписи «Расстановка».
    var compact = false

    var body: some View {
        let list = model.arrangements
        if !list.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                if !compact {
                    Text("Расстановка")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 2)
                        .frame(height: chipHeight)
                }
                ForEach(list) { item in
                    chip(item)
                }
                newChip
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var chipHeight: CGFloat { compact ? 24 : 28 }

    private func chip(_ item: ArrangementInfo) -> some View {
        let switching = model.activity == .switchingArrangement
        return Button {
            if !item.isActive { model.perform(.switchArrangement(item.id)) }
        } label: {
            HStack(spacing: 5) {
                if item.isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: compact ? 9 : 10, weight: .bold))
                }
                Text(item.name)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: item.isActive ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(item.isActive ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, compact ? 10 : 12)
            .frame(height: chipHeight)
            .background(Capsule().fill(item.isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.07))))
            .contentShape(Capsule())
        }
        .buttonStyle(ChipPressStyle())
        .disabled(!item.isActive && (switching || model.activity != nil || !model.canSwitchArrangement))
        .help(item.isActive
              ? "Выбрана: её вернут «Вернуть» и «Возвращать само» · \(Self.summary(item))"
              : "Включить: окна встанут, как в этой расстановке · \(Self.summary(item))")
        .accessibilityLabel(item.name + (item.isActive ? ", выбрана" : ""))
        .accessibilityHint(item.isActive ? "" : "Включить расстановку: окна встанут, как в ней")
        .accessibilityAddTraits(item.isActive ? .isSelected : [])
        .registerFrame("arrangement.\(item.id)")
    }

    private var newChip: some View {
        Button {
            model.perform(.saveNewArrangement)
        } label: {
            Label(compact ? "Новая" : "Запомнить как новую", systemImage: "plus")
                .labelStyle(.titleAndIcon)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, compact ? 10 : 12)
                .frame(height: chipHeight)
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])))
                .contentShape(Capsule())
        }
        .buttonStyle(ChipPressStyle())
        .disabled(model.activity != nil || !model.canSaveNewArrangement)
        .help(model.permission == .granted
              ? "Запомнить, как стоят окна сейчас, отдельной расстановкой — она станет выбранной"
              : "Нужен доступ к окнам: без него расстановка была бы пустой")
        .registerFrame("arrangement.new")
    }

    /// «9 окон на 4 столах».
    static func summary(_ item: ArrangementInfo) -> String {
        var text = RussianText.windows(item.windows)
        if let desktops = item.desktops, desktops > 1 {
            text += " на \(desktops) \(RussianText.plural(desktops, one: "столе", few: "столах", many: "столах"))"
        }
        return text
    }
}

/// Нажатая капсула чуть темнеет (системные кнопки делают так же); без своего фона — его рисует капсула.
private struct ChipPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}
