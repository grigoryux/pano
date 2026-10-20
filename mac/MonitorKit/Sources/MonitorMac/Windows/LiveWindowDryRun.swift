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

    /// План строится по тем же видимым областям экранов (без строки меню и Dock), что и у живого слоя (`ScreenAreaProvider`):
    /// с целыми границами экрана окно у верхнего края считалось бы стоящим на месте, а программа на деле опустила бы его
    /// под строку меню, и «сдвинула бы N» расходилось бы с настоящим планом.
    ///
    /// `ScreenAreaProvider` читает `NSScreen` на главном потоке, поэтому вызывающий ждёт результат, КРУТЯ главный цикл
    /// событий (`DisplaysRunLoopBridge`), а не блокируя поток.
    /// Столы — тем же опросом со столами (`DesktopScan`), что у живого слоя: запрет пары по столам и «на столе N» в сухом прогоне те
    /// же, что в настоящем плане.
    public static func run(store: WindowsStore, epoch: DisplayEpoch) async -> Outcome {
        await run(
            store: store, epoch: epoch, areas: liveAreas(),
            source: AXWindowSource(registry: AXRegistry()), permission: AXPermissionProbe(), desktops: LiveWindowPorts.liveDesktops()
        )
    }

    /// Области экранов для настоящего прогона — те же, что у живого слоя.
    static func liveAreas() -> any DisplayAreaProvider {
        ScreenAreaProvider()
    }

    /// Рабочие столы набора экранов и окна по столам — ТОЛЬКО ЧТЕНИЕ: опись оконного сервера и источник столов живого слоя, те же
    /// разметка и сборка (`DesksReader`: `DesktopAnnotator` + `DesksComposer`), что у координатора окон, иначе сухой прогон разошёлся
    /// бы с живым слоем. Accessibility не нужен.
    public static func desks(epoch: DisplayEpoch) async -> DesksReader.Pass {
        await desks(epoch: epoch, source: AXWindowSource(registry: AXRegistry()), desktops: LiveWindowPorts.liveDesktops())
    }

    /// То же с любыми портами: для проверок без экрана.
    static func desks(epoch: DisplayEpoch, source: any WindowSource, desktops: any DesktopSource) async -> DesksReader.Pass {
        await DesksReader.read(source: source, desktops: desktops, slots: epoch.slots)
    }

    /// То же с любыми портами: для проверок без Accessibility и без экрана.
    static func run(
        store: WindowsStore,
        epoch: DisplayEpoch,
        areas: any DisplayAreaProvider,
        source: any WindowSource,
        permission: any PermissionProbe,
        desktops: any DesktopSource = NoDesktops()
    ) async -> Outcome {
        let loaded = store.load()
        if case .newerSchema = loaded { return .newerSchema }
        let document = loaded.document
        guard let profile = document.profile(for: epoch.fingerprint), profile.activeLayer != nil else { return .noProfile }
        guard await permission.isTrusted() else { return .noPermission }
        let scan = await DesktopScan.scan(source: source, desktops: desktops, slots: epoch.slots)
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
