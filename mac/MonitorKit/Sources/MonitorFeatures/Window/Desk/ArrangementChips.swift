import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки подключённого набора экранов — строкой системных кнопок-капсул на главной странице и в панели из строки меню:
// выбранная — с галочкой и цветом акцента в тексте, но без сплошной заливки (сплошной синий — только у главной кнопки страницы).
// Нажатие — целиком: другую выбрать и поставить всё, как в ней, выбранную — то же, что «Вернуть». На странице последняя капсула —
// «Новая» (запомнить как новую); сколько в расстановке окон — в подсказке и в правой панели, а не строкой (владелец 22.10.2026: меньше
// текста). В панели из строки меню — без «Новая». Пока действие идёт, его капсула говорит «Переключаю…» / «Возвращаю…» / «Запоминаю…».
// Переименовать и удалить — в правой панели «Расстановки». Пока расстановок нет, строки нет: первую создаёт «Запомнить».
// ═══════════════════════════════════════════════════════════════════════════════

struct ArrangementChips: View {
    let model: AppModel
    /// Панель из строки меню: мельче, без подписи «Расстановка» и без «Новая» — только переключение.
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
                        .frame(height: 24)
                }
                ForEach(list) { item in
                    chip(item)
                }
                if !compact {
                    newChip
                }
            }
            .controlSize(compact ? .small : .regular)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func chip(_ item: ArrangementInfo) -> some View {
        let busy = model.activity != nil ? model.applyingArrangement.flatMap { $0.id == item.id ? $0 : nil } : nil
        Button {
            model.perform(.applyArrangement(item.id))
        } label: {
            if let busy {
                Label(busy.title, systemImage: PanoIcon.busy).lineLimit(1)
            } else if item.isActive {
                // Выбрана — галочка и текст цветом акцента на обычной капсуле: выбор видно, а внимание остаётся у главной кнопки.
                Label(item.name, systemImage: "checkmark")
                    .lineLimit(1)
                    .foregroundStyle(Color.accentColor)
            } else {
                Text(item.name).lineLimit(1)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(model.activity != nil || !model.canApplyArrangement)
        .help(help(item))
        .accessibilityLabel(item.name + (item.isActive ? ", выбрана" : ""))
        .accessibilityHint(item.isActive ? "Вернуть: всё встанет, как в ней" : "Включить расстановку: всё встанет, как в ней")
        .accessibilityAddTraits(item.isActive ? .isSelected : [])
        .registerFrame("arrangement.\(item.id)")
    }

    private func help(_ item: ArrangementInfo) -> String {
        if let hint = model.applyArrangementHint { return hint }
        if item.isActive { return "Выбрана — нажмите, и всё встанет, как в ней · \(Self.summary(item))" }
        return "Включить — всё встанет, как в ней · \(Self.summary(item))"
    }

    private var newChip: some View {
        let busy = model.activity == .savingArrangement
        return Button {
            model.perform(.saveNewArrangement)
        } label: {
            Label(busy ? Activity.savingArrangement.title : "Новая", systemImage: busy ? PanoIcon.busy : "plus")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(model.activity != nil || !model.canSaveNewArrangement)
        .help(model.permission == .granted
              ? "Запомнить, как всё стоит сейчас, новой расстановкой"
              : "Нужен доступ к окнам — без него расстановка была бы пустой")
        .accessibilityLabel(busy ? Activity.savingArrangement.title : "Новая расстановка: запомнить, как всё стоит сейчас")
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
