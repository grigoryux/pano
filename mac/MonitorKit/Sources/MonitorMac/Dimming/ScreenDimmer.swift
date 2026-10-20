import AppKit
import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Затемнение экранов: тёмный полупрозрачный слой поверх каждого экрана отдельно. У панелей владельца настоящей яркости нет
// (запрос яркости не отвечает, у правой панели через DisplayLink канала нет), поэтому остаётся только слой: картинка
// тускнеет, а подсветка панели остаётся прежней. Включается ТОЛЬКО по просьбе владельца (шаговик в «Настройках»); при нуле окон нет вообще.
//
// Окно слоя — без рамки, не берёт ни фокус, ни мышь (`ignoresMouseEvents`, не может стать главным или ключевым),
// лежит на всех столах и над полноэкранными программами, исключено из снимков экрана (`sharingType = .none`).
// Выходит на экран через `orderFrontRegardless` — это не «активация программы»: фокус у других программ не отбирается.
//
// Экраны опознаются по подписи, как в окне программы: встроенный — «Встроенный дисплей», остальные — имя из паспорта монитора
// (то же, что читает слой экранов). Заданные, но не подключённые экраны слой просто не рисует.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public final class ScreenDimmer {
    /// Предел затемнения, процентов: выше экран перестаёт быть читаемым, и владелец может не найти, как его вернуть.
    public static let maximumPercent = 70

    private final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var overlays: [String: OverlayWindow] = [:]
    private var levels: [String: Int] = [:]
    private var observer: (any NSObjectProtocol)?

    public init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    // MARK: Что просит владелец

    /// Задаёт затемнение по подписям экранов (проценты 0…70). Экраны, которых в словаре нет или у которых 0, не затемняются.
    public func apply(levels newLevels: [String: Int]) {
        var cleaned: [String: Int] = [:]
        for (label, percent) in newLevels where percent > 0 {
            cleaned[label] = min(percent, Self.maximumPercent)
        }
        guard cleaned != levels else { return }
        levels = cleaned
        rebuild()
    }

    /// Убирает затемнение со всех экранов.
    public func removeAll() {
        apply(levels: [:])
    }

    // MARK: Окна слоя

    /// Подпись экрана, как её видит окно программы.
    static func label(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber, CGDisplayIsBuiltin(number.uint32Value) != 0 {
            return "Встроенный дисплей"
        }
        let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Экран" : name
    }

    /// Приводит окна в соответствие заданному: лишние закрываются, нужные создаются или подгоняются под экран и степень.
    private func rebuild() {
        var wanted: [String: (screen: NSScreen, percent: Int)] = [:]
        for screen in NSScreen.screens {
            let label = Self.label(for: screen)
            if let percent = levels[label] { wanted[label] = (screen, percent) }
        }
        for (label, window) in overlays where wanted[label] == nil {
            window.orderOut(nil)
            overlays[label] = nil
        }
        for (label, target) in wanted {
            let window = overlays[label] ?? makeWindow()
            overlays[label] = window
            window.setFrame(target.screen.frame, display: true)
            window.backgroundColor = NSColor.black.withAlphaComponent(CGFloat(target.percent) / 100)
            window.orderFrontRegardless()
        }
    }

    private func makeWindow() -> OverlayWindow {
        let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.sharingType = .none
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.canHide = false
        return window
    }
}
