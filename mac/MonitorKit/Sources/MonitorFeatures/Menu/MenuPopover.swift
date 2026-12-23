import AppKit
import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню (`MenuBarExtra` со стилем `.window`) — то, ради чего человек тянется к значку, без открытия окна: крупно —
// состояние, малый живой макет стола с обоями и окнами, профили капсулами, «Запомнить» и «Вернуть», «Возвращать после сна» и яркость
// каждого монитора (как модуль «Дисплей» в Пункте управления).
//
// Тот же язык, что у окна: крупная строка — та же (`HeadlineView`), макет — тот же (`MonitorsCanvas`), мышь над «Вернуть» — окна на нём
// уезжают на места; ниже — спокойные плашки без рамок и линий. Пока панель открыта, стол на ней живой (`AppModel.panelAppeared`).
//
// Текста — минимум (владелец 22.10.2026: «тут текста многовато»): имени профиля в подписи нет — выбранный отмечен капсулой; отмена возврата —
// словом «Отменить» в подписи «Вернула …»; последнее действие — только когда что-то не вышло (удачу видно по состоянию и по кнопке).
//
// Фон — системный (macOS 26 рисует панель сама), своего нет. Кнопки, переключатель и ползунки — системные. Открывает её нажатие
// владельца на значок; окно панели, как у любого поповера, берёт ввод, но сама программа `activate` не зовёт (за этим следит
// scripts/lint.sh). Что показывать — чистое описание `MenuSpec` (проверено тестами без экрана).
// ═══════════════════════════════════════════════════════════════════════════════

public struct MenuPopover: View {
    /// Ширина панели: на макете четырёх мониторов видно значки окон, а имя монитора, ползунок и проценты помещаются в строку.
    public static let width: CGFloat = 360
    private static let margin: CGFloat = 16

    private let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.staticRender) private var staticRender

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        let spec = model.menuSpec
        VStack(alignment: .leading, spacing: 14) {
            header(spec)
            HeadlineView(model: model, headline: spec.headline, place: .panel)
                .frame(maxWidth: .infinity, alignment: .leading)
            MonitorsCanvas(
                canvas: model.canvas, now: model.now, icons: model.icons, wallpapers: model.wallpapers, dimming: model.settings.dimming,
                limits: 64...190, compact: true, unrecognized: model.unrecognizedSlot, returning: model.stageShowsReturned,
                marksMisplaced: spec.headline.explainsRings)
            PopoverArrangementChips(model: model)
            VStack(alignment: .leading, spacing: 9) {
                HeroButtons(model: model, main: spec.headline.main, expands: true)
                if let last = spec.lastAction, let action = model.lastAction, last.tone != .good, last.tone != .neutral {
                    lastActionLine(last, action: action)
                }
            }
            VStack(spacing: 10) {
                AutoRestoreSwitch(model: model, expands: true)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .plate(cornerRadius: Metrics.groupRadius, on: .panel)
                brightness
                if let relaunch = spec.command(.relaunch) { relaunchRow(relaunch) }
            }
        }
        .padding(Self.margin)
        .frame(width: Self.width)
        .motion(Motion.appear, value: spec.headline)
        .onAppear { registerOpener(force: false) }
        .onDisappear { model.panelDisappeared() }
        .background {
            // На листе состояний вида AppKit быть не должно, и следить там не за чем.
            if !staticRender {
                PanelVisibility { shown in
                    if shown { model.panelAppeared() } else { model.panelDisappeared() }
                }
            }
        }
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
        // Круг под значком при наведении шире самого значка: крайний значок стоит у того же края, что кнопки и плашки ниже.
        .padding(.trailing, -6)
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

    // MARK: Яркость

    /// Яркость подключённых мониторов — по строке с системным ползунком: путь к яркости — два нажатия, без окна. Двигают ползунок — монитор
    /// на макете выше темнеет так же, как настоящий.
    @ViewBuilder
    private var brightness: some View {
        // Второй вход монитора — не отдельный монитор: его яркость — это яркость оригинала.
        let monitors = ScreenCards.ordered(model.canvas.monitors).filter { $0.presence == .active && $0.duplicateOf == nil }
        if !monitors.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Яркость")
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 1)
                ForEach(monitors) { monitor in
                    brightnessRow(monitor, label: Self.brightnessLabel(monitor, among: monitors))
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 10)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .plate(cornerRadius: Metrics.groupRadius, on: .panel)
        }
    }

    /// Монитор — тем же именем, что на странице («TriFold-L», «Экран ноутбука»); у двоих оно одно и то же — местом: «Левая».
    static func brightnessLabel(_ monitor: CanvasMonitor, among monitors: [CanvasMonitor]) -> String {
        let shared = monitors.contains { $0.slot != monitor.slot && $0.name == monitor.name }
        return shared || monitor.name.isEmpty ? monitor.slot.rawValue.capitalizedFirst : monitor.name
    }

    private func brightnessRow(_ monitor: CanvasMonitor, label: String) -> some View {
        let slot = monitor.slot
        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.brightnessLabelWidth, alignment: .leading)
                .help(monitor.name)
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
                .contentTransition(.numericText())
                .frame(width: 38, alignment: .trailing)
        }
    }

    /// «Экран ноутбука» — целиком.
    private static let brightnessLabelWidth: CGFloat = 94

    // MARK: Последнее действие

    /// Что не вышло — сразу под кнопками, которые нажали: значок по смыслу, текст до двух строк (числа не отрываются от слов), время справа.
    /// Влезает в две строки — целиком; нет — обрезан по границе слова с «…» так, чтобы уместиться в две. Без приставки «Последнее
    /// действие:» — это видно по месту и значку (она нужна строке системного меню).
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
        width - margin * 2 - lastActionIconWidth - lastActionTimeWidth - lastActionSpacing * 2
    }

    /// Текст строки «Последнее действие» для двух строк панели.
    static func lastActionText(_ text: String) -> String {
        LastActionFit.text(RussianText.keepingNumbersWithWords(text), width: lastActionTextWidth, font: .systemFont(ofSize: 11))
    }

    // MARK: Новая сборка

    private func relaunchRow(_ command: MenuCommand) -> some View {
        Button {
            perform(command.command)
        } label: {
            Label(command.title, systemImage: command.symbol ?? PanoIcon.relaunch)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.panoGlass())
        .controlSize(.large)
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
