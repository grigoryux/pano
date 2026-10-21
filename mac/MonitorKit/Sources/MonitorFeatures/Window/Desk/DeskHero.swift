import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Верх страницы: состояние словами и две главные кнопки — «Запомнить» и «Вернуть» (системные крупные; заметная — та, что сейчас
// главная). Ниже — стол на подложке: экраны с окнами открытого стола, внизу «Возвращать само», сколько экранов подключено и «Что
// изменится». Всё остальное (отдельные шаги) — в «Настройках → Для тонкой настройки».
// ═══════════════════════════════════════════════════════════════════════════════

/// Состояние и главные кнопки — одной строкой (в узком окне кнопки уходят под текст).
struct DeskStatusRow: View {
    let model: AppModel

    var body: some View {
        let presentation = model.presentation
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                status(presentation)
                Spacer(minLength: 12)
                HeroButtons(model: model)
            }
            VStack(alignment: .leading, spacing: 12) {
                status(presentation)
                HeroButtons(model: model)
            }
        }
    }

    private func status(_ presentation: StatusPresentation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: presentation.symbol)
                .font(.system(size: 22, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(presentation.tone.palette)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.system(size: 20, weight: .semibold))
                    .contentTransition(.numericText())
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = presentation.subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let action = presentation.callToAction, !action.isCoveredByMainButtons {
                    // «Открыть «Права»», «Перезапустить PANO»: то, что не решается кнопками «Запомнить» и «Вернуть».
                    CallToActionLink(title: action.title, tone: presentation.tone.palette) { model.perform(action.command) }
                }
            }
            .motion(Motion.number, value: presentation.title)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Стол на подложке: экраны, окна открытого стола, а внизу — «Возвращать само», сколько экранов и «Что изменится».
struct DeskPlate: View {
    let model: AppModel

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                MonitorsCanvas(
                    canvas: model.canvas, now: model.now, icons: model.icons, dimming: model.settings.dimming,
                    limits: 220...380, padding: 8,
                    viewedDesktops: model.viewedDesktops,
                    showsGhosts: model.preview != nil,
                    onSelectDesktop: { slot, id in model.viewDesktop(id, on: slot) },
                    onDropGhost: { id, placement in model.dropGhost(id, at: placement) }
                )
                DeskFooter(model: model)
            }
        }
    }
}

// MARK: - Действия

/// «Запомнить», «Вернуть», «Отменить»: системные кнопки у состояния. В панели из строки меню кнопки делят ширину поровну, а
/// «Отменить» — отдельной строкой ниже (`includesUndo: false`).
struct HeroButtons: View {
    let model: AppModel
    var expands = false
    var includesUndo = true

    var body: some View {
        let status = model.status
        HStack(alignment: .center, spacing: 10) {
            if includesUndo, model.availability.undo || model.activity == .undoing {
                HeroButton(model: model, command: .undo, title: "Отменить", symbol: PanoIcon.undo, activity: .undoing, expands: expands)
            }
            HeroButton(
                model: model, command: .remember, title: "Запомнить", symbol: PanoIcon.remember, activity: .remembering,
                prominent: rememberIsMain(status), expands: expands
            )
            HeroButton(
                model: model, command: .restore, title: "Вернуть", symbol: PanoIcon.restore, activity: .restoringAll,
                prominent: restoreIsMain(status), expands: expands
            )
        }
    }

    /// «Запомнить» главное, пока для набора ничего не сохранено. При неполном наборе — нет: запомнится отдельный профиль для
    /// неполного набора, а обычно владелец ждёт, пока подключится недостающий экран.
    private func rememberIsMain(_ status: RestoreStatus) -> Bool {
        switch status {
        case .noProfile: true
        default: false
        }
    }

    /// «Вернуть» главное, когда есть что возвращать: экраны стоят не так или окна вернулись не все.
    private func restoreIsMain(_ status: RestoreStatus) -> Bool {
        switch status {
        case .layoutDiffers, .partial, .failed(.displayApplyFailed): true
        default: false
        }
    }
}

/// Главная кнопка страницы — системная крупная: значок и название; пока действие идёт — «Запоминаю…».
struct HeroButton: View {
    let model: AppModel
    let command: AppCommand
    let title: String
    let symbol: String
    let activity: Activity
    var prominent = false
    /// Растянуть кнопку на всю отведённую ширину (панель из строки меню).
    var expands = false

