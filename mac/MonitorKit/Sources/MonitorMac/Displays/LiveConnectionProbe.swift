import AppKit
import Foundation
import IOKit
import MonitorDisplays

/// Как подключены экраны и что с драйвером DisplayLink. ТОЛЬКО ЧТЕНИЕ, кроме одного: запуск DisplayLink Manager по нажатию владельца
/// (без захвата фокуса).
///
/// Видеовыходы — записи `IOMobileFramebufferShim` реестра устройств с пометкой `external` и паспортом подключённого экрана
/// (`DisplayAttributes → ProductAttributes`): у встроенного пометки нет, у свободных выходов нет паспорта (замер 21.10.2026 на M2 Max:
/// пять записей — встроенный, TriFold-L, TriFold-M и два свободных внешних). Адаптер DisplayLink — USB-устройство его производителя
/// (0x17E9); сопоставление — через `IOPropertyMatch` (прямой ключ `idVendor` в словаре сопоставления не находит устройство).
public struct LiveConnectionProbe: DisplayConnectionProbing {
    /// Идентификатор DisplayLink Manager (его агент в строке меню).
    static let displayLinkBundleID = "com.displaylink.DisplayLinkUserAgent"
    static let displayLinkVendor = 0x17E9

    public init() {}

    public func nativeOutputs() async -> [NativeOutput]? {
        Self.readOutputs()
    }

    public func driverStatus() async -> DriverStatus {
        let adapter = Self.adapterConnected()
        // Сведения о программах — на главном потоке (AppKit), реестр устройств — где угодно.
        return await MainActor.run {
            DriverStatus(
                installed: NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.displayLinkBundleID) != nil,
                running: !NSRunningApplication.runningApplications(withBundleIdentifier: Self.displayLinkBundleID).isEmpty,
                adapterConnected: adapter)
        }
    }

    public func startDriver() async -> Bool {
        await Self.openDisplayLink()
    }

    // MARK: Чтение

    /// `nil` — в реестре нет ни одной записи видеовыхода (другой Mac или macOS назвала их иначе): о подключении не утверждаем ничего.
    static func readOutputs() -> [NativeOutput]? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var outputs: [NativeOutput] = []
        var entries = 0
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            entries += 1
            guard (property(entry, "external") as? NSNumber)?.boolValue == true,
                  let attributes = property(entry, "DisplayAttributes") as? [String: Any],
                  let product = attributes["ProductAttributes"] as? [String: Any],
                  let vendor = (product["LegacyManufacturerID"] as? NSNumber)?.uint64Value,
                  let model = (product["ProductID"] as? NSNumber)?.uint64Value
            else { continue }
            outputs.append(NativeOutput(vendor: vendor, model: model, serial: (product["SerialNumber"] as? NSNumber)?.uint64Value))
        }
        return entries > 0 ? outputs : nil
    }

    static func adapterConnected() -> Bool {
        let matching = ["IOProviderClass": "IOUSBHostDevice", "IOPropertyMatch": ["idVendor": displayLinkVendor]] as CFDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return false }
        IOObjectRelease(entry)
        return true
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    // MARK: Запуск по нажатию владельца

    /// Запускает DisplayLink Manager в фоне: он живёт в строке меню, окна не открывает, фокус не берёт.
    @MainActor
    static func openDisplayLink() async -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: displayLinkBundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return true
        } catch {
            return false
        }
    }
}
