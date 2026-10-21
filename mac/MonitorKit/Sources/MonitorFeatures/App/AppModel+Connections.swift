import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Подключение мониторов в окне: какой монитор подключён через DisplayLink (картинку сжимает и передаёт по USB программа DisplayLink
// Manager), почему такой монитор после сна приходит позже, и что делать, если программа выключена — «Запустить DisplayLink Manager».
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    /// Кого не хватает в наборе — для «Ждём TriFold-R», «Подключено N из M мониторов» и «„Вернуть“ заработает, когда подключится …».
    /// DisplayLink Manager выключен — тот монитор, что был подключён через DisplayLink (а если таких в этом запуске не видели, но адаптер
    /// подключён и пропал ровно один, — он); иначе по имени, только когда пропал ровно один монитор.
    public var missingScreen: StatusPresenter.MissingScreen? {
        let absent = canvas.monitors.filter(\.isGhost)
        guard !absent.isEmpty else { return nil }
        let viaDisplayLink = absent.filter { $0.link == .displayLink }
        if let driver = canvas.displayLink, driver.isOff,
           let target = viaDisplayLink.first ?? (driver.adapterConnected && absent.count == 1 ? absent.first : nil) {
            return StatusPresenter.MissingScreen(name: target.name, viaDisplayLink: true, displayLinkOff: true)
        }
        guard absent.count == 1, let only = absent.first else { return nil }
        return StatusPresenter.MissingScreen(name: only.name, viaDisplayLink: only.link == .displayLink, displayLinkOff: false)
    }

    /// «Запустить DisplayLink Manager» (без захвата фокуса) и перечитать холст. Монитор появится сам, когда программа поднимется, — его
    /// приход слой экранов увидит как обычное подключение.
    func startDisplayLink() async {
        let result = await displays.startDisplayLink()
        show(ActionMessages.displayLinkStarted(result))
        await reloadCanvas()
    }
}
