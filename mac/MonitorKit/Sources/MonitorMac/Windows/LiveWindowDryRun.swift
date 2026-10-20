import Foundation
import MonitorCore
import MonitorWindows

/// Сухой прогон восстановления окон для `--dry-run-plan`: ТОЛЬКО ЧТЕНИЕ. Берёт сохранённый профиль набора экранов,
/// читает живые окна и строит план «сдвинула бы N окон». Перемещатель здесь не создаётся вовсе, поэтому записать
/// в окно этот путь не может по построению.
public enum LiveWindowDryRun {
    public enum Outcome: Sendable, Equatable {
        case plan(RestorePlan)
        /// Для этого набора экранов окон не сохранено.
        case noProfile
        /// Accessibility не доверяет процессу (проба — чтение окон Finder).
        case noPermission
        /// Файл профилей записан более новой сборкой: прочитать его нельзя.
        case newerSchema
    }

    /// - Parameter areas: откуда брать видимые области экранов. По умолчанию — границы экранов без `NSScreen` и без
    ///   главного потока: командная строка, которая ждёт результат, заблокировав главный поток, иначе повисла бы
    ///   навсегда. Оболочка программы может передать `ScreenAreaProvider()`.
    public static func run(
        store: WindowsStore,
        epoch: DisplayEpoch,
        areas: any DisplayAreaProvider = BoundsDisplayAreas()
    ) async -> Outcome {
        let loaded = store.load()
        if case .newerSchema = loaded { return .newerSchema }
        let document = loaded.document
        guard let profile = document.profile(for: epoch.fingerprint), profile.activeLayer != nil else { return .noProfile }
        guard await AXPermissionProbe().isTrusted() else { return .noPermission }
        let scan = await AXWindowSource(registry: AXRegistry()).scan()
        let displayAreas = await areas.areas(for: epoch)
        let plan = RestorePlanner.plan(
            records: profile.activeRecords,
            scan: scan,
            areas: displayAreas,
            options: PlanOptions(minimumSizes: document.minimumSizes)
        )
        return .plan(plan)
    }
}
