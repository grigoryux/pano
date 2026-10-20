import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Опрос окон со столами — ОДИН для координатора окон и сухого прогона (`LiveWindowDryRun`): иначе `--dry-run-plan` разошёлся бы
// с живым планом. Порядок: раскладка столов → опрос окон (Accessibility + опись сервера, до 12 с) → столы окон опроса → раскладка
// ещё раз. Решения по столам (запрет пары, «Запомнить» по столам, «на столе N») принимаются только по НАДЁЖНЫМ столам опроса:
//
//   • источник точный (файл настроек отстаёт и путает открытый стол — по нему не решаем ничего);
//   • раскладка до и после опроса одна и та же: открытый стол ни одного экрана не сменился, столы не переставляли. Иначе окна
//     опроса — с разных столов, и столы этого опроса «неизвестны» (`desktopsChangedDuringScan`).
//
// Стол видимого окна — ОТКРЫТЫЙ стол его экрана: ответ системы по окну нужен лишь, чтобы узнать «на всех столах». Невидимое окно
// (свёрнутое, окна скрытого приложения, окна «только сервера») — по ответу системы. Окно Accessibility без номера (пары с окном
// сервера нет) — «неизвестно».
// ═══════════════════════════════════════════════════════════════════════════════

public enum DesktopScan {
    public static func scan(source: any WindowSource, desktops: any DesktopSource, slots: [SlotID: DisplayGeometry]) async -> WindowScan {
        let before = DesktopLayout.make(await desktops.reading(), slots: slots)
        let scan = await source.scan()
        let numbers = scan.windows.compactMap(\.windowNumber) + scan.cgOnly.map(\.number)
        let answers = before.source == .exact && !numbers.isEmpty ? await desktops.desktops(of: numbers) : [:]
        let after = DesktopLayout.make(await desktops.reading(), slots: slots)
        return annotate(scan, before: before, after: after, answers: answers, slotBounds: slots.mapValues(\.bounds))
    }

    /// Столы окон опроса по раскладкам до и после и ответам источника. Чистая функция.
    public static func annotate(
        _ scan: WindowScan, before: DesktopLayout, after: DesktopLayout, answers: [Int: [String]], slotBounds: [SlotID: CGRect]
    ) -> WindowScan {
        var scan = scan
        scan.desktopLayout = after
        scan.desktopsReliable = false
        scan.desktopsChangedDuringScan = false
        for index in scan.windows.indices { scan.windows[index].desktop = .unknown }
        for index in scan.cgOnly.indices { scan.cgOnly[index].desktop = .unknown }
        guard after.source == .exact else { return scan }
        guard before == after else {
            scan.desktopsChangedDuringScan = true
            return scan
        }
        scan.desktopsReliable = true
        for index in scan.windows.indices {
            let window = scan.windows[index]
            guard let number = window.windowNumber else { continue }
            let base = DesktopAnnotator.desktop(answer: answers[number])
            guard scan.onScreenNumbers.contains(number), !window.isMinimized else {
                scan.windows[index].desktop = base
                continue
            }
            if base == .all {
                scan.windows[index].desktop = .all
            } else if let slot = SlotLookup.slot(containingCenterOf: window.frame, in: slotBounds), let open = after.screen(slot)?.current {
                scan.windows[index].desktop = .on(open.id)
            }
        }
        for index in scan.cgOnly.indices {
            scan.cgOnly[index].desktop = DesktopAnnotator.desktop(answer: answers[scan.cgOnly[index].number])
        }
        return scan
    }
}
