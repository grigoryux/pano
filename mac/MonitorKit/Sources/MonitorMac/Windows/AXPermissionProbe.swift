import AppKit
import ApplicationServices
import Foundation
import MonitorWindows

/// Настоящая проба права Accessibility: читает окна Finder. `AXIsProcessTrusted()` одна не годится — право может
/// «залипнуть» (переключатель в настройках включён, а требование подписи сменилось и программа не доверена).
/// Диалог с просьбой о праве НЕ вызывается никогда: запрос — только кнопкой владельца в чек-листе прав (этап M4).
///
/// Чтение идёт на отдельной очереди GCD: зависший Finder не должен занимать общий пул задач.
public struct AXPermissionProbe: PermissionProbe {
    public static let finderBundleID = "com.apple.finder"

    private static let queue = DispatchQueue(label: "agency.uxcode.monitor.ax.permission-probe", qos: .utility)

    public init() {}

    public func isTrusted() async -> Bool {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: Self.probe())
            }
        }
    }

    /// Два шага: список окон Finder и роль первого окна (или самого приложения, если окон нет). Оба должны прочитаться.
    static func probe() -> Bool {
        _ = AX.processConfigured
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first else { return false }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AX.setTimeout(app)
        for attempt in 0..<2 {
            var windows: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
            switch error {
            case .success:
                var target: AXUIElement = app
                if let windows, CFGetTypeID(windows) == CFArrayGetTypeID() {
                    let list = unsafeDowncast(windows, to: CFArray.self)
                    if CFArrayGetCount(list) > 0, let pointer = CFArrayGetValueAtIndex(list, 0) {
                        let object = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
                        if CFGetTypeID(object) == AXUIElementGetTypeID() {
                            target = unsafeDowncast(object, to: AXUIElement.self)
                            AX.setTimeout(target)
                        }
                    }
                }
                var role: CFTypeRef?
                return AXUIElementCopyAttributeValue(target, kAXRoleAttribute as CFString, &role) == .success
            case .cannotComplete:
                if attempt == 0 { continue }  // Finder занят — один повтор
                return false
            default:
                return false  // apiDisabled и прочее: права нет
            }
        }
        return false
    }
}
