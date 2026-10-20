import CoreGraphics
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Значок приложения на мини-окне — в видимой части окна, а не по центру рамки: на живом столе владельца развёрнутые окна лежат
// сзади, и их значки по центру закрывали передние окна (из семи приложений был виден один значок).
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Значок на мини-окне — в видимой части окна")
struct IconPlacementTests {
    let maxSize: (CGRect) -> CGFloat = { min(min($0.width, $0.height) * 0.42, 28) }

    @Test("Окно одно: значок по центру, полного размера")
    func singleWindow() throws {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 120)
        let spot = try #require(IconPlacement.spots(for: [rect], maxSize: maxSize).first ?? nil)
        #expect(spot.center == CGPoint(x: 100, y: 60))
        #expect(spot.size == 28)
    }

    @Test("Развёрнутое окно сзади, спереди окно на левые две трети: значок заднего — в открытой полосе справа, переднего — по его центру")
    func backWindowShowsInStrip() throws {
        let back = CGRect(x: 0, y: 0, width: 300, height: 200)
        let front = CGRect(x: 0, y: 0, width: 200, height: 200)
        let spots = IconPlacement.spots(for: [back, front], maxSize: maxSize)
        let backSpot = try #require(spots[0])
        #expect(backSpot.center.x > 200 && backSpot.center.x < 300, "в полосе 200…300: \(backSpot)")
        #expect(abs(backSpot.center.y - 100) < 0.5)
        #expect(spots[1]?.center == CGPoint(x: 100, y: 100))
    }

    @Test("Окно сзади закрыто целиком или видна только щель — значка нет (лучше без значка, чем значок поверх чужого окна)")
    func coveredWindowHasNoIcon() {
        let back = CGRect(x: 10, y: 10, width: 100, height: 80)
        #expect(IconPlacement.spots(for: [back, CGRect(x: 0, y: 0, width: 200, height: 200)], maxSize: maxSize)[0] == nil)
        let sliver = IconPlacement.spots(for: [back, CGRect(x: 12, y: 10, width: 100, height: 80)], maxSize: maxSize)
        #expect(sliver[0] == nil, "щель в 2 точки — не место для значка")
        let stacked = IconPlacement.spots(for: [back, back], maxSize: maxSize)
        #expect(stacked[0] == nil && stacked[1] != nil, "два окна одно на другом: значок у переднего")
    }

    @Test("Видимая часть — буквой Г: значок встаёт в самый «квадратный» кусок, а не в длинную узкую полосу")
    func prefersSquareArea() throws {
        let back = CGRect(x: 0, y: 0, width: 400, height: 300)
        // Спереди окно закрывает всё, кроме полосы 20 точек сверху и квадрата 120×120 справа снизу.
        let front = CGRect(x: 0, y: 20, width: 280, height: 280)
        let spot = try #require(IconPlacement.spots(for: [back, front], maxSize: maxSize)[0])
        #expect(spot.center.x > 280 && spot.center.y > 20, "в правой части: \(spot)")
        #expect(spot.size >= 11)
    }
}
