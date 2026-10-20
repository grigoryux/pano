import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Стол на странице окна: какой рабочий стол показывает плитка каждого экрана, правая панель и «Стекло окна».
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    // MARK: Рабочие столы на плитках

    /// Какой стол показывает плитка экрана: выбранный владельцем, иначе открытый. `nil` — столы неизвестны.
    public func shownDesktopID(for slot: SlotID) -> String? {
        if let viewed = viewedDesktops[slot] { return viewed }
        return canvas.desktops(for: slot)?.current?.id
    }

    /// Плитка показывает не открытый сейчас стол.
    public func isViewingOtherDesktop(on slot: SlotID) -> Bool {
        viewedDesktops[slot] != nil
    }

    /// Показать на плитке стол `id` (точка под плиткой или строка карточки экрана). Открытый стол или повторное нажатие на
    /// выбранный — вернуться к открытому. Это только просмотр: переключать столы macOS программа не умеет и не пытается.
    public func viewDesktop(_ id: String, on slot: SlotID) {
        let current = canvas.desktops(for: slot)?.current?.id
        if id == current || viewedDesktops[slot] == id {
            viewedDesktops[slot] = nil
        } else if canvas.desktops(for: slot)?.desktops.contains(where: { $0.id == id }) == true {
            viewedDesktops[slot] = id
        }
    }

    /// После перечитывания столов: выбранный стол открылся или пропал — плитка возвращается к открытому.
    func dropStaleViewedDesktops() {
        guard !viewedDesktops.isEmpty else { return }
        var kept: [SlotID: String] = [:]
        for (slot, id) in viewedDesktops {
            guard let screen = canvas.desktops(for: slot), let desktop = screen.desktops.first(where: { $0.id == id }) else { continue }
            if !desktop.isCurrent { kept[slot] = id }
        }
        if kept != viewedDesktops { viewedDesktops = kept }
    }

    // MARK: Правая панель

    /// Значок шапки: открыть панель; повторное нажатие на открытую — закрыть.
    public func togglePane(_ pane: Pane) {
        selectedPane = selectedPane == pane ? .now : pane
    }

    /// Закрыть правую панель.
    public func closeInspector() {
        selectedPane = .now
    }

    // MARK: Стекло окна

    /// «Стекло окна»: 0 — сплошная подложка, 1 — самое прозрачное. `persist: false` — пока тянут ползунок: окно меняется сразу,
    /// файл настроек пишется один раз в конце (`persistWindowGlass`).
    public func setWindowGlass(_ amount: Double, persist: Bool = true) {
        let value = (WindowGlassDefaults.clamped(amount) / WindowGlassDefaults.step).rounded() * WindowGlassDefaults.step
        guard value != settings.windowGlass else {
            if persist { persistWindowGlass() }
            return
        }
        settings.windowGlass = value
        if persist {
            settingsStore.save(settings)
            windowGlassNeedsSave = false
        } else {
            windowGlassNeedsSave = true
        }
    }

    /// Записывает «Стекло окна», если оно менялось без записи.
    public func persistWindowGlass() {
        guard windowGlassNeedsSave else { return }
        settingsStore.save(settings)
        windowGlassNeedsSave = false
    }
}
