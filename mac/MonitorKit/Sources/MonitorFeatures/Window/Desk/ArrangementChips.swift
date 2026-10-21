import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Расстановки подключённого набора экранов — строкой системных кнопок-капсул на главной странице и в панели из строки меню:
// выбранная — с галочкой и цветом акцента в тексте, но без сплошной заливки (сплошной синий — только у главной кнопки страницы),
// другая включается одним нажатием (выбрать и сразу поставить окна, как в ней). На странице последняя капсула — «Запомнить как
// новую», а в конце строки тихо сказано, сколько окон в выбранной («9 окон на 4 столах»); в панели из строки меню — только
// переключение. Пока действие идёт, его капсула говорит «Переключаю…» / «Запоминаю…». Переименовать и удалить — в правой панели
// «Расстановки». Пока расстановок нет, строки нет: первую создаёт «Запомнить».
// ═══════════════════════════════════════════════════════════════════════════════

struct ArrangementChips: View {
    let model: AppModel
    /// Панель из строки меню: мельче, без подписи «Расстановка», без «Запомнить как новую» и без числа окон — только переключение.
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
                    if let active = list.first(where: \.isActive) {
                        Text(Self.summary(active))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 4)
                            .frame(height: 24)
                            .accessibilityLabel("В выбранной расстановке \(Self.summary(active))")
                            .registerFrame("arrangement.summary")
                    }
                }
            }
            .controlSize(compact ? .small : .regular)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func chip(_ item: ArrangementInfo) -> some View {
        let busy = model.activity == .switchingArrangement && model.switchingArrangementID == item.id
        Button {
            if !item.isActive { model.perform(.switchArrangement(item.id)) }
        } label: {
            if item.isActive {
                // Выбрана — галочка и текст цветом акцента на обычной капсуле: выбор видно, а внимание остаётся у главной кнопки.
                Label(item.name, systemImage: "checkmark")
                    .lineLimit(1)
                    .foregroundStyle(Color.accentColor)
            } else if busy {
                Label(Activity.switchingArrangement.title, systemImage: PanoIcon.busy).lineLimit(1)
            } else {
                Text(item.name).lineLimit(1)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(!item.isActive && (model.activity != nil || !model.canSwitchArrangement))
        .help(help(item))
        .accessibilityLabel(item.name + (item.isActive ? ", выбрана" : ""))
        .accessibilityHint(item.isActive ? "" : "Включить расстановку: окна встанут, как в ней")
        .accessibilityAddTraits(item.isActive ? .isSelected : [])
        .registerFrame("arrangement.\(item.id)")
    }

    private func help(_ item: ArrangementInfo) -> String {
        if item.isActive { return "Выбрана: её вернут «Вернуть» и «Возвращать само» · \(Self.summary(item))" }
        if let hint = model.switchArrangementHint { return hint }
        return "Включить: окна встанут, как в этой расстановке · \(Self.summary(item))"
    }

    private var newChip: some View {
        let busy = model.activity == .savingArrangement
        return Button {
            model.perform(.saveNewArrangement)
        } label: {
            Label(busy ? Activity.savingArrangement.title : "Запомнить как новую", systemImage: busy ? PanoIcon.busy : "plus")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(model.activity != nil || !model.canSaveNewArrangement)
        .help(model.permission == .granted
              ? "Запомнить, как стоят мониторы и окна сейчас, отдельной расстановкой — она станет выбранной"
              : "Нужен доступ к окнам: без него расстановка была бы пустой")
        .accessibilityLabel(busy ? Activity.savingArrangement.title : "Запомнить как новую расстановку")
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
