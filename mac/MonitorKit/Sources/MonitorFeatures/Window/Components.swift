import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Общие части панелей окна: контейнер панели, карточка, строка-кнопка, всплывающее сообщение.
// В `staticRender` (листы состояний) никаких вещей на AppKit: прокрутка там — простая колонка.
// ═══════════════════════════════════════════════════════════════════════════════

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

    init(title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        let column = VStack(alignment: .leading, spacing: 14) {
            if let title {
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
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        if staticRender {
            column
        } else {
            ScrollView {
                column
            }
        }
    }
}

/// Карточка на стекле.
struct Card<Content: View>: View {
    var padding: CGFloat = Metrics.panelPadding
    var radius: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tileSurface(cornerRadius: radius)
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

/// Кнопка-строка действия: значок, название; пока действие идёт — «Применяю…».
struct ActionButtonRow: View {
    let command: MenuCommand
    let busyActivity: Activity
    let activity: Activity?
    var prominent = false
    let perform: (AppCommand) -> Void

    var body: some View {
        let busy = activity == busyActivity
        Button {
            perform(command.command)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: busy ? "ellipsis" : (command.symbol ?? "circle"))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(busy ? busyActivity.title : command.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(GlassButtonStyle(prominent ? .prominent : .regular))
        .disabled(!command.enabled || (activity != nil && !busy))
        .registerFrame("action.\(command.command.testName)")
    }
}

/// Сообщение об итоге действия: плывёт снизу окна и исчезает само. Итог, который нужно дочитать (`sticky`, провал проверки записи),
/// не исчезает, пока владелец не закроет его крестиком. Текст не обрезается: до 6 строк (в провале ~200 знаков с советом).
struct BannerToast: View {
    let banner: Banner
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: banner.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(banner.tone.palette)
            Text(banner.text)
                .font(Typo.row)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if banner.sticky, let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
                .registerFrame("banner.close")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 560)
        .tileSurface(cornerRadius: 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Кнопки вопроса «Начать?» / «Удалить профиль?»: на месте кнопки, вызвавшей вопрос, встаёт «Отмена».
enum QuestionButtons {
    /// «Отмена» не уже кнопки, на месте которой встала («Проверить…» и «Удалить» с корзиной шире ~95 pt при отступах кнопки 24):
    /// иначе левый край прежней кнопки пришёлся бы на «Начать» / «Удалить». Покрытие проверяет тест по настоящим рамкам.
    static let cancelLabelMinWidth: CGFloat = 76
}

extension View {
    /// Вопрос подписью ПОД кнопками. Подпись лежит поверх (`overlay`) и места не занимает: кнопки остаются ровно там, где стояла
    /// кнопка, вызвавшая вопрос (не сдвигаются вниз), а строка не меняет высоту.
    func questionCaption(_ text: String, tone: Tone) -> some View {
        overlay(alignment: .bottomTrailing) {
            Text(text)
                .font(Typo.caption.weight(.semibold))
                .foregroundStyle(tone)
                .fixedSize()
                .alignmentGuide(.bottom) { $0[.top] - 6 }
        }
    }
}

extension AppCommand {
    /// Короткое имя для рамок в тестах окна.
    var testName: String {
        switch self {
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
        }
    }
}

extension AppModel {
    /// Какое «идёт действие» соответствует команде (для надписи «Применяю…» на кнопке).
    func busyActivity(for command: AppCommand) -> Activity? {
        switch command {
        case .saveLayout: .savingLayout
        case .previewChanges: .previewing
        case .applyLayout: .applyingLayout
        case .saveWindows: .savingWindows
        case .applyWindows: .applyingWindows
        case .undo: .undoing
        default: nil
        }
    }
}
