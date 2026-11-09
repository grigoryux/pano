import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Общие части панелей окна: контейнер панели, карточка, строка-кнопка, всплывающее сообщение.
// В `staticRender` (листы состояний) никаких вещей на AppKit: прокрутка там — простая колонка.
// ═══════════════════════════════════════════════════════════════════════════════

extension EnvironmentValues {
    /// Панель стоит справа (боковая панель окна): заголовок рисует сама боковая панель, панель свой не повторяет.
    @Entry var inDrawer: Bool = false
    /// Карточки лежат внутри раздела страницы, на его подложке (карточки мониторов в «Мониторах»): они — мягкие серые вкладыши, а не
    /// вторая подложка поверх первой.
    @Entry var insetCards: Bool = false
}

public extension StatusTone {
    /// Цвет по смыслу.
    var palette: Tone {
        switch self {
        case .neutral: Palette.neutral
        case .good: Palette.green
        case .progress: Palette.blue
        case .attention: Palette.orange
        case .bad: Palette.red
        }
    }
}

/// Панель окна: заголовок (необязательный) и колонка карточек. Живое окно прокручивается; лист состояний
/// (`ImageRenderer`) рисует `ScrollView` пустым, поэтому там — обычная колонка.
struct PaneContainer<Content: View>: View {
    let title: String?
    let subtitle: String?
    @ViewBuilder let content: Content
    @Environment(\.staticRender) private var staticRender
    @Environment(\.inDrawer) private var inDrawer

    init(title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 14) {
            if let title, !inDrawer {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(Typo.row.weight(.regular))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(.horizontal, inDrawer ? 18 : 22)
        .padding(.top, inDrawer ? 4 : 20)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        if staticRender {
            column
        } else {
            ScrollView {
                column
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }
}

/// Карточка на стеклянном окне: ровная полупрозрачная подложка с тонким краем (не стекло, без градиентов). Внутри раздела страницы
/// (`insetCards`) — мягкий серый вкладыш на его подложке.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = Metrics.plateRadius
    /// Растянуться на предложенную высоту (карточки одного ряда сетки — одной высоты).
    var fillsHeight = false
    @ViewBuilder let content: Content
    @Environment(\.insetCards) private var inset

    var body: some View {
        let framed = content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        if inset {
            framed.insetSurface(cornerRadius: min(radius, Self.insetRadius))
        } else {
            framed.plate(cornerRadius: radius)
        }
    }

    /// Скругление вкладыша: меньше, чем у раздела, в котором он лежит.
    static var insetRadius: CGFloat { 14 }
}

/// Раздел страницы: подложка-карточка с заголовком внутри («Профили», «Сейчас на мониторах», «Мониторы») — как группы в «Системных
/// настройках», только крупнее. Справа от заголовка — необязательная тихая подпись.
struct PageSection<Content: View>: View {
    let title: String
    var trailing: String?
    /// Рамка подписи справа для тестов.
    var trailingFrameID: String?
    @ViewBuilder let content: Content

    var body: some View {
        Card(padding: Self.padding) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    SectionTitle(text: title)
                    Spacer(minLength: 8)
                    if let trailing {
                        Text(trailing)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .modifier(OptionalFrame(id: trailingFrameID))
                    }
                }
                content
            }
        }
    }

    /// Поле внутри раздела.
    static var padding: CGFloat { 18 }
}

/// Заголовок раздела страницы.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Мягкий серый вкладыш на подложке раздела: ровная заливка и тонкий край, без тени.
    func insetSurface(cornerRadius: CGFloat = 14) -> some View {
        modifier(InsetSurface(cornerRadius: cornerRadius))
    }
}

private struct InsetSurface: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .background(shape.fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035)))
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}

/// Рамка для тестов, если имя задано.
struct OptionalFrame: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content.registerFrame(id)
        } else {
            content
        }
    }
}

/// Рамка для тестов — только пока вид на самом деле показан (у вида, который прячут прозрачностью, а не убирают).
struct RegisterWhen: ViewModifier {
    let active: Bool
    let id: String

    func body(content: Content) -> some View {
        if active {
            content.registerFrame(id)
        } else {
            content
        }
    }
}

/// Заголовок карточки: название и справа пояснение мелким шрифтом.
struct CardTitle: View {
    let text: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(Typo.title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Строка пояснения: значок и текст мелким шрифтом.
struct HintLine: View {
    let text: String
    var symbol = "info.circle"
    var tone: Tone = Palette.neutral

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(Typo.caption)
                .foregroundStyle(tone)
            Text(text)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Призыв под состоянием в панели из строки меню — синяя системная кнопка обычного размера («Выдать доступ…», «Перезапустить PANO»): в
/// сбое это главное действие, и маленькая серая кнопка его прятала (проверка дизайна 21.10.2026). Для того, что не решается кнопками
/// «Запомнить» и «Вернуть»; тогда они не заметные, и синий в панели один. В окне то же самое говорит полоса над профилями.
struct CallToActionLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .padding(.top, 6)
            .registerFrame("status.callToAction")
    }
}

/// Второй выход из состояния — тихой ссылкой рядом с синим призывом («Спрятать» · «Это другой монитор»): синяя кнопка на странице одна,
/// а второй путь виден, но не спорит с главным. Поле сверху — как у призыва: они стоят в одной строке.
struct SecondaryActionLink: View {
    let title: String
    var size: CGFloat = 13
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size, weight: .medium))
        }
        .buttonStyle(QuietLinkButtonStyle())
        .padding(.top, 6)
        .registerFrame("status.secondaryAction")
    }
}

