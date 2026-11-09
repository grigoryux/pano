import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Общие части страницы и панели из строки меню: главные кнопки «Запомнить» и «Вернуть» (системные крупные; заметная — та, что сейчас
// главная), «Отменить» словом в строке о возврате, переключатель «Возвращать после сна» и раздел «Сейчас на мониторах» — схема на
// подложке, под ней — что значит оранжевое и, пока мышь над «Вернуть», что сделает «Вернуть» с мониторами.
// ═══════════════════════════════════════════════════════════════════════════════

/// «Сейчас на мониторах»: экраны, окна открытого стола, а пока мышь над «Вернуть» — куда встанут окна (пунктир) и что сдвинется у
/// мониторов. Переключателя и «Что изменится» здесь нет: переключатель — в блоке «Профили», «что изменится» — наведением на «Вернуть».
struct CanvasSection: View {
    let model: AppModel

    var body: some View {
        PageSection(title: "Сейчас на мониторах", trailing: screensCount, trailingFrameID: "desk.screensCount") {
            VStack(alignment: .leading, spacing: 10) {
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
        .motion(Motion.appear, value: model.preview)
    }

    /// «Подключено 3 из 4 мониторов» — когда не все на месте, а полоса над профилями об этом не говорит (ждём монитор, неполный набор).
    private var screensCount: String? {
        let canvas = model.canvas
        guard !DeskFooter.statusSaysWaiting(model.status), !canvas.monitors.isEmpty, canvas.connectedCount < canvas.monitors.count else {
            return nil
        }
        return "Подключено \(RussianText.monitorsOutOf(canvas.connectedCount, canvas.monitors.count))"
    }
}

/// Под схемой: что значит оранжевое (только когда такие окна есть) и, пока мышь над «Вернуть», что «Вернуть» сделает с мониторами.
struct DeskFooter: View {
    let model: AppModel

    var body: some View {
        let misplaced = model.canvas.desks.misplacedOnOpenDesktops
        let previewing = model.preview != nil
        let layout = model.preview?.layout.flatMap { $0.isEmpty ? nil : PreviewPresenter.layoutLines($0) } ?? []
        if misplaced > 0 || !layout.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if misplaced > 0 {
                    // Окна в оранжевой рамке: сохранённое место этих окон другое, чем нынешнее (только открытые столы — до окон
                    // неоткрытого «Вернуть» не дотянется). Значок — та же рамка, что на схеме (точка читалась как индикатор записи), пока
                    // видно, куда встанут окна, — пунктирная, как место, куда встанет окно.
                    HintLine(text: Self.misplacedHint(misplaced, preview: previewing), symbol: previewing ? "square.dashed" : "square", tone: Palette.orange)
                        .registerFrame("desk.misplacedHint")
                }
                ForEach(layout) { line in
                    HintLine(text: line.text, symbol: line.symbol, tone: line.tone.palette)
                }
            }
        }
    }

    /// Ждём монитор или набор неполный — сколько подключено, уже говорит полоса над профилями.
    static func statusSaysWaiting(_ status: RestoreStatus) -> Bool {
        switch status {
        case .assembling, .incompleteSet: true
        default: false
        }
    }

    /// Что значит оранжевое на схеме: рамка — окно не на месте; пока мышь над «Вернуть», пунктир — куда встанет окно. «Его можно
    /// перетащить» здесь не обещаем: мышь, уведённая к пунктиру, уходит с «Вернуть», и пунктира не становится.
    static func misplacedHint(_ count: Int, preview: Bool) -> String {
        let one = RussianText.plural(count, one: true, few: false, many: false)
        if preview {
            return one ? "Пунктир — куда встанет окно" : "Пунктир — куда встанут окна"
        }
        return "Оранжевая рамка — окно не на месте"
    }
}

// MARK: - Действия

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

/// Главная кнопка — системная крупная: значок и название; пока действие идёт — «Запоминаю…».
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
/// 22.10.2026: «не доходит, что это»): заголовок — когда, подпись — что и как (по выбранному профилю).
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
                    .fixedSize(horizontal: false, vertical: true)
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
    static let subtitle = "После сна мониторы и окна сами встанут, как в выбранном профиле"
}
