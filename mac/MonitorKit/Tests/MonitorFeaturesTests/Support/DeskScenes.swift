import CoreGraphics
import MonitorCore
@testable import MonitorFeatures

/// Столы заготовок в нужном положении: свалены на ноутбук после сна, переставлены под другой профиль, вернулись на места. Для тестов движения и
/// раскадровки.
enum DeskScenes {
    private typealias F = MonitorFixtures

    /// После сна система свалила окна трёх панелей на экран ноутбука — то, ради чего программа и есть. Каждое окно знает своё место.
    static func heaped() -> DesksSnapshot {
        var desks = F.desks()
        let laptop = F.laptopBounds
        var order = 0
        for index in desks.windows.indices {
            guard let ghost = records[desks.windows[index].id] else { continue }
            let size = desks.windows[index].frame.size
            let fit = CGSize(width: min(size.width, laptop.width * 0.6), height: min(size.height, laptop.height * 0.62))
            desks.windows[index].slot = F.laptop
            desks.windows[index].desktopID = F.Desks.laptop1
            desks.windows[index].frame = CGRect(
                x: laptop.minX + laptop.width * (0.03 + 0.045 * Double(order)), y: laptop.minY + laptop.height * (0.05 + 0.04 * Double(order)),
                width: fit.width, height: fit.height)
            desks.windows[index].misplacedGhostID = ghost
            desks.windows[index].order = order
            order += 1
        }
        return desks
    }

    /// У каждого окна трёх панелей есть место в другом профиле (`evening`).
    static func rearranged(_ desks: DesksSnapshot) -> DesksSnapshot {
        var desks = desks
        for index in desks.windows.indices { desks.windows[index].misplacedGhostID = records[desks.windows[index].id] }
        return desks
    }

    /// Окно заготовок → его запись.
    private static let records = ["9007": "w7", "9008": "w8", "9005": "w5", "9006": "w6", "9001": "w1", "9002": "w2", "9003": "w3", "9004": "w4"]

    /// Окна стоят, где записано: рамок нет.
    static func placed(_ desks: DesksSnapshot, by ghosts: [WindowGhost]) -> DesksSnapshot {
        let bounds = Dictionary(uniqueKeysWithValues: F.monitors().map { ($0.slot, $0.bounds) })
        var desks = desks
        for index in desks.windows.indices {
            guard let ghost = ghosts.first(where: { $0.id == desks.windows[index].misplacedGhostID }), let screen = bounds[ghost.slot] else { continue }
            desks.windows[index].slot = ghost.slot
            desks.windows[index].desktopID = ghost.desktopID
            desks.windows[index].frame = CGRect(
                x: screen.minX + ghost.fraction.minX * screen.width, y: screen.minY + ghost.fraction.minY * screen.height,
                width: ghost.fraction.width * screen.width, height: ghost.fraction.height * screen.height)
            desks.windows[index].misplacedGhostID = nil
        }
        return desks
    }

    /// Другой профиль для тех же окон: на средней — Почта с Заметками, переписка — столбиком слева, Safari на правой.
    static func evening() -> [WindowGhost] {
        let places: [String: (SlotID, CGRect, String)] = [
            "w1": (F.left, CGRect(x: 0.04, y: 0.05, width: 0.44, height: 0.9), F.Desks.left1),
            "w2": (F.left, CGRect(x: 0.52, y: 0.05, width: 0.44, height: 0.9), F.Desks.left1),
            "w3": (F.middle, CGRect(x: 0.56, y: 0.06, width: 0.4, height: 0.88), F.Desks.middle1),
            "w4": (F.middle, CGRect(x: 0.04, y: 0.06, width: 0.49, height: 0.88), F.Desks.middle1),
            "w5": (F.right, CGRect(x: 0.04, y: 0.05, width: 0.62, height: 0.9), F.Desks.right1),
            "w6": (F.right, CGRect(x: 0.69, y: 0.05, width: 0.27, height: 0.42), F.Desks.right1),
            "w8": (F.right, CGRect(x: 0.69, y: 0.52, width: 0.27, height: 0.43), F.Desks.right1),
            "w7": (F.laptop, CGRect(x: 0.34, y: 0.3, width: 0.6, height: 0.62), F.Desks.laptop1),
        ]
        return F.windowGhosts().map { ghost in
            guard let place = places[ghost.id] else { return ghost }
            var copy = ghost
            (copy.slot, copy.fraction, copy.desktopID, copy.state) = (place.0, place.1, place.2, .willMove)
            return copy
        }
    }
}
