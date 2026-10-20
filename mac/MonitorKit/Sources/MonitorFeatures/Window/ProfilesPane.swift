import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Профили»: по строке на набор экранов — раскладка и окна. Удаление просит подтверждения прямо в строке
// («Удалить профиль? Удалить · Отмена»): системный лист к окну, стоящему за экраном, прикрепляться не должен.
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfilesPane: View {
    let model: AppModel

    var body: some View {
        PaneContainer(
            title: "Профили",
            subtitle: "Раскладка экранов и окна для каждого набора экранов. Профиль подходит, если все его экраны подключены."
        ) {
            if model.profiles.isEmpty {
                emptyState
            } else {
                RowGroup {
                    ForEach(Array(model.profiles.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { GroupDivider(inset: 58) }
                        ProfileRowView(row: row, model: model)
                    }
                }
            }
            if !model.profiles.isEmpty {
                HintLine(text: "Новый профиль появляется, когда вы нажимаете «Запомнить» при другом наборе экранов.")
            }
        }
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: PanoIcon.profiles)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.neutral)
                Text("Профилей пока нет")
                    .font(Typo.title)
                Text("Расставьте окна как нужно и запомните: профиль — это расстановка для этого набора экранов.")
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
                Text("Удалить профиль?")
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
                .registerFrame("profile.delete.\(row.id)")
            }
        }
    }
}
