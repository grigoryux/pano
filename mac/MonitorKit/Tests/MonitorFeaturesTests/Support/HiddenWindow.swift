import AppKit
import Foundation
import MonitorDesign
import SwiftUI
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Невидимое окно для тестов вида (по образцу DeskOS, коммит 0e5337c): настоящее окно программы поднимается в окне
// за пределами всех экранов, и в него нажимают настоящими событиями мыши — так, как нажал бы человек.
//
// Окно прозрачное, стоит далеко за экранами, не активируется и не ловит мышь, а процесс тестов вообще не имеет права
// показывать окна (политика «запрещено»): на экране владельца ничего не появляется, курсор и клавиатура не
// затрагиваются. Нужен лишь номер окна, чтобы событие мыши дошло до его вида.
//
// ⚠️ Окно «прибито» (`OffscreenWindow.pin`): лист или диалог, прикреплённый к окну за экраном, заставляет AppKit двигать
// окно на экран (замер DeskOS 15.10.2026). У нашего окна листов нет (удаление профиля подтверждается в строке), но
// «прибивка» оставлена: любое будущее окно тестов, которое может получить лист, обязано быть таким же.
// ⚠️ Окну тестов не менять `styleMask` (с заголовком система тоже тянет окно на экран) и не нажимать в выделяемый текст.
// ═══════════════════════════════════════════════════════════════════════════════

/// Окно тестов: за пределами экрана и такое остаётся. После `pin()` любые перемещения окна отклоняются (размер меняться может).
final class OffscreenWindow: NSWindow {
    private var pinned: NSPoint?

    /// Зафиксировать нынешнее положение окна.
    func pin() { pinned = frame.origin }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(pinned ?? point)
    }

    override func setFrameTopLeftPoint(_ point: NSPoint) {
        if pinned == nil { super.setFrameTopLeftPoint(point) }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(pinned.map { NSRect(origin: $0, size: frameRect.size) } ?? frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(pinned.map { NSRect(origin: $0, size: frameRect.size) } ?? frameRect, display: displayFlag, animate: pinned == nil && animateFlag)
    }
}

@MainActor
final class HiddenWindow {
    let window: OffscreenWindow
    let host: NSView
    let size: NSSize
    /// Рамки элементов, которые вид записывает по именам (`registerFrame`), в координатах окна сверху вниз.
    let frames = FrameRegistry()

    init<Content: View>(_ content: Content, size: NSSize = NSSize(width: 1320, height: 1300)) {
        _ = NSApplication.shared
        self.size = size
        let registry = frames
        let host = NSHostingView(rootView: AnyView(content.environment(\.frameRegistry, registry)))
        let window = OffscreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.pin()
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        window.orderBack(nil)
        self.window = window
        self.host = host
    }

    /// Дать окну разложиться (SwiftUI делает это не сразу).
    func settle(_ milliseconds: Int = 400) async {
        for _ in 0..<max(1, milliseconds / 20) {
            try? await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
    }

    /// Ждёт, пока вид запишет рамку элемента (после раскладки). Срок — шагами, а не часами (см. `eventually`).
    func frame(_ id: String, steps: Int = 150) async -> CGRect? {
        var done = 0
        while frames.frame(id) == nil, done < steps {
            await settle(40)
            done += 1
        }
        return frames.frame(id)
    }

    /// Ждёт, пока вид уберёт рамку элемента: уход вида бывает анимацией (у строки состояния — до полсекунды), и рамка стирается, когда
    /// вид правда исчез. `true` — рамки больше нет. Срок — шагами, как у `frame`.
    func gone(_ id: String, steps: Int = 60) async -> Bool {
        var done = 0
        while frames.frame(id) != nil, done < steps {
            await settle(40)
            done += 1
        }
        return frames.frame(id) == nil
    }

    /// Точка окна в координатах AppKit (начало — левый нижний угол) по точке из рамок (начало — левый верхний). Высота — у самого
    /// содержимого: окно могло поменять размер под вид.
    func appKitPoint(_ point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: host.bounds.height - point.y)
    }

