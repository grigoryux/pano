import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню (`MenuBarExtra` со стилем `.window`): состояние, малый стол, «Запомнить» и «Вернуть», «Возвращать после сна»
// и яркость каждого экрана — то, ради чего человек тянется к значку, без открытия окна (как модуль «Дисплей» в Пункте управления).
// Текста — минимум (владелец 22.10.2026: «тут текста многовато»): отмена возврата — словом «Отменить» в строке «Вернула …», последнее
// действие — только когда что-то не вышло (удача уже видна по состоянию).
// Фон — системный (macOS 26 рисует панель сама), своего нет. Кнопки, переключатель и ползунки — системные.
// Открывает её нажатие владельца на значок; окно панели, как у любого поповера, берёт ввод, но сама программа `activate` не зовёт
// (за этим следит scripts/lint.sh). Что показывать — чистое описание `MenuSpec` (проверено тестами без экрана).
// ═══════════════════════════════════════════════════════════════════════════════

public struct MenuPopover: View {
    /// Ширина панели: две равные кнопки и строки яркости помещаются без сжатия подписей.
    public static let width: CGFloat = 340

    private let model: AppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        let spec = model.menuSpec
        VStack(alignment: .leading, spacing: 14) {
            header(spec)
            if let status = spec.status {
                statusLine(status, callToAction: spec.callToAction, secondary: spec.secondaryAction)
            }
            MonitorsCanvas(
                canvas: model.canvas, now: model.now, icons: model.icons, wallpapers: model.wallpapers, dimming: model.settings.dimming,
                limits: 64...150, compact: true, unrecognized: model.unrecognizedSlot)
            PopoverArrangementChips(model: model)
            HeroButtons(model: model, expands: true)
            hairline
            AutoRestoreSwitch(model: model, switchOnRight: true)
            brightnessSection
            if let last = spec.lastAction, let action = model.lastAction, last.tone != .good, last.tone != .neutral {
                lastActionLine(last, action: action)
            }
            if let relaunch = spec.command(.relaunch) { relaunchRow(relaunch) }
        }
        .padding(16)
        .frame(width: Self.width)
        .onAppear { registerOpener(force: false) }
    }

    // MARK: Части

    /// Слово «pano» и три значка: открыть окно, настройки, выйти.
    private func header(_ spec: MenuSpec) -> some View {
        HStack(spacing: 4) {
            PanoWordmark(xHeight: 12)
                .padding(.leading, 2)
            Spacer(minLength: 8)
            iconButton(spec.command(.openWindow(nil)), id: "open")
            iconButton(spec.command(.openWindow(.settings)), id: "settings")
            iconButton(spec.command(.quit), id: "quit")
        }
    }

    @ViewBuilder
    private func iconButton(_ command: MenuCommand?, id: String) -> some View {
        if let command {
            Button {
                perform(command.command)
            } label: {
                Image(systemName: command.symbol ?? PanoIcon.window)
                    .font(.system(size: 14, weight: .regular))
            }
            .buttonStyle(QuietIconButtonStyle(size: 30))
            .disabled(!command.enabled)
            .help(command.shortcut.map { "\(command.title) (⌘\(String($0).uppercased()))" } ?? command.title)
            .accessibilityLabel(command.title)
            .modifier(OptionalShortcut(key: command.shortcut))
            .registerFrame("popover.\(id)")
        }
    }

    private func statusLine(
        _ status: (title: String, subtitle: String?, symbol: String, tone: StatusTone), callToAction: MenuCommand?, secondary: MenuCommand?
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: status.symbol)
                .font(.system(size: 15, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(status.tone.palette)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = status.subtitle {
                    SubtitleWithUndo(model: model, presentation: model.presentation, subtitle: subtitle, size: 11, frameID: "popover.undo")
                }
                if callToAction != nil || secondary != nil {
                    // Призыв и, если есть, второй выход тихой ссылкой рядом: «Спрятать» · «Это другой монитор».
                    HStack(alignment: .center, spacing: 10) {
                        if let action = callToAction {
                            CallToActionLink(title: model.callToActionTitle(StatusCallToAction(title: action.title, command: action.command))) {
                                perform(action.command)
                            }
                            .disabled(!action.enabled || model.activity != nil)
                        }
                        if let action = secondary {
                            SecondaryActionLink(
                                title: model.callToActionTitle(StatusCallToAction(title: action.title, command: action.command)), size: 12
                            ) {
                                perform(action.command)
                            }
                            .disabled(!action.enabled || model.activity != nil)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }

    /// Яркость подключённых экранов — по строке с системным ползунком: путь к яркости — два нажатия, без окна.
    @ViewBuilder
    private var brightnessSection: some View {
        // Второй вход монитора — не отдельный экран: его яркость — это яркость оригинала.
        let monitors = ScreenCards.ordered(model.canvas.monitors).filter { $0.presence == .active && $0.duplicateOf == nil }
        if !monitors.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Яркость")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(monitors) { monitor in
                    brightnessRow(monitor)
                }
            }
        }
    }

    private func brightnessRow(_ monitor: CanvasMonitor) -> some View {
        let slot = monitor.slot
        return HStack(spacing: 8) {
            // Подпись — место экрана, как на плитках схемы выше («левая», «ноутбук»): одно имя у одного экрана.
            Text(monitor.slot.rawValue.capitalizedFirst)
                .font(.system(size: 11))
                .lineLimit(1)
                .frame(width: 66, alignment: .leading)
            PanoSlider(
                value: Binding(
                    get: { Double(model.brightness(for: slot)) },
                    set: { model.setBrightness(Int($0.rounded()), for: slot, persist: false) }
                ),
                in: Double(AppModel.minimumBrightness)...100,
                step: Double(DimmingRules.step),
                // Спокойным цветом: четыре полосы цвета акцента были самым заметным в панели, хотя это не выбор, а уровень.
                tint: Color.secondary,
                accessibilityLabel: "Яркость экрана \(monitor.name)",
                valueText: { "\(Int($0.rounded())) процентов" },
                onEditingChanged: { editing in
                    if !editing { model.persistDimming() }
                }
            )
            .controlSize(.small)
            .registerFrame("popover.brightness.\(slot.rawValue)")
            Text("\(model.brightness(for: slot)) %")
                .font(Typo.number(11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var hairline: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1)
    }

    /// Что программа сделала последним: значок по смыслу, текст до двух строк (числа не отрываются от слов), время справа. Влезает в
    /// две строки — целиком; нет — обрезан по границе слова с «…» так, чтобы уместиться в две (раньше резался на 72 знаках, даже когда
    /// вторая строка была почти пуста). Без приставки «Последнее действие:» — это видно по месту и значку (она нужна строке
    /// системного меню).
    private func lastActionLine(_ last: (title: String, symbol: String, tone: StatusTone), action: LastAction) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.lastActionSpacing) {
            Image(systemName: last.symbol)
                .font(.system(size: 11))
                .foregroundStyle(last.tone.palette)
                .frame(width: Self.lastActionIconWidth)
            Text(Self.lastActionText(action.text))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(RussianText.clock(action.at, timeZone: model.timeZone))
                .font(Typo.number(11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(width: Self.lastActionTimeWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(last.title)
        .registerFrame("popover.lastAction")
    }

    static let lastActionSpacing: CGFloat = 6
    static let lastActionIconWidth: CGFloat = 14
    static let lastActionTimeWidth: CGFloat = 36
    /// Ширина текста строки «Последнее действие»: панель без полей, значок, время и два промежутка.
    static var lastActionTextWidth: CGFloat {
        width - 32 - lastActionIconWidth - lastActionTimeWidth - lastActionSpacing * 2
    }

    /// Текст строки «Последнее действие» для двух строк панели.
    static func lastActionText(_ text: String) -> String {
        LastActionFit.text(RussianText.keepingNumbersWithWords(text), width: lastActionTextWidth, font: .systemFont(ofSize: 11))
    }

    private func relaunchRow(_ command: MenuCommand) -> some View {
        Button {
            perform(command.command)
        } label: {
            Label(command.title, systemImage: command.symbol ?? PanoIcon.relaunch)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(!command.enabled || model.relaunching)
        .registerFrame("popover.relaunch")
    }

    // MARK: Действия

    private func perform(_ command: AppCommand) {
        // Открывалка окна ставится в момент нажатия: у `openWindow` из этой панели есть всё нужное именно сейчас.
        if case .openWindow = command { registerOpener(force: true) }
        model.perform(command)
    }

    /// Открывалка окна нужна и повторному запуску программы; ставим её, как только у вида есть `openWindow`.
    private func registerOpener(force: Bool) {
        guard force || model.windowOpener == nil else { return }
        let open = openWindow
        model.windowOpener = { open(id: MainWindow.sceneID) }
    }
}

private struct OptionalShortcut: ViewModifier {
    let key: Character?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        } else {
            content
        }
    }
}

/// Значок программы в строке меню: шаблонная картинка (macOS красит её сама) с «3/4» и пометками состояния.
public struct MenuBarLabel: View {
    private let model: AppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) {
        self.model = model
    }

    /// Раннее знакомство с `openWindow`: нужно повторному запуску программы, пока владелец ещё не открывал панель.
    private func registerOpener() {
        guard model.windowOpener == nil else { return }
        let open = openWindow
        model.windowOpener = { open(id: MainWindow.sceneID) }
    }

    public var body: some View {
        let presentation = model.presentation
        Image(nsImage: MenuBarGlyphRenderer.image(for: presentation.glyph))
            .accessibilityLabel(presentation.help)
            .task { registerOpener() }
            .onAppear { registerOpener() }
    }
}

/// Текст в заданное число строк заданной ширины: целиком, если влезает, иначе — самое длинное начало по границе слова с «…».
/// Меряет тем же шрифтом системной вёрсткой текста; ширина берётся чуть меньше настоящей, чтобы строка в окне не разошлась с мерой.
enum LastActionFit {
    static func text(_ full: String, width: CGFloat, font: NSFont, lines: Int = 2) -> String {
        let measured = max(1, width - 4)
        guard lineCount(full, width: measured, font: font) > lines else { return full }
        var words = full.components(separatedBy: " ")
        let tail = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "—–-,;:·("))
        while words.count > 1 {
            words.removeLast()
            let candidate = words.joined(separator: " ").trimmingCharacters(in: tail) + "…"
            if lineCount(candidate, width: measured, font: font) <= lines { return candidate }
        }
        // Одно слово длиннее двух строк — режет сама строка (`lineLimit`).
        return full
    }

    /// Сколько строк займёт текст при этой ширине.
    static func lineCount(_ text: String, width: CGFloat, font: NSFont) -> Int {
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        var count = 0
        var index = 0
        while index < layout.numberOfGlyphs {
            var range = NSRange()
            layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
            count += 1
            index = max(index + 1, NSMaxRange(range))
        }
        return max(count, 1)
    }
}