/// Строка-«дверь»: название, пояснение и шеврон; по нажатию раскрывает или сворачивает блок под ней. Своя, а не `DisclosureGroup`:
/// системная стоит на AppKit и на листах состояний рисуется «запрещающим знаком».
struct FoldRow: View {
    let title: String
    let subtitle: String
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.row)
                    Text(subtitle)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "раскрыто" : "свёрнуто")
        .motion(Motion.appear, value: isOpen)
    }
}

/// Сообщение об итоге действия: плывёт снизу окна и исчезает само. Итог, который нужно дочитать (`sticky`, провал проверки записи),
/// не исчезает, пока владелец не закроет его крестиком. Текст не обрезается: до 6 строк (в провале ~200 знаков с советом).
/// `placeholder` — невидимая копия того же размера внизу страницы (место под сообщение): без кнопки и без рамки для тестов.
struct BannerToast: View {
    let banner: Banner
    var onDismiss: (() -> Void)?
    var placeholder = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: banner.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(banner.tone.palette)
            Text(banner.text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if banner.sticky, placeholder {
                Color.clear.frame(width: 22, height: 22)
            } else if banner.sticky, let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: PanoIcon.close)
                        .font(.system(size: 14))
                }
                .buttonStyle(QuietIconButtonStyle(size: 22))
                .accessibilityLabel("Закрыть")
                .registerFrame("banner.close")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 560)
        .floatingGlass(cornerRadius: 18)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Кнопки вопроса «Начать?» / «Удалить профиль?»: на месте кнопки, вызвавшей вопрос, встаёт «Отмена».
enum QuestionButtons {
    /// Подпись «Отмена» и подпись кнопки, на месте которой она встаёт («Проверить…», «Удалить» с корзиной), одной ширины: тогда
    /// «Отмена» накрывает прежнюю кнопку целиком, и левый край прежней кнопки не придётся на «Начать» / «Удалить». Системные
    /// кнопки шире своих подписей на одинаковые поля. Покрытие проверяет тест по настоящим рамкам.
    static let cancelLabelMinWidth: CGFloat = 92
}

extension AppCommand {
    /// Короткое имя для рамок в тестах окна.
    var testName: String {
        switch self {
        case .remember: "remember"
        case .restore: "restore"
        case .saveLayout: "saveLayout"
        case .previewChanges: "previewChanges"
        case .applyLayout: "applyLayout"
        case .saveWindows: "saveWindows"
        case .applyWindows: "applyWindows"
        case .undo: "undo"
        case .setAutoRestore: "setAutoRestore"
        case .openWindow(let pane): "openWindow.\(pane?.rawValue ?? "last")"
        case .requestPermission: "requestPermission"
        case .openAccessibilitySettings: "openAccessibilitySettings"
        case .recheckPermission: "recheckPermission"
        case .relaunch: "relaunch"
        case .quit: "quit"
        case .createProfile: "createProfile"
        case .rememberInto(let id): "rememberInto.\(id)"
        case .applyArrangement(let id): "applyArrangement.\(id)"
        case .carryOverArrangements(let setID): "carryOverArrangements.\(setID)"
        case .declineCarryOver(let setID): "declineCarryOver.\(setID)"
        case .hideDuplicate(let slot): "hideDuplicate.\(slot.rawValue)"
        case .notDuplicate(let slot): "notDuplicate.\(slot.rawValue)"
        case .showDuplicate(let slot): "showDuplicate.\(slot.rawValue)"
        case .setMode(let slot, let id): "setMode.\(slot.rawValue).\(id)"
        case .startDisplayLink: "startDisplayLink"
        case .installDisplayLink: "installDisplayLink"
        case .openScreenRecordingSettings: "openScreenRecordingSettings"
        case .openMenuBarSettings: "openMenuBarSettings"
        }
    }
}

extension AppModel {
    /// Какое «идёт действие» соответствует команде (для надписи «Применяю…» на кнопке).
    func busyActivity(for command: AppCommand) -> Activity? {
        switch command {
        case .remember: .remembering
        case .restore: .restoringAll
        case .saveLayout: .savingLayout
        case .previewChanges: .previewing
        case .applyLayout: .applyingLayout
        case .saveWindows: .savingWindows
        case .applyWindows: .applyingWindows
        case .undo: .undoing
        case .createProfile: .savingArrangement
        case .rememberInto: .remembering
        case .applyArrangement: .applyingArrangement
        case .carryOverArrangements: .carryingOver
        default: nil
        }
    }
}
