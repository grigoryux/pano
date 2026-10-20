import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures

/// Что именно сдвигать в живой проверке записи — по тому, какие экраны подключены. Чистая функция.
enum WriteCheckChoice {
    enum Outcome: Equatable {
        case run(WriteCheckKind)
        /// Проверку не начать, и вот почему словами.
        case refuse(String)
    }

    static func kind(for check: WriteCheck, snapshot: DisplaySnapshot, document: LayoutDocument) -> Outcome {
        let resolutions = IdentityResolver.resolve(displays: snapshot.active, assignments: document.assignments, overrides: document.overrides)
        // Внешние панели с местами, слева направо. Встроенный экран не сдвигаем: на нём меню и Dock.
        let external: [(display: ObservedDisplay, slot: SlotID)] = snapshot.active
            .filter { !$0.evidence.isBuiltin }
            .compactMap { display in
                resolutions.first { $0.runtimeID == display.runtimeID }?.slot.map { (display, $0) }
            }
            .sorted { $0.display.bounds.minX < $1.display.bounds.minX }
        switch check {
        case .swapNeighbors:
            // Первая пара внешних панелей одного размера слева направо: у владельца это левая и средняя.
            for (index, first) in external.enumerated() {
                for second in external[(index + 1)...] where second.display.bounds.size == first.display.bounds.size {
                    return .run(.swap(first.slot, second.slot))
                }
            }
            return .refuse("для этой проверки нужны две внешние панели одного размера с сохранёнными местами")
        case .nudgeRightmost:
            guard let rightmost = external.last else {
                return .refuse("для этой проверки нужна внешняя панель с сохранённым местом")
            }
            return .run(.nudge(rightmost.slot, dy: WriteCheck.nudgePoints))
        }
    }
}
