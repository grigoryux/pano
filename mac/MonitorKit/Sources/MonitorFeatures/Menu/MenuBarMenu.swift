import AppKit
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Содержимое системного меню (`MenuBarExtra` со стилем `.menu`) и значок в строке меню. Меню — обычное системное,
// не окно-поповер: оно не берёт фокус. Пункты строятся из чистого описания `MenuSpec`; правила «что включено» — там же.
// ═══════════════════════════════════════════════════════════════════════════════

/// Пункты меню по `MenuSpec` модели.
public struct MenuBarMenu: View {
    private let model: AppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ForEach(model.menuSpec.items) { item in
            row(item)
        }
        .onAppear { registerOpener() }
    }

    /// Открывалка окна нужна и повторному запуску программы; ставим её, как только у вида есть `openWindow`.
    private func registerOpener() {
        guard model.windowOpener == nil else { return }
        let open = openWindow
        model.windowOpener = { open(id: MainWindow.sceneID) }
    }

    @ViewBuilder
    private func row(_ item: MenuSpec.Item) -> some View {
        switch item {
        case .status(let title, let symbol, _):
            // Строка состояния — неактивный пункт: читается, но не нажимается.
            Button {} label: {
                Label(title, systemImage: symbol)
            }
            .disabled(true)
        case .lastAction(let title, let symbol, _):
            // Что программа сделала последним: неактивная строка, читается, но не нажимается и ничего не открывает.
            Button {} label: {
                Label(title, systemImage: symbol)
            }
            .disabled(true)
        case .command(let command):
            commandButton(command)
        case .autoRestore(let isOn, let enabled):
            Toggle("Автовосстановление", isOn: Binding(get: { isOn }, set: { model.perform(.setAutoRestore($0)) }))
                .disabled(!enabled)
        case .divider:
            Divider()
        }
    }

    @ViewBuilder
    private func commandButton(_ command: MenuCommand) -> some View {
        let button = Button {
            // Открывалка окна ставится в момент нажатия — у `openWindow` из этого меню есть всё нужное именно сейчас.
            if case .openWindow = command.command {
                let open = openWindow
                model.windowOpener = { open(id: MainWindow.sceneID) }
            }
            model.perform(command.command)
        } label: {
            if let symbol = command.symbol {
                Label(command.title, systemImage: symbol)
            } else {
                Text(command.title)
            }
        }
        .disabled(!command.enabled)
        if let shortcut = command.shortcut {
            button.keyboardShortcut(KeyEquivalent(shortcut), modifiers: .command)
        } else {
            button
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

    /// Раннее знакомство с `openWindow`: нужно повторному запуску программы, пока владелец ещё не открывал меню.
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
