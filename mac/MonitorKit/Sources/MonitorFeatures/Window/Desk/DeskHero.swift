import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Главная карточка: состояние крупно, СТОЛ (панорама с окнами-значками) и два главных действия — «Запомнить» и «Вернуть». Всё
// остальное (отдельное сохранение раскладки и окон, «что изменится») — рядом или за значками в углу окна.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskHero: View {
    let model: AppModel

    var body: some View {
        let presentation = model.presentation
        let tone = presentation.tone.palette
        Card(padding: 20, radius: 24) {
            VStack(alignment: .leading, spacing: 14) {
                // Состояние и главные кнопки рядом: что не так и чем это исправить — в одной строке.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 14) {
                        statusBlock(presentation: presentation, tone: tone)
                        Spacer(minLength: 12)
                        HeroButtons(model: model)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        statusBlock(presentation: presentation, tone: tone)
                        HeroButtons(model: model)
                    }
                }
                MonitorsCanvas(
                    canvas: model.canvas, now: model.now, icons: model.icons, dimming: model.settings.dimming,
                    limits: 200...340, padding: 6
                ) { id, placement in
                    model.dropGhost(id, at: placement)
                }
                DeskFooter(model: model)
            }
        }
    }

    private func statusBlock(presentation: StatusPresentation, tone: Tone) -> some View {
        HStack(alignment: .center, spacing: 14) {
            IconBadge(symbol: presentation.symbol, tone: tone, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.system(size: 22, weight: .semibold))
                    .contentTransition(.numericText())
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = presentation.subtitle {
                    Text(subtitle)
                        .font(Typo.row.weight(.regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let action = presentation.callToAction, !action.isCoveredByMainButtons {
                    // «Открыть журнал», «Открыть «Права»»: то, что не решается кнопками «Запомнить» и «Вернуть».
                    CallToActionLink(title: action.title, tone: tone) { model.perform(action.command) }
                }
            }
            .motion(Motion.number, value: presentation.title)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Действия

/// «Запомнить», «Вернуть», «Отменить»: три кнопки у состояния. В панели из строки меню кнопки делят ширину поровну, а «Отменить» —
/// отдельной строкой ниже (`includesUndo: false`).
struct HeroButtons: View {
    let model: AppModel
    var expands = false
    var includesUndo = true

    var body: some View {
        let status = model.status
        HStack(alignment: .center, spacing: 10) {
            HeroButton(
                model: model, command: .remember, title: "Запомнить", symbol: "bookmark.fill", activity: .remembering,
                prominent: rememberIsMain(status), expands: expands
            )
            HeroButton(
                model: model, command: .restore, title: "Вернуть", symbol: "arrow.uturn.backward", activity: .restoringAll,
                prominent: restoreIsMain(status), expands: expands
            )
            if includesUndo, model.availability.undo || model.activity == .undoing {
                HeroButton(model: model, command: .undo, title: "Отменить", symbol: "arrow.uturn.left", activity: .undoing, quiet: true)
            }
        }
    }

    /// «Запомнить» главное, пока для набора ничего не сохранено.
    private func rememberIsMain(_ status: RestoreStatus) -> Bool {
        switch status {
        case .noProfile, .incompleteSet: true
        default: false
        }
    }

    /// «Вернуть» главное, когда есть что возвращать: экраны стоят не так или окна вернулись не все.
    private func restoreIsMain(_ status: RestoreStatus) -> Bool {
        switch status {
        case .layoutDiffers, .partial: true
        default: false
        }
    }
}

/// Низ карточки: переключатель «Возвращать само», сколько экранов подключено, «Что изменится» и пояснение, почему кнопка не нажимается.
struct DeskFooter: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                AutoRestoreSwitch(model: model)
                Spacer(minLength: 8)
                if !model.canvas.monitors.isEmpty {
                    Text("\(model.canvas.connectedCount) из \(model.canvas.monitors.count) экранов")
                        .font(Typo.row.weight(.regular))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Подключено \(model.canvas.connectedCount) из \(model.canvas.monitors.count) экранов")
                }
                PreviewLink(model: model)
            }
            if let hint = hint() {
                HintLine(text: hint)
            }
            if model.canvas.ghosts.contains(where: { $0.state == .willMove }) {
                // Оранжевые окна на столе: сохранённое место этих окон другое, чем нынешнее.
                HintLine(text: "Оранжевые окна стоят не на своих местах: «Вернуть» поставит их обратно.", symbol: "circle.fill", tone: Palette.orange)
            }
        }
    }

    /// Почему главная кнопка не нажимается (если не нажимается).
    private func hint() -> String? {
        let availability = model.availability
        guard model.activity == nil else { return nil }
        if !availability.remember { return model.layoutHint }
        if !availability.restore, model.windowState.hasProfile || model.displayState.hasProfile {
            return model.layoutHint ?? model.windowsHint
        }
        return nil
    }
}

