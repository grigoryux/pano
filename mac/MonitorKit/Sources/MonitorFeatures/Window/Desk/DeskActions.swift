import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Общие действия страницы и панели из строки меню: главные кнопки «Запомнить» и «Вернуть» (стеклянные; синяя — та, что поправит
// состояние), «Отменить» словом в строке о возврате и переключатель «Возвращать после сна».
//
// Мышь над «Вернуть»: окна на макете сами уезжают туда, куда встанут настоящие (через короткую паузу — пролёт мимо не опрашивает).
// ═══════════════════════════════════════════════════════════════════════════════

/// «Запомнить» и «Вернуть» — всегда рядом и в одном порядке. Отмена возврата — не здесь, а словом «Отменить» в подписи «Вернула …»
/// (`HeadlineView`): рядом с «Вернуть» она читалась как вторая кнопка того же.
struct HeroButtons: View {
    let model: AppModel
    /// Какая из них синяя (`DeskHeadline.main`); `nil` — ни одна.
    let main: ProfileStatusLine.Main?
    /// Поделить всю ширину поровну (панель из строки меню).
    var expands = false

    var body: some View {
        HStack(spacing: 10) {
            HeroButton(
                model: model, command: .remember, title: "Запомнить", symbol: PanoIcon.remember, activity: .remembering,
                prominent: main == .remember, expands: expands, confirms: expands)
            HeroButton(
                model: model, command: .restore, title: "Вернуть", symbol: PanoIcon.restore, activity: .restoringAll,
                prominent: main == .restore, expands: expands)
                .onHover { inside in
                    if inside { model.beginReturnPreview() } else { model.endReturnPreview() }
                }
                // Кнопка исчезла под мышью (мониторы сменились, а у новых профилей нет): ухода мыши не будет.
                .onDisappear { model.endReturnPreview() }
        }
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
    /// Удачу кнопка говорит сама: «Запомнила» с галочкой на полторы секунды. В окне её показывает снимок стола, улетевший в карточку, и
    /// сообщение внизу, а в панели из строки меню без этого нажатие «Запомнить» ничем не кончалось бы.
    var confirms = false
    @State private var isDone = false

    /// Сколько стоит «Запомнила».
    static let confirmation: Duration = .milliseconds(1600)

    var body: some View {
        let busy = model.activity == activity
        let enabled = model.availability.isEnabled(command) && (model.activity == nil || busy)
        let done = isDone && !busy
        Button {
            model.perform(command)
        } label: {
            Label(busy ? activity.title : done ? "Запомнила" : title, systemImage: busy ? PanoIcon.busy : done ? "checkmark" : symbol)
                .labelStyle(.titleAndIcon)
                .contentTransition(.symbolEffect(.replace))
                .lineLimit(1)
                .frame(maxWidth: expands ? .infinity : nil)
                // Значки разной высоты, а стеклянная кнопка растёт по содержимому: без общей высоты соседние разнились бы на полточки.
                .frame(height: 18)
                .registerFrame("action.\(command.testName).\(busy ? "busy" : done ? "done" : "label")")
        }
        .buttonStyle(.panoGlass(prominent: prominent))
        .controlSize(.extraLarge)
        .disabled(!enabled)
        .help(helpText)
        .onChange(of: busy) { was, busy in
            if confirms { isDone = was && !busy && model.lastAction?.tone == .good }
        }
        .task(id: isDone) {
            guard isDone else { return }
            do { try await Task.sleep(for: Self.confirmation) } catch { return }
            isDone = false
        }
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

/// «Отменить» — слово-ссылка цветом акцента (видно, что оно нажимается, и оно не спорит с кнопками): вернуть окна, как стояли до
/// последнего возврата.
struct UndoLink: View {
    let model: AppModel
    /// Рядом сказано про возврат («вернула сегодня в 23:20»); нет — ссылка говорит, что отменит, сама.
    var tellsReturn = true
    var size: CGFloat = 13
    var frameID = "action.undo"

    var body: some View {
        let busy = model.activity == .undoing
        let enabled = model.availability.undo && (model.activity == nil || busy)
        Button { model.perform(.undo) } label: {
            Text(busy ? Activity.undoing.title : tellsReturn ? "Отменить" : "Отменить возврат")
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

/// «Возвращать после сна»: переключатель автовосстановления одной строкой — заголовок говорит когда, а что и как встанет — подсказка при
/// наведении и «Настройки». Прежнее «Возвращать само» не говорило, что возвращается и когда (владелец 22.10.2026: «не доходит, что это»).
struct AutoRestoreSwitch: View {
    let model: AppModel
    /// Подпись слева, переключатель у правого края (панель из строки меню); иначе — рядом, тихо под главными кнопками страницы.
    var expands = false

    var body: some View {
        let binding = Binding(
            get: { model.settings.autoRestore },
            set: { model.perform(.setAutoRestore($0)) }
        )
        HStack(spacing: 10) {
            Text(Self.title)
                .font(.system(size: 13, weight: expands ? .medium : .regular))
                .foregroundStyle(expands ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
            if expands { Spacer(minLength: 8) }
            Toggle(Self.title, isOn: binding)
                .labelsHidden()
                .toggleStyle(PanoSwitchStyle())
                .controlSize(.small)
                .disabled(!model.availability.autoRestore)
                .registerFrame("action.autoRestore.switch")
        }
        .help(Self.subtitle)
        .registerFrame("action.autoRestore")
        .accessibilityElement(children: .contain)
    }

    nonisolated static let title = "Возвращать после сна"
    nonisolated static let subtitle = "После сна мониторы и окна сами встанут, как в выбранном профиле"
}
