import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Приложения по экранам: чистая функция «опрос окон + границы экранов → сводка». Из системы ничего не читает — живой слой и
// координатор подают готовые значения, тесты — подставные.
//
//   • «на виду»: окна, которые видит Accessibility, — обычные (не диалоги и не панели) и не свёрнутые. Экран — тот, чьи границы
//     содержат центр рамки окна (`SlotLookup`, как у планировщика и профиля: второй арифметики нет);
//   • «на других столах»: окна, которые знает только оконный сервер и которые лежат на другом столе (`otherSpace`) известного
//     приложения. Экран — по центру их границ. Свёрнутые, окна скрытых приложений, служебные и «на экране, но Accessibility их не
//     отдаёт» не считаются нигде. Оконный сервер ролей окон не называет, поэтому число окон на других столах приблизительное
//     (в нём могут быть и вспомогательные окна приложения);
//   • окно, центр которого не попал ни в один подтверждённый экран, пропускается;
//   • приложения на экране идут по убыванию числа окон, при равенстве — по идентификатору: порядок не зависит от порядка опроса.
//
// ⛔ Идентификаторы пакетов нужны только значкам в окне программы: функция их никуда не пишет, а сводка живёт в памяти.
// ═══════════════════════════════════════════════════════════════════════════════

enum ScreenAppsComposer {
    /// - Parameter slotBounds: границы экранов подтверждённого набора (общие координаты CG).
    /// - Returns: по сводке на КАЖДЫЙ экран набора (в том числе пустой), по порядку места экрана.
    static func compose(scan: WindowScan, slotBounds: [SlotID: CGRect]) -> [ScreenAppsSummary] {
        var here: [SlotID: [String: Int]] = [:]
        for window in scan.windows where window.isStandard && !window.isMinimized {
            guard let slot = SlotLookup.slot(containingCenterOf: window.frame, in: slotBounds) else { continue }
            here[slot, default: [:]][window.bundleID, default: 0] += 1
        }
        var otherDesktops: [SlotID: [String: Int]] = [:]
        for window in scan.cgOnly where window.classification == .otherSpace {
            guard let bundleID = window.bundleID,
                  let slot = SlotLookup.slot(containingCenterOf: window.bounds, in: slotBounds) else { continue }
            otherDesktops[slot, default: [:]][bundleID, default: 0] += 1
        }
        return slotBounds.keys.sorted().map { slot in
            ScreenAppsSummary(slot: slot, here: ranked(here[slot]), otherDesktops: ranked(otherDesktops[slot]))
        }
    }

    private static func ranked(_ counts: [String: Int]?) -> [AppCount] {
        (counts ?? [:])
            .map { AppCount(bundleID: $0.key, windows: $0.value) }
            .sorted { $0.windows != $1.windows ? $0.windows > $1.windows : $0.bundleID < $1.bundleID }
    }
}