/// Главная кнопка страницы: значок и название; пока действие идёт — «Запоминаю…».
struct HeroButton: View {
    let model: AppModel
    let command: AppCommand
    let title: String
    let symbol: String
    let activity: Activity
    var prominent = false
    var quiet = false
    /// Растянуть кнопку на всю отведённую ширину (панель из строки меню).
    var expands = false

    var body: some View {
        let busy = model.activity == activity
        let enabled = model.availability.isEnabled(command) && (model.activity == nil || busy)
        Button {
            model.perform(command)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: busy ? "ellipsis" : symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(busy ? activity.title : title)
                    .lineLimit(1)
            }
            .frame(maxWidth: expands ? .infinity : nil)
        }
        .buttonStyle(GlassButtonStyle(prominent ? .prominent : (quiet ? .quiet : .regular), large: true))
        .disabled(!enabled)
        .help(helpText)
        .registerFrame("action.\(command.testName)")
    }

    private var helpText: String {
        switch command {
        case .remember: "Запомнить, как стоят экраны и окна сейчас"
        case .restore: "Вернуть экраны и окна, как запомнено"
        case .undo: "Отменить последний возврат окон"
        default: title
        }
    }
}

/// «Что изменится»: тихая кнопка-ссылка у главных; показывает разницу под карточкой, ничего не меняя.
private struct PreviewLink: View {
    let model: AppModel

    var body: some View {
        let enabled = model.availability.previewChanges && model.activity == nil
        Button {
            if model.preview != nil { model.dismissPreview() } else { model.perform(.previewChanges) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.preview == nil ? "eye" : "eye.slash")
                    .font(.system(size: 12, weight: .medium))
                Text(model.activity == .previewing ? "Считаю…" : "Что изменится")
                    .font(Typo.row)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled && model.preview == nil)
        .opacity(enabled || model.preview != nil ? 1 : 0.4)
        .registerFrame("action.previewChanges")
    }
}

/// «Возвращать само»: переключатель автовосстановления; подпись рядом объясняет, что это значит.
struct AutoRestoreSwitch: View {
    let model: AppModel
    /// Переключатель справа от подписи (панель из строки меню); по умолчанию слева, как на странице.
    var switchOnRight = false

    var body: some View {
        let binding = Binding(
            get: { model.settings.autoRestore },
            set: { model.perform(.setAutoRestore($0)) }
        )
        let enabled = model.availability.autoRestore
        let toggle = Toggle("", isOn: binding)
            .labelsHidden()
            .toggleStyle(GlassSwitchStyle())
            .frame(width: 40)
            .disabled(!enabled)
        HStack(spacing: 10) {
            if !switchOnRight { toggle }
            VStack(alignment: .leading, spacing: 1) {
                Text("Возвращать само")
                    .font(Typo.row)
                Text(model.settings.autoRestore ? "после сна и переподключения" : "пока вручную: кнопкой «Вернуть»")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
            if switchOnRight {
                Spacer(minLength: 8)
                toggle
            }
        }
        .registerFrame("action.autoRestore")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Возвращать само")
        .accessibilityValue(model.settings.autoRestore ? "включено" : "выключено")
    }
}
