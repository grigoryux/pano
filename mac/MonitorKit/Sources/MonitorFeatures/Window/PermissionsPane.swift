import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Права»: чек-лист по образцу «Защиты» в DeskOS — строка на право, слово состояния, пояснение, кнопки.
// Проба — тихое настоящее чтение окон; системный запрос показывает ТОЛЬКО кнопка «Выдать доступ…».
// ═══════════════════════════════════════════════════════════════════════════════

struct PermissionsPane: View {
    let model: AppModel

    var body: some View {
        PaneContainer(
            title: "Права",
            subtitle: "Что программе нужно от macOS и зачем. Системный запрос показывает только кнопка «Выдать доступ…»."
        ) {
            RowGroup {
                let rows = model.checklist
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { GroupDivider(inset: 46) }
                    PermissionRowView(row: row, model: model)
                }
            }
            if model.permission == .grantedToEarlierBuild {
                HintLine(text: "Право «залипло»: переключатель в настройках включён, а эта сборка не доверена. Выключите его и включите заново.")
            }
        }
    }
}

private struct PermissionRowView: View {
    let row: PermissionRow
    let model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: row.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(row.title)
                        .font(Typo.row)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    mark
                    Text(row.value)
                        .font(Typo.caption.weight(.medium))
                        .foregroundStyle(valueStyle)
                        .lineLimit(1)
                }
                Text(row.detail)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !row.actions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(row.actions, id: \.self) { action in
                            permissionButton(action, primary: action == row.primary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func permissionButton(_ action: PermissionAction, primary: Bool) -> some View {
        let button = Button(action.title) { model.perform(action.command) }
            .registerFrame("permission.\(action.command.testName)")
        if primary {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch row.mark {
        case .granted:
            Image(systemName: "checkmark.circle.fill")
                .font(Typo.caption)
                .foregroundStyle(Palette.green)
        case .missing, .earlierBuild:
            Image(systemName: "exclamationmark.circle.fill")
                .font(Typo.caption)
                .foregroundStyle(Palette.orange)
        case .checking:
            Image(systemName: "ellipsis.circle")
                .font(Typo.caption)
                .foregroundStyle(Palette.neutral)
        case .notNeeded:
            Image(systemName: "minus.circle")
                .font(Typo.caption)
                .foregroundStyle(Palette.neutral)
        }
    }

    private var valueStyle: AnyShapeStyle {
        switch row.mark {
        case .granted: AnyShapeStyle(Palette.green)
        case .missing, .earlierBuild: AnyShapeStyle(Palette.orange)
        case .checking, .notNeeded: AnyShapeStyle(.secondary)
        }
    }
}
