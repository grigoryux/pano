import Foundation
import MonitorCore
import MonitorDisplays
import MonitorWindows

/// Места подключённых экранов для слоя окон, пока набор экранов не подтверждён (незнакомый набор при первом запуске, неполный набор):
/// те же места, что окно программы рисует на холсте (`DisplayMapping.slotsByDisplay`), — иначе столы легли бы не на те плитки.
/// Только для показа рабочих столов: решения слой окон принимает лишь на подтверждённом наборе.
public struct ScreenSlotsAdapter: ScreenSlotsSource {
    private let probe: any DisplayProbe
    private let store: LayoutStore

    public init(probe: any DisplayProbe, store: LayoutStore) {
        self.probe = probe
        self.store = store
    }

    public func connectedSlots() async -> [SlotID: DisplayGeometry] {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        return DisplayMapping.activeSlots(snapshot: snapshot, document: document)
    }
}
