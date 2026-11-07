import AppKit
import CoreGraphics
import Foundation
import MonitorDisplays

/// Настоящая проба экранов. ТОЛЬКО ЧТЕНИЕ: CoreGraphics для паспорта, режима и границ, `NSScreen` для имени монитора.
///
/// `NSScreen` — только главный поток и может отставать от CoreGraphics: имена берутся одним заходом на главный
/// поток; у экрана, чьё имя ещё не появилось, имя пустое, и вызывающий перечитает набор позже.
public struct LiveDisplayProbe: DisplayProbe {
    public init() {}

    public func snapshot() async -> DisplaySnapshot {
        let names = await MainActor.run { Self.screenNames() }
        return Self.read(names: names, capturedAt: Date())
    }

    @MainActor
    static func screenNames() -> [CGDirectDisplayID: String] {
        var result: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            result[number.uint32Value] = screen.localizedName
        }
        return result
    }

    static func read(names: [CGDirectDisplayID: String], capturedAt: Date) -> DisplaySnapshot {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        let displays = ids.prefix(Int(count)).map { id -> ObservedDisplay in
            let bounds = CGDisplayBounds(id)
            let size = CGDisplayScreenSize(id)
            var uuid: String?
            if let cfuuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
                uuid = CFUUIDCreateString(nil, cfuuid) as String
            }
            let mode: ModeSpec
            if let current = CGDisplayCopyDisplayMode(id) {
                mode = ModeSpec(
                    width: current.width, height: current.height,
                    pixelWidth: current.pixelWidth, pixelHeight: current.pixelHeight,
                    hz: current.refreshRate)
            } else {
                mode = ModeSpec(width: 0, height: 0, pixelWidth: 0, pixelHeight: 0, hz: 0)
            }
            let evidence = DisplayEvidence(
                name: names[id] ?? "",
                vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id),
                unit: CGDisplayUnitNumber(id),
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                physicalSizeMM: (size.width > 0 && size.height > 0) ? size : nil,
                systemUUID: uuid)
            // Видеоповтор: экран показывает картинку другого. Программный повтор (DisplayLink) система держит активным, поэтому
            // «на рабочем столе ли экран» решает не только `CGDisplayIsActive`.
            let master = CGDisplayMirrorsDisplay(id)
            return ObservedDisplay(
                runtimeID: id, evidence: evidence, isActive: CGDisplayIsActive(id) != 0,
                bounds: bounds, mode: mode, mirrorOf: master == kCGNullDirectDisplay ? nil : master)
        }
        return DisplaySnapshot(capturedAt: capturedAt, displays: Array(displays), mainID: CGMainDisplayID())
    }
}
