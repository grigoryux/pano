import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Расстановки»: сверху — расстановки окон подключённого набора мониторов (выбранная отмечена; «Включить», «Переименовать»,
// «Удалить», «Запомнить как новую»), ниже — наборы мониторов (раскладка экранов и окна каждого набора, удаление набора). Удаление
// просит подтверждения прямо в строке («Удалить? Удалить · Отмена»): системный лист к окну, стоящему за экраном, прикрепляться
// не должен. «Отмена» встаёт на место кнопки, вызвавшей вопрос: двойной щелчок не удаляет.
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfilesPane: View {
    let model: AppModel

    var body: some View {
        PaneContainer(
            title: "Расстановки",
            subtitle: "Для одних и тех же мониторов можно запомнить несколько расстановок окон и включать нужную. После сна и переподключения возвращается выбранная."
        ) {
            if model.currentProfile != nil {
                sectionTitle("Эти мониторы")
                if model.arrangements.isEmpty {
                    HintLine(text: "Окна этих мониторов ещё не запомнены: расставьте их и нажмите «Запомнить».")
                } else {
                    RowGroup {
                        ForEach(Array(model.arrangements.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { GroupDivider(inset: 44) }
                            ArrangementRowView(item: item, model: model)
                        }
                    }
                }
                Button {
                    model.perform(.saveNewArrangement)
                } label: {
                    Label(model.activity == .savingArrangement ? Activity.savingArrangement.title : "Запомнить как новую",
                          systemImage: model.activity == .savingArrangement ? PanoIcon.busy : "plus")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .disabled(model.activity != nil || !model.canSaveNewArrangement)
                .help("Запомнить, как стоят экраны и окна сейчас, отдельной расстановкой — она станет выбранной")
                .registerFrame("arrangements.new")
            }
            if model.profiles.isEmpty {
                emptyState
            } else {
                sectionTitle("Наборы мониторов")
                RowGroup {
                    ForEach(Array(model.profiles.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { GroupDivider(inset: 58) }
                        ProfileRowView(row: row, model: model)
                    }
                }
                HintLine(text: "Новый набор появляется, когда вы нажимаете «Запомнить» с другими подключёнными мониторами.")
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: PanoIcon.profiles)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.neutral)
                Text("Расстановок пока нет")
                    .font(Typo.title)
                Text("Расставьте окна как нужно и запомните: расстановка — это где какие окна стоят на этих мониторах.")
                    .font(Typo.row.weight(.regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Запомнить сейчас") { model.perform(.remember) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.availability.isEnabled(.remember))
                    .registerFrame("profiles.rememberNow")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }
}

/// Строка расстановки: отметка выбранной, имя (или поле имени), сколько окон на скольких столах и когда запомнена; справа —
/// «Выбрана» или «Включить»; ниже — «Переименовать» и «Удалить» (или вопрос удаления / кнопки имени).
private struct ArrangementRowView: View {
    let item: ArrangementInfo
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    private var renaming: Bool { model.renamingArrangement == item.id }
    private var asking: Bool { model.pendingArrangementDeletion == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                marker
                if renaming {
                    PanoTextField(
                        text: Binding(get: { model.arrangementDraft }, set: { model.arrangementDraft = $0 }),
                        prompt: "Имя расстановки", autoFocus: true, onSubmit: { model.commitRename() })
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(Typo.row)
                            .lineLimit(1)
                        Text(details)
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if item.isActive {
                        StatusPill("Выбрана", tone: Palette.accent, symbol: "checkmark")
                    } else {
                        let busy = model.activity == .switchingArrangement && model.switchingArrangementID == item.id
                        Button(busy ? Activity.switchingArrangement.title : "Включить") { model.perform(.switchArrangement(item.id)) }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .disabled(model.activity != nil || !model.canSwitchArrangement)
                            .help(model.switchArrangementHint ?? "Окна встанут, как в этой расстановке; она станет выбранной")
                            .registerFrame("arrangement.switch.\(item.id)")
                    }
                }
            }
            controls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .registerFrame("arrangement.row.\(item.id)")
    }

    private var marker: some View {
        ZStack {
            Circle().fill(item.isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.clear))
            Circle().strokeBorder(item.isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.25)), lineWidth: 1.5)
            if item.isActive {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    /// «9 окон на 4 столах · сегодня в 15:30».
    private var details: String {
        var text = ArrangementChips.summary(item)
        if let savedAt = item.savedAt { text += " · " + RussianText.dayAndClock(savedAt, now: model.now, timeZone: timeZone) }
        return text
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 8) {
            if asking {
                // Вопрос слева, кнопки справа; «Отмена» — на правом краю, где была корзина (двойной щелчок по корзине не удалит).
                Text("Удалить расстановку «\(item.name)»?")
                    .font(Typo.caption.weight(.semibold))
                    .foregroundStyle(Palette.redText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                Button("Удалить", role: .destructive) { model.confirmArrangementDeletionTapped() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.red)
                    .fixedSize()
                    .disabled(!model.canConfirmArrangementDeletion)
                    .registerFrame("arrangement.confirmDelete")
                Button { model.cancelArrangementDeletion() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc снимает вопрос, а не закрывает панель
                .registerFrame("arrangement.cancelDelete")
            } else if renaming {
                Spacer(minLength: 0)
                Button("Сохранить") { model.commitRenameTapped() }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .registerFrame("arrangement.saveName")
                Button { model.cancelRename() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc в поле отменяет имя, а не закрывает панель
                .registerFrame("arrangement.cancelName")
            } else {
                Spacer(minLength: 0)
                Button("Переименовать") { model.beginRename(item.id) }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.activity != nil)
                    .registerFrame("arrangement.rename.\(item.id)")
                Button {
                    model.requestArrangementDeletion(item.id)
                } label: {
                    Label("Удалить", systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                        .frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(model.activity != nil)
                .registerFrame("arrangement.delete.\(item.id)")
            }
        }
    }
}

private struct ProfileRowView: View {
    let row: ProfileRow
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        // Боковая панель узкая (430 pt): сведения о наборе — сверху на всю ширину, кнопки удаления — отдельной строкой снизу у правого края. Рядом они
        // сжимали бы друг друга: «Удалить» превращалась в столбик букв, а «Отмена» уезжала с места корзины.
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: PanoIcon.profiles)
                    .font(.system(size: 18, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(row.isCurrent ? AnyShapeStyle(Palette.green) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(row.title)
                            .font(Typo.row)
                        if row.isCurrent {
                            StatusPill("Подключён сейчас", tone: Palette.green, symbol: "checkmark")
                        }
                    }
                    FlowLayout(spacing: 6, lineSpacing: 4) {
                        ForEach(row.screens, id: \.slot) { screen in
                            Text(screen.name)
                                .font(Typo.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.chip))
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.layoutLine(now: model.now, timeZone: timeZone))
                        Text(row.windowsLine(now: model.now, timeZone: timeZone))
                    }
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            deleteControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var deleteControls: some View {
        HStack(spacing: 8) {
            if model.pendingDeletion == row.id {
                // Вопрос слева, кнопки справа. «Отмена» — на правом краю, ровно где была корзина (и не уже её): двойной щелчок по корзине
                // не удалит профиль, а «Удалить» левее (модель ещё и молча игнорирует его первые 0,7 с после вопроса).
                Text(row.windows.map { $0.arrangements.count > 1 } == true ? "Удалить набор и его расстановки?" : "Удалить набор мониторов?")
                    .font(Typo.caption.weight(.semibold))
                    .foregroundStyle(Palette.redText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                Button("Удалить", role: .destructive) { model.confirmDeletionTapped() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.red)
                    .fixedSize()
                    .disabled(!model.canConfirmDeletion)
                    .registerFrame("profile.confirm")
                Button { model.cancelDeletion() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc снимает вопрос, а не закрывает панель
                .registerFrame("profile.cancel")
            } else {
                Spacer(minLength: 0)
                Button {
                    model.requestDeletion(of: row.id)
                } label: {
                    Label("Удалить", systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                        .frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(model.activity != nil || !model.availability.deleteProfile)
                .help("Удалить набор: сотрутся раскладка экранов и все расстановки окон этого набора")
                .registerFrame("profile.delete.\(row.id)")
            }
        }
    }
}
