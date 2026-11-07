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
    private let connections: (any DisplayConnectionProbing)?

    /// - Parameter connections: как подключены мониторы (только чтение): по ним одноимённые мониторы делят места так же, как на холсте;
    ///   `nil` — без них (одноимённые соперники получают номера).
    public init(probe: any DisplayProbe, store: LayoutStore, connections: (any DisplayConnectionProbing)? = nil) {
        self.probe = probe
        self.store = store
        self.connections = connections
    }

    public func connectedSlots() async -> [SlotID: DisplayGeometry] {
        let snapshot = await probe.snapshot()
        let document = await store.current()
        var kinds: [UInt32: DisplayConnection] = [:]
        if let connections { kinds = DisplayConnections.classify(snapshot.displays, outputs: await connections.nativeOutputs()) }
        return DisplayMapping.activeSlots(snapshot: snapshot, document: document, connections: kinds)
    }
}
