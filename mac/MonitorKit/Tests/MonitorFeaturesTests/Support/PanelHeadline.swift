import Foundation
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Крупная строка панели из строки меню без модели — собрана так же, как её собирает модель (`AppModel.panelHeadline`): вопрос системы,
// предложение прежних профилей или что с выбранным профилем. Для тестов описания панели (`MenuSpec`) и её текстов.
// ═══════════════════════════════════════════════════════════════════════════════

extension DeskHeadline {
    static func panel(
        _ status: RestoreStatus, profile: String? = "Работа", misplacedWindows: Int = 0, autoRestore: Bool = true,
        missing: StatusPresenter.MissingScreen? = nil, setup: DisplayLinkSetup? = nil, duplicate: StatusPresenter.DuplicateScreen? = nil,
        carryOver: CarryOverSource? = nil, now: Date = MonitorFixtures.referenceNow, timeZone: TimeZone = MonitorFixtures.timeZone
    ) -> DeskHeadline {
        DeskHeadline.make(
            banner: SystemBanner.make(
                status, now: now, timeZone: timeZone, autoRestore: autoRestore, missing: missing, setup: setup, duplicate: duplicate,
                place: .panel),
            offer: carryOver.map(CarryOverPrompt.make),
            line: ProfileStatusLine.make(
                status: status, profile: profile, misplacedWindows: misplacedWindows, autoRestore: autoRestore, now: now, timeZone: timeZone),
            place: .panel)
    }
}
