import AppKit
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Открыта ли панель из строки меню. Пока открыта, стол на ней живой: слой окон читает окна каждые две секунды, — поэтому забытое
// «открыта» стоило бы владельцу батареи. Приходит ли `onDisappear` содержимому `MenuBarExtra` при каждом закрытии, не проверить, не открывая
// панель на экране владельца, поэтому спрашивается само окно панели: на экране ли оно (`occlusionState`). Заодно ничего не читается, пока
// экран погашен.
// ═══════════════════════════════════════════════════════════════════════════════

struct PanelVisibility: NSViewRepresentable {
    /// Панель показалась (`true`) или ушла с экрана (`false`).
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(onChange: onChange) }
    func updateNSView(_ view: Probe, context: Context) { view.onChange = onChange }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.report(false) }

    final class Probe: NSView {
        var onChange: @MainActor (Bool) -> Void
        private var isShown = false

        init(onChange: @escaping @MainActor (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("вид собирается только кодом") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else {
                report(false)
                return
            }
            center.addObserver(self, selector: #selector(windowChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            // Панель стала ключевой — владелец её только что открыл: не ждать, пока оконный сервер посчитает, что она видна.
            center.addObserver(self, selector: #selector(windowOpened), name: NSWindow.didBecomeKeyNotification, object: window)
            windowChanged()
        }

        @objc private func windowChanged() {
            report(window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
        }

        /// Повторное «показалась» не страшно (модель его не заметит), а пропущенное оставило бы панель с позавчерашним столом: система могла
        /// не сказать, что панель закрывали.
        @objc private func windowOpened() {
            guard window?.isVisible == true else { return }
            isShown = false
            report(true)
        }

        func report(_ shown: Bool) {
            guard shown != isShown else { return }
            isShown = shown
            // Не посреди сборки вида: от этого меняется модель, а вид её сейчас читает.
            Task { @MainActor [onChange] in onChange(shown) }
        }
    }
}
