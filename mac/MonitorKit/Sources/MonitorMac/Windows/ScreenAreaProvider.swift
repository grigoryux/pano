import AppKit
import CoreGraphics
import Foundation
import MonitorCore
import MonitorWindows
import Synchronization

/// Видимые области экранов (без строки меню и Dock) для подтверждённого набора. Единственное место, где переворачивается
/// ось Y: `NSScreen` считает от левого НИЖНЕГО угла главного экрана, всё остальное — от верхнего левого (CG).
///
/// `NSScreen` может отставать от CoreGraphics (CLAUDE.md), поэтому экран `NSScreen` принимается только если его границы
/// после переворота совпали с границами слоя экранов. Не совпали — до полутора секунд ждём, пока AppKit догонит; если и
/// тогда нет, берутся целые границы экрана БЕЗ запаса на строку меню: на внешних экранах её может не быть вовсе, а на
/// главном система сама не пустит окно выше строки меню. Выдуманный запас сдвигал бы окна на каждом проходе.
///
/// Требует, чтобы главный поток обслуживался (`NSScreen` читается только на нём): командная строка, которая ждёт результат,
/// должна крутить главный цикл событий (как `DisplaysRunLoopBridge`), а не блокировать поток. Наглухо заблокированному
/// главному потоку этот поставщик не подходит — там берут `BoundsDisplayAreas`.
public final class ScreenAreaProvider: DisplayAreaProvider {
    /// Сколько раз и с каким шагом перечитываем `NSScreen`, пока он не сошёлся с CoreGraphics.
    static let catchUpAttempts = 15
    static let catchUpStep: Duration = .milliseconds(100)

    /// Одно чтение областей: сами области и признак, что хотя бы для одного экрана пришлось взять целые границы.
    typealias Reading = (areas: [SlotID: DisplayArea], usedFallback: Bool)

    /// Эпохи, для которых ждать уже пробовали и не дождались: повторно по полторы секунды на каждом опросе не ждём.
    private let givenUp = Mutex(Set<Int>())
    private let reader: @Sendable (DisplayEpoch) async -> Reading
    private let sleep: @Sendable (Duration) async throws -> Void

    public init() {
        reader = { epoch in await MainActor.run { Self.read(epoch) } }
        sleep = { try await Task.sleep(for: $0) }
    }

    /// Для проверок: подставные часы и подставное чтение экранов.
    init<C: Clock & Sendable>(clock: C, reader: @escaping @Sendable (DisplayEpoch) async -> Reading) where C.Duration == Duration {
        self.reader = reader
        sleep = { try await clock.sleep(for: $0) }
    }

    public func areas(for epoch: DisplayEpoch) async -> [SlotID: DisplayArea] {
        var result = await reader(epoch)
        guard result.usedFallback, !givenUp.withLock({ $0.contains(epoch.number) }) else { return result.areas }
        for _ in 0..<Self.catchUpAttempts {
            // Отмена (сменилась фаза экранов, система засыпает): не ждали и не дождёмся — выходим сразу. «Сдались» не
            // трогаем: иначе пятнадцать мгновенных заходов на главный поток записали бы эпоху в безнадёжные, хотя
            // дожидаться по-настоящему мы не пробовали.
            do { try await sleep(Self.catchUpStep) } catch { return result.areas }
            result = await reader(epoch)
            if !result.usedFallback { return result.areas }
        }
        givenUp.withLock { _ = $0.insert(epoch.number) }
        return result.areas
    }

    @MainActor
    static func read(_ epoch: DisplayEpoch) -> Reading {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? 0
        var screenByID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screenByID[number.uint32Value] = screen
            }
        }
        var areas: [SlotID: DisplayArea] = [:]
        var usedFallback = false
        for (slot, geometry) in epoch.slots {
            let bounds = geometry.bounds
            if let screen = screenByID[geometry.runtimeID],
               nearlyEqual(flip(screen.frame, primaryHeight: primaryHeight), bounds) {
                areas[slot] = DisplayArea(bounds: bounds, visibleFrame: flip(screen.visibleFrame, primaryHeight: primaryHeight))
            } else {
                areas[slot] = DisplayArea(bounds: bounds)
                usedFallback = true
            }
        }
        return (areas, usedFallback)
    }

    /// Cocoa (начало внизу слева у главного экрана) → CG (начало вверху слева).
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func nearlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}