    var body: some View {
        let busy = model.activity == activity
        let enabled = model.availability.isEnabled(command) && (model.activity == nil || busy)
        let button = Button {
            model.perform(command)
        } label: {
            Label(busy ? activity.title : title, systemImage: busy ? PanoIcon.busy : symbol)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .frame(maxWidth: expands ? .infinity : nil)
        }
        .controlSize(.large)
        .disabled(!enabled)
        .help(helpText)
        .registerFrame("action.\(command.testName)")
        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private var helpText: String {
        switch command {
        // Расстановок несколько — видно, какую обновит «Запомнить» (выбранную), до нажатия, а не из итога после.
        case .remember: model.activeArrangementNameIfMany.map { "Запомнить, как стоят экраны и окна сейчас, в расстановку «\($0)»" }
            ?? "Запомнить, как стоят экраны и окна сейчас — на всех столах"
        case .restore: model.activeArrangementNameIfMany.map { "Вернуть экраны и окна, как в расстановке «\($0)»" }
            ?? "Вернуть экраны и окна, как запомнено"
        case .undo: "Отменить последний возврат окон"
        default: title
        }
    }
}

/// Низ стола: переключатель «Возвращать само», сколько экранов подключено, «Что изменится» и пояснения.
struct DeskFooter: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                AutoRestoreSwitch(model: model)
                Spacer(minLength: 8)
                if !model.canvas.monitors.isEmpty, model.canvas.connectedCount < model.canvas.monitors.count {
                    Text(RussianText.screensOutOf(model.canvas.connectedCount, model.canvas.monitors.count))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Подключено \(RussianText.screensOutOf(model.canvas.connectedCount, model.canvas.monitors.count))")
                }
                PreviewToggle(model: model)
            }
            if let hint = hint() {
                HintLine(text: hint)
            }
            let misplaced = model.canvas.desks.misplacedOnOpenDesktops
            if misplaced > 0 {
                // Окна в оранжевой рамке: сохранённое место этих окон другое, чем нынешнее (только открытые столы — до окон
                // неоткрытого «Вернуть» не дотянется).
                HintLine(text: Self.misplacedHint(misplaced, preview: model.preview != nil), symbol: "circle.fill", tone: Palette.orange)
            }
        }
    }

    /// Что значит оранжевое на столе: рамка — окно не на своём месте; в «Что изменится» пунктир — куда оно встанет.
    static func misplacedHint(_ count: Int, preview: Bool) -> String {
        let one = RussianText.plural(count, one: true, few: false, many: false)
        if preview {
            return one
                ? "Оранжевый пунктир — куда встанет окно. Место можно поправить: перетащите пунктир."
                : "Оранжевый пунктир — куда встанут окна. Место можно поправить: перетащите пунктир."
        }
        return one
            ? "Оранжевая рамка — окно не на своём месте. Куда оно встанет, покажет «Что изменится»."
            : "Оранжевая рамка — окно не на своём месте. Куда встанут окна, покажет «Что изменится»."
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

/// «Что изменится»: показать разницу (и места окон на столе), ничего не меняя; повторное нажатие — скрыть.
private struct PreviewToggle: View {
    let model: AppModel

    var body: some View {
        let enabled = model.availability.previewChanges && model.activity == nil
        let shown = model.preview != nil
        Button {
            if shown { model.dismissPreview() } else { model.perform(.previewChanges) }
        } label: {
            Label(
                model.activity == .previewing ? "Считаю…" : (shown ? "Скрыть изменения" : "Что изменится"),
                systemImage: shown ? PanoIcon.previewHide : PanoIcon.preview
            )
            .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled && !shown)
        .help(shown ? "Скрыть разницу и места окон" : "Показать, что изменит «Вернуть»: экраны и места окон. Ничего не меняется")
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
        let toggle = Toggle("Возвращать само", isOn: binding)
            .labelsHidden()
            .toggleStyle(PanoSwitchStyle())
            .controlSize(switchOnRight ? .small : .regular)
            .disabled(!enabled)
            .registerFrame("action.autoRestore.switch")
        HStack(spacing: 10) {
            if !switchOnRight { toggle }
            VStack(alignment: .leading, spacing: 1) {
                Text("Возвращать само")
                    .font(.system(size: 13, weight: .medium))
                Text(model.settings.autoRestore ? "после сна и переподключения" : "пока вручную: кнопкой «Вернуть»")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if switchOnRight {
                Spacer(minLength: 8)
                toggle
            }
        }
        .registerFrame("action.autoRestore")
        .accessibilityElement(children: .contain)
    }
}
