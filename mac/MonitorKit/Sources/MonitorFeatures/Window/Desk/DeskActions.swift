import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Общие действия страницы и панели из строки меню: главные кнопки «Запомнить» и «Вернуть» (стеклянные; заметная — та, что сейчас
// главная), «Отменить» словом в строке о возврате и переключатель «Возвращать после сна».
// ═══════════════════════════════════════════════════════════════════════════════

/// «Запомнить» и «Вернуть» в панели из строки меню: системные кнопки, делят ширину поровну. Отмена возврата — не здесь, а словом
/// «Отменить» в строке «Вернула …» (`SubtitleWithUndo`): рядом с «Вернуть» она читалась как вторая кнопка того же.
struct HeroButtons: View {
    let model: AppModel
    var expands = false

    var body: some View {
        let main = Self.prominent(status: model.status, presentation: model.presentation)
        HStack(alignment: .center, spacing: 10) {
            HeroButton(
                model: model, command: .remember, title: "Запомнить", symbol: PanoIcon.remember, activity: .remembering,
                prominent: main.remember, expands: expands
            )
            HeroButton(
                model: model, command: .restore, title: "Вернуть", symbol: PanoIcon.restore, activity: .restoringAll,
                prominent: main.restore, expands: expands
            )
        }
    }

    /// Какая из главных кнопок заметная (синяя). Синяя кнопка одна: у состояния свой призыв («Спрятать», «Взять», «Установить», «Выдать
    /// доступ…») — обе главные обычные (раньше «Мониторы ещё не запомнены» с шагом настройки DisplayLink давали две синие). Иначе
    /// «Запомнить» — пока для набора ничего не сохранено, «Вернуть» — когда есть что возвращать: мониторы стоят не так или окна вернулись
    /// не все.
    static func prominent(status: RestoreStatus, presentation: StatusPresentation) -> (remember: Bool, restore: Bool) {
        if let action = presentation.callToAction, !action.isCoveredByMainButtons { return (false, false) }
        let remember: Bool = switch status {
        case .noProfile: true
        default: false
        }
        let restore: Bool = switch status {
        case .layoutDiffers, .partial, .failed(.displayApplyFailed): true
        default: false
        }
        return (remember, restore)
    }
}

/// Главная кнопка — стеклянная крупная: значок и название; пока действие идёт — «Запоминаю…».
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
        Button {
            model.perform(command)
        } label: {
            Label(busy ? activity.title : title, systemImage: busy ? PanoIcon.busy : symbol)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .frame(maxWidth: expands ? .infinity : nil)
                // Значки разной высоты, а стеклянная кнопка растёт по содержимому: без общей высоты соседние разнились бы на полточки.
                .frame(height: 18)
        }
        .buttonStyle(.panoGlass(prominent: prominent))
        .controlSize(.extraLarge)
        .disabled(!enabled)
        .help(helpText)
        .registerFrame("action.\(command.testName)")
    }

    /// Профилей несколько — видно, какой обновит «Запомнить» и какой вернёт «Вернуть» (выбранный), до нажатия, а не из итога после.
    private var helpText: String {
        let profile = model.activeArrangementNameIfMany
        switch command {
        case .remember: return "Запомнить, как стоят мониторы и окна" + (profile.map { ", — в профиль «\($0)»" } ?? "")
        case .restore: return "Вернуть мониторы и окна на места" + (profile.map { ", как в профиле «\($0)»" } ?? "")
        default: return title
        }
    }
}

/// Пояснение состояния и, когда оно говорит о возврате и есть что отменять, — «Отменить» тихим словом: «Вернула сегодня в 23:20 ·
/// Отменить». Отмена привязана к тому, что отменяет; отдельный значок ↶ рядом с ↻ «Вернуть» владелец прочитал как две кнопки на одно
/// действие (22.10.2026). Короткое пояснение — в одну строку со словом, длинное (что не нашлось) — словом под ним.
struct SubtitleWithUndo: View {
    let model: AppModel
    let presentation: StatusPresentation
    let subtitle: String
    let size: CGFloat
    let frameID: String

    var body: some View {
        let undo = presentation.offersUndo && (model.availability.undo || model.activity == .undoing)
        let text = Text(subtitle)
            .font(.system(size: size))
            .foregroundStyle(.secondary)
            .lineLimit(4)
            .fixedSize(horizontal: false, vertical: true)
        if undo, subtitle.count <= 32 {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                text
                Text("·")
                    .font(.system(size: size))
                    .foregroundStyle(.tertiary)
                UndoLink(model: model, size: size, frameID: frameID)
            }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                text
                if undo { UndoLink(model: model, size: size, frameID: frameID) }
            }
        }
    }
}

/// «Отменить» — слово-ссылка цветом акцента (видно, что оно нажимается, и оно не спорит с кнопками): вернуть окна, как стояли до
/// последнего возврата.
struct UndoLink: View {
    let model: AppModel
    var size: CGFloat = 13
    var frameID = "action.undo"

    var body: some View {
        let busy = model.activity == .undoing
        let enabled = model.availability.undo && (model.activity == nil || busy)
        Button { model.perform(.undo) } label: {
            Text(busy ? Activity.undoing.title : "Отменить")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(enabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help("Вернуть окна, как стояли до этого возврата")
        .accessibilityLabel(busy ? Activity.undoing.title : "Отменить последний возврат")
        .registerFrame(frameID)
    }
}

/// «Возвращать после сна»: переключатель автовосстановления. Прежнее «Возвращать само» не говорило, что возвращается и когда (владелец
/// 22.10.2026: «не доходит, что это»): заголовок — когда, пояснение — что и как (по выбранному профилю).
struct AutoRestoreSwitch: View {
    let model: AppModel
    /// Одной строкой под главными кнопками страницы: пояснение — при наведении. Иначе (панель из строки меню) — под заголовком.
    var compact = false

    var body: some View {
        let binding = Binding(
            get: { model.settings.autoRestore },
            set: { model.perform(.setAutoRestore($0)) }
        )
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.title)
                    .font(.system(size: 13, weight: compact ? .regular : .medium))
                    .foregroundStyle(compact ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                if !compact {
                    Text(Self.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !compact { Spacer(minLength: 8) }
            Toggle(Self.title, isOn: binding)
                .labelsHidden()
                .toggleStyle(PanoSwitchStyle())
                .controlSize(.small)
                .disabled(!model.availability.autoRestore)
                .registerFrame("action.autoRestore.switch")
        }
        .help(compact ? Self.subtitle : "")
        .registerFrame("action.autoRestore")
        .accessibilityElement(children: .contain)
    }

    static let title = "Возвращать после сна"
    static let subtitle = "После сна мониторы и окна сами встанут, как в выбранном профиле"
}
