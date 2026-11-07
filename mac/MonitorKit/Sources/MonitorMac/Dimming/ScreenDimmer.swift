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
// Экраны опознаются по подписи, как в окне программы (`DisplayMapping.label` в мосте): встроенный — «Экран ноутбука», остальные —
// имя из паспорта монитора (то же, что читает слой экранов), безымянный — «Монитор». Подписи обязаны совпадать с мостом: иначе
// затемнение молча не находит экран. Заданные, но не подключённые экраны слой просто не рисует.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
public final class ScreenDimmer {
    /// Предел затемнения, процентов: выше экран перестаёт быть читаемым, и владелец может не найти, как его вернуть.
    public static let maximumPercent = 70

    private final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Окна слоя по номеру экрана в системе (а не по подписи): два экрана с одинаковым именем получают по своему окну.
    private var overlays: [UInt32: OverlayWindow] = [:]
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
    /// Окна пересобираются и при неизменных уровнях: имя экрана может прийти от системы позже самого экрана (`NSScreen` отстаёт от
    /// CoreGraphics), и тогда следующий же вызов (модель зовёт его при каждом перечитывании экранов) находит и затемняет экран.
    public func apply(levels newLevels: [String: Int]) {
        var cleaned: [String: Int] = [:]
        for (label, percent) in newLevels where percent > 0 {
            cleaned[label] = min(percent, Self.maximumPercent)
        }
        levels = cleaned
        rebuild()
    }

    /// Убирает затемнение со всех экранов.
    public func removeAll() {
        apply(levels: [:])
    }

    // MARK: Окна слоя

    /// Подпись экрана, как её видит окно программы (`DisplayMapping.builtInLabel` и `unnamedLabel` в мосте).
    static func label(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber, CGDisplayIsBuiltin(number.uint32Value) != 0 {
            return "Экран ноутбука"
        }
        let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Монитор" : name
    }

    /// Номер экрана в системе (`NSScreenNumber`).
    private static func number(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Приводит окна в соответствие заданному: лишние закрываются, нужные создаются или подгоняются под экран и степень.
    private func rebuild() {
        var wanted: [UInt32: (screen: NSScreen, percent: Int)] = [:]
        for screen in NSScreen.screens {
            // Видеоповтор показывает картинку оригинала, и подпись у него та же: слой лёг бы на его невидимый вход второй раз.
            guard let number = Self.number(of: screen), CGDisplayMirrorsDisplay(number) == kCGNullDirectDisplay,
                  let percent = levels[Self.label(for: screen)] else { continue }
            wanted[number] = (screen, percent)
        }
        for (number, window) in overlays where wanted[number] == nil {
            window.orderOut(nil)
            overlays[number] = nil
        }
        for (number, target) in wanted {
            let existing = overlays[number]
            let window = existing ?? makeWindow()
            overlays[number] = window
            // Пересборка идёт часто (модель зовёт её при каждом перечитывании экранов, то есть примерно раз в две секунды): окно
            // трогаем только когда что-то изменилось, а «на передний план» просим только новое или скрытое окно.
            var changed = existing == nil
            if window.frame != target.screen.frame {
                window.setFrame(target.screen.frame, display: true)
                changed = true
            }
            let color = NSColor.black.withAlphaComponent(CGFloat(target.percent) / 100)
            if window.backgroundColor != color {
                window.backgroundColor = color
                changed = true
            }
            if changed || !window.isVisible { window.orderFrontRegardless() }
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