    /// Системный элемент AppKit (переключатель, ползунок) внутри рамки с этим именем. Такие элементы НЕЛЬЗЯ нажимать синтетическим
    /// событием мыши: на нажатии у AppKit свой цикл слежения, он ждёт отпускания из очереди и вешает процесс тестов (замер 20.10).
    /// Поэтому тест находит сам элемент и проверяет, что он достижим (`hitTest` в его центр попадает в него, а не в обводку поверх),
    /// а действует его же средствами (`performClick`, значение + `sendAction`).
    func nativeControl<T: NSControl>(_ type: T.Type, in id: String) async -> T? {
        guard let frame = await frame(id) else { return nil }
        var found: T?
        func walk(_ view: NSView) {
            for sub in view.subviews where found == nil {
                if let control = sub as? T, !control.isHidden {
                    let inWindow = control.convert(control.bounds, to: nil)
                    let top = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
                    if frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: top.midX, y: top.midY)) { found = control; return }
                }
                walk(sub)
            }
        }
        walk(host)
        return found
    }

    /// Нажатие владельца попало бы в этот элемент: `hitTest` в его центр возвращает его самого (или его часть), а не обводку сверху.
    func isReachable(_ control: NSView) -> Bool {
        let inWindow = control.convert(control.bounds, to: nil)
        guard let hit = host.hitTest(NSPoint(x: inWindow.midX, y: inWindow.midY)) else { return false }
        return hit === control || hit.isDescendant(of: control)
    }

    /// Нажатие левой кнопкой в точке окна (координаты сверху вниз, как у рамок).
    func click(at point: CGPoint) {
        let location = appKitPoint(point)
        let stamp = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: location, modifierFlags: [], timestamp: stamp, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ), let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: location, modifierFlags: [], timestamp: stamp + 0.01, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        ) else { return }
        window.sendEvent(down)
        window.sendEvent(up)
    }

    /// Нажатие по центру элемента с этим именем. `false` — вид такой рамки не записал. Перед нажатием окну даётся
    /// перерисоваться: после изменения модели кнопка включается и встаёт на место не мгновенно, а человек так быстро
    /// не нажимает.
    @discardableResult
    func click(_ id: String) async -> Bool {
        await settle(150)
        guard let frame = await frame(id) else { return false }
        click(at: CGPoint(x: frame.midX, y: frame.midY))
        return true
    }

    /// Перетаскивание левой кнопкой: нажать в одной точке, провести к другой и отпустить (координаты сверху вниз).
    func drag(from start: CGPoint, to end: CGPoint, steps: Int = 14) {
        let stamp = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType, _ point: CGPoint, _ delay: Double) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: appKitPoint(point), modifierFlags: [], timestamp: stamp + delay, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        var events: [NSEvent] = []
        if let down = event(.leftMouseDown, start, 0) { events.append(down) }
        for step in 1...steps {
            let fraction = Double(step) / Double(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
            if let moved = event(.leftMouseDragged, point, 0.01 * Double(step)) { events.append(moved) }
        }
        if let up = event(.leftMouseUp, end, 0.01 * Double(steps + 1)) { events.append(up) }
        for item in events { window.sendEvent(item) }
    }

    /// Клавиша Esc этому окну (как сочетание клавиш: так её разбирает SwiftUI у `.keyboardShortcut(.cancelAction)`). Событие идёт
    /// прямо окну тестов, а не в систему: клавиатура владельца не затрагивается. `true` — окно нашло, кому её отдать.
    @discardableResult
    func pressEscape() -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53
        ) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// Набрать текст в системное поле ввода с этим именем рамки — так же, как печатает человек: поле становится первым в окне, текст идёт
    /// через его редактор (`insertText`), и поле сообщает о правке своему виду (привязка SwiftUI обновляется). Клавиатура владельца не
    /// затрагивается: ни одно событие не уходит в систему. Прежний текст поля заменяется. `false` — поля нет или оно не взяло ввод.
    @discardableResult
    func type(_ text: String, into id: String) async -> Bool {
        guard let field = await nativeControl(NSTextField.self, in: id) else { return false }
        guard window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView else { return false }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        await settle(100)
        return true
    }

    /// Return в поле, где стоит ввод: так же, как клавиша, — поле заканчивает правку и отдаёт своё действие (`onSubmit`). `false` — ввода
    /// ни в каком поле нет.
    @discardableResult
    func pressReturn() -> Bool {
        guard let editor = window.firstResponder as? NSTextView else { return false }
        editor.insertNewline(nil)
        return true
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    /// Снимок настоящей отрисовки окна (как его рисует AppKit с системными списками и ползунками, а не `ImageRenderer` листов).
    /// Окно за экранами и прозрачное: снимок берётся из слоёв самого вида, экран владельца не читается.
    func image(scale: CGFloat = 2) -> CGImage? {
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        guard size.width > 0, size.height > 0, let layer = host.layer,
              let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        // Под видом — цвет окна в его теме: у окна тестов фона нет, и прозрачное на снимке читалось бы белым (шапка — белым по белому).
        var fill = CGColor(gray: 0.5, alpha: 1)
        window.effectiveAppearance.performAsCurrentDrawingAppearance { fill = NSColor.windowBackgroundColor.cgColor }
        context.setFillColor(fill)
        context.fill(CGRect(origin: .zero, size: size))
        // Слой вида сам лежит «сверху вниз», а растр CoreGraphics — «снизу вверх»: переворачиваем, чтобы снимок был не вверх ногами.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        return context.makeImage()
    }

    /// Тот же снимок — в PNG.
    @discardableResult
    func snapshot(to url: URL, scale: CGFloat = 2) -> Bool {
        image(scale: scale).map { Self.write($0, to: url) } ?? false
    }

    static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
