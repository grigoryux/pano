import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Верх страницы: состояние словами и две главные кнопки — «Запомнить» и «Вернуть» (системные крупные; заметная — та, что сейчас
// главная). Кнопки всегда в правом верхнем углу: пояснение переносится в левой колонке. Отмена возврата — словом «Отменить» в
// строке «Вернула сегодня в 23:20», а не второй кнопкой рядом с «Вернуть». Ниже — стол на подложке: экраны с окнами открытого
// стола, внизу «Возвращать после сна», сколько экранов подключено и «Что изменится». Всё остальное — в «Настройках → Дополнительно».
// ═══════════════════════════════════════════════════════════════════════════════

/// Состояние и главные кнопки одной строкой. Кнопки — в правом верхнем углу при любой длине пояснения (колонка кнопок не
/// сжимается, пояснение переносится слева). Раньше `ViewThatFits` выбирал «всё в строку или всё столбиком», и при длинном
/// пояснении кнопки уезжали под текст к левому краю (проверка дизайна 21.10.2026).
struct DeskStatusRow: View {
    let model: AppModel

    var body: some View {
        let presentation = model.presentation
        HStack(alignment: .top, spacing: 16) {
            status(presentation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .registerFrame("status.text")
            HeroButtons(model: model)
                .fixedSize()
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
                // Озвучка читает заголовок и пояснение одной фразой, а кнопки под ними — отдельно.
                VStack(alignment: .leading, spacing: 3) {
                    Text(presentation.title)
                        .font(.system(size: 20, weight: .semibold))
                        .contentTransition(.numericText())
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle = presentation.subtitle {
                        SubtitleWithUndo(model: model, presentation: presentation, subtitle: subtitle, size: 13, frameID: "action.undo")
                    }
                }
                .accessibilityElement(children: .combine)
                let action = callToAction(presentation)
                if action != nil || presentation.secondaryAction != nil {
                    // «Открыть «Права»», «Перезапустить PANO», «Спрятать»: то, что не решается кнопками «Запомнить» и «Вернуть», — синей
                    // кнопкой; второй выход («Это другой монитор») — тихой ссылкой рядом.
                    HStack(alignment: .center, spacing: 12) {
                        if let action {
                            CallToActionLink(title: model.callToActionTitle(action)) { model.perform(action.command) }
                                .disabled(model.activity != nil || !model.availability.isEnabled(action.command))
                        }
                        if let secondary = presentation.secondaryAction {
                            SecondaryActionLink(title: model.callToActionTitle(secondary)) { model.perform(secondary.command) }
                                .disabled(model.activity != nil || !model.availability.isEnabled(secondary.command))
                        }
                    }
                }
            }
            .motion(Motion.number, value: presentation.title)
        }
    }

    /// Призыв под состоянием — кроме того, что делают главные кнопки, и кроме «Открыть «Права»», когда «Права» уже открыты справа.
    private func callToAction(_ presentation: StatusPresentation) -> StatusCallToAction? {
        guard let action = presentation.callToAction, !action.isCoveredByMainButtons else { return nil }
        if case .openWindow(.permissions) = action.command, model.selectedPane == .permissions { return nil }
        return action
    }
}

/// Стол на подложке: экраны, окна открытого стола, а внизу — «Возвращать после сна», сколько экранов и «Что изменится».
struct DeskPlate: View {
    let model: AppModel

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                MonitorsCanvas(
                    canvas: model.canvas, now: model.now, icons: model.icons, dimming: model.settings.dimming,
                    limits: 220...380, padding: 8, unrecognized: model.unrecognizedSlot,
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

/// «Запомнить» и «Вернуть»: системные кнопки у состояния. В панели из строки меню кнопки делят ширину поровну. Отмена возврата — не
/// здесь, а словом «Отменить» в строке «Вернула …» (`SubtitleWithUndo`): рядом с «Вернуть» она читалась как вторая кнопка того же.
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

    /// Какая из главных кнопок заметная (синяя). Синяя кнопка на странице одна: у состояния свой призыв («Спрятать», «Перенести»,
    /// «Установить», «Выдать доступ…») — обе главные обычные (раньше «Мониторы ещё не запомнены» с шагом настройки DisplayLink давали две
    /// синие). Иначе «Запомнить» — пока для набора ничего не сохранено (при неполном наборе — нет: запомнится отдельный набор, а обычно
    /// владелец ждёт недостающий монитор), «Вернуть» — когда есть что возвращать: мониторы стоят не так или окна вернулись не все.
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
        case .remember: "Запомнить, как стоят мониторы и окна" + (model.activeArrangementNameIfMany.map { ", — в расстановку «\($0)»" } ?? "")
        case .restore: "Вернуть мониторы и окна на места" + (model.activeArrangementNameIfMany.map { ", как в расстановке «\($0)»" } ?? "")
        default: title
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

/// «Отменить» — слово-ссылка цветом акцента в строке пояснения (видно, что оно нажимается, и оно не спорит с кнопками): вернуть окна,
/// как стояли до последнего возврата.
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

/// Низ стола: переключатель «Возвращать после сна», сколько экранов подключено, «Что изменится» и пояснения. Пока ждём монитор (или
/// набор неполный), «3 из 4 экранов» и подсказку о погашенных кнопках не повторяем: это уже сказано заголовком состояния.
struct DeskFooter: View {
    let model: AppModel

    var body: some View {
        let waiting = Self.statusSaysWaiting(model.status)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                AutoRestoreSwitch(model: model)
                Spacer(minLength: 8)
                if !waiting, !model.canvas.monitors.isEmpty, model.canvas.connectedCount < model.canvas.monitors.count {
                    Text(RussianText.screensOutOf(model.canvas.connectedCount, model.canvas.monitors.count))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Подключено \(RussianText.screensOutOf(model.canvas.connectedCount, model.canvas.monitors.count))")
                        .registerFrame("desk.screensCount")
                }
                PreviewToggle(model: model)
            }
            if !waiting, let hint = hint() {
                HintLine(text: hint)
                    .registerFrame("desk.hint")
            }
            let misplaced = model.canvas.desks.misplacedOnOpenDesktops
            if misplaced > 0 {
                // Окна в оранжевой рамке: сохранённое место этих окон другое, чем нынешнее (только открытые столы — до окон
                // неоткрытого «Вернуть» не дотянется). Значок — та же рамка, что на столе (точка читалась как индикатор записи), в
                // «Что изменится» — пунктирная, как место, куда встанет окно.
                let preview = model.preview != nil
                HintLine(text: Self.misplacedHint(misplaced, preview: preview), symbol: preview ? "square.dashed" : "square", tone: Palette.orange)
            }
        }
    }

    /// Заголовок состояния уже говорит, кого ждём и сколько подключено: «Ждём TriFold-R · 7 с», «Подключено 3 из 4 экранов».
    static func statusSaysWaiting(_ status: RestoreStatus) -> Bool {
        switch status {
        case .assembling, .incompleteSet: true
        default: false
        }
    }

    /// Что значит оранжевое на столе: рамка — окно не на месте; в «Что изменится» пунктир — куда оно встанет (его можно перетащить).
    static func misplacedHint(_ count: Int, preview: Bool) -> String {
        let one = RussianText.plural(count, one: true, few: false, many: false)
        if preview {
            return one ? "Пунктир — куда встанет окно. Его можно перетащить" : "Пунктир — куда встанут окна. Их можно перетащить"
        }
        return "Оранжевая рамка — окно не на месте"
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
                model.activity == .previewing ? "Считаю…" : (shown ? "Скрыть" : "Что изменится"),
                systemImage: shown ? PanoIcon.previewHide : PanoIcon.preview
            )
            .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled && !shown)
        .help(shown ? "Скрыть, что изменится" : "Показать, что сделает «Вернуть». Ничего не двигается")
        .registerFrame("action.previewChanges")
    }
}

/// «Возвращать после сна»: переключатель автовосстановления. Прежнее «Возвращать само» не говорило, что возвращается и когда (владелец
/// 22.10.2026: «не доходит, что это»): заголовок — когда, подпись — что и как.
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
        let toggle = Toggle(Self.title, isOn: binding)
            .labelsHidden()
            .toggleStyle(PanoSwitchStyle())
            .controlSize(switchOnRight ? .small : .regular)
            .disabled(!enabled)
            .registerFrame("action.autoRestore.switch")
        HStack(spacing: 10) {
            if !switchOnRight { toggle }
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.title)
                    .font(.system(size: 13, weight: .medium))
                Text(Self.subtitle)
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

    static let title = "Возвращать после сна"
    static let subtitle = "Мониторы и окна встанут на места сами"
}
