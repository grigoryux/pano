import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню (`MenuBarExtra` со стилем `.window`): состояние, малый стол, «Запомнить» и «Вернуть», «Возвращать само» —
// то, ради чего человек тянется к значку, без открытия окна. Открывает её нажатие владельца на значок; окно панели, как у любого
// поповера, берёт ввод, но сама программа `activate` не зовёт (за этим следит scripts/lint.sh). Рисуется по `MenuSpec` — чистому
// описанию, где проверены правила «что включено, что показывать» — и своими элементами: системные на AppKit листы состояний не рисуют.
// ═══════════════════════════════════════════════════════════════════════════════

public struct MenuPopover: View {
    /// Ширина панели: три кнопки-значка в углу и две равные кнопки помещаются без сжатия подписей.
    public static let width: CGFloat = 344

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
                statusBlock(status, callToAction: spec.callToAction)
            }
            MonitorsCanvas(canvas: model.canvas, now: model.now, limits: 64...116, padding: 3, compact: true)
            VStack(spacing: 6) {
                HeroButtons(model: model, expands: true, includesUndo: false)
                if let undo = spec.command(.undo) { quietRow(undo) }
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            AutoRestoreSwitch(model: model, switchOnRight: true)
            if let last = spec.lastAction { lastActionLine(last) }
            if let relaunch = spec.command(.relaunch) { relaunchRow(relaunch) }
        }
        .padding(16)
        .frame(width: Self.width)
        .onAppear { registerOpener(force: false) }
    }

    // MARK: Части

    /// Имя и три значка: открыть окно, настройки, выйти.
    private func header(_ spec: MenuSpec) -> some View {
        HStack(spacing: 12) {
            Wordmark()
            Spacer(minLength: 8)
            IconPill([
                pillItem(spec.command(.openWindow(nil)), id: "open"),
                pillItem(spec.command(.openWindow(.settings)), id: "settings"),
                pillItem(spec.command(.quit), id: "quit"),
            ].compactMap { $0 })
        }
    }

    private func pillItem(_ command: MenuCommand?, id: String) -> IconPillItem? {
        guard let command else { return nil }
        return IconPillItem(id: id, symbol: command.symbol ?? "circle", label: command.title, shortcut: command.shortcut) {
            perform(command.command)
        }
    }

    private func statusBlock(
        _ status: (title: String, subtitle: String?, symbol: String, tone: StatusTone), callToAction: MenuCommand?
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: status.symbol, tone: status.tone.palette, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title)
                    .font(.system(size: 16, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = status.subtitle {
                    Text(subtitle)
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let action = callToAction {
                    CallToActionLink(title: action.title, tone: status.tone.palette) { perform(action.command) }
                }
            }
        }
    }

    /// «Отменить последний возврат»: тихая строка под главными кнопками, пока есть что отменять.
    private func quietRow(_ command: MenuCommand) -> some View {
        Button {
            perform(command.command)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: command.symbol ?? "circle")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(model.activity == .undoing ? Activity.undoing.title : command.title)
                    .font(Typo.row)
                Spacer(minLength: 4)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!command.enabled || (model.activity != nil && model.activity != .undoing))
        .registerFrame("popover.undo")
    }

    private func lastActionLine(_ last: (title: String, symbol: String, tone: StatusTone)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: last.symbol)
                .font(Typo.caption)
                .foregroundStyle(last.tone.palette)
            Text(last.title)
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .registerFrame("popover.lastAction")
    }

    private func relaunchRow(_ command: MenuCommand) -> some View {
        Button {
            perform(command.command)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: command.symbol ?? "arrow.clockwise.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.blue)
                Text(command.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(GlassButtonStyle(.regular))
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
