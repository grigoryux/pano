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
            HintLine(text: "Профиль появляется, когда вы нажимаете «\(SaveButtonTitles.layout)» и «\(SaveButtonTitles.windows)» на панели «Сейчас».")
        }
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.neutral)
                Text("Профилей пока нет")
                    .font(Typo.title)
                Text("Расставьте окна как нужно и на панели «Сейчас» нажмите «\(SaveButtonTitles.layout)», а затем «\(SaveButtonTitles.windows)».")
                    .font(Typo.row.weight(.regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Перейти к «Сейчас»") { model.selectedPane = .now }
                    .buttonStyle(GlassButtonStyle(.prominent))
                    .registerFrame("profiles.goNow")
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
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: "display.2", tone: row.isCurrent ? Palette.green : Palette.neutral, size: 34)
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
            Spacer(minLength: 8)
            deleteControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var deleteControls: some View {
        if model.pendingDeletion == row.id {
            // «Отмена» — на правом краю, ровно где была корзина (и не уже её): двойной щелчок по корзине не удалит профиль, а
            // «Удалить» левее (модель ещё и молча игнорирует его первые 0,7 с после вопроса). Вопрос — подписью под кнопками поверх
            // строки: она места не занимает, и кнопки не сдвигаются.
            HStack(spacing: 6) {
                Button("Удалить") { model.confirmDeletionTapped() }
                    .buttonStyle(GlassButtonStyle(.destructive))
                    .disabled(!model.canConfirmDeletion)
                    .registerFrame("profile.confirm")
                Button { model.cancelDeletion() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(GlassButtonStyle(.regular))
                .registerFrame("profile.cancel")
            }
            .questionCaption("Удалить профиль?", tone: Palette.red)
        } else {
            Button {
                model.requestDeletion(of: row.id)
            } label: {
                Label("Удалить", systemImage: "trash")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(GlassButtonStyle(.quiet))
            .disabled(model.activity != nil || !model.availability.deleteProfile)
            .registerFrame("profile.delete.\(row.id)")
        }
    }
}
