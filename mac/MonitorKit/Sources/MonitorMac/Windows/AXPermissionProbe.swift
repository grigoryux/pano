import AppKit
import ApplicationServices
import Foundation
import MonitorWindows

/// Настоящая проба права Accessibility: читает список окон Finder. `AXIsProcessTrusted()` одна не годится — право может
/// «залипнуть» (переключатель в настройках включён, а требование подписи сменилось и программа не доверена).
/// Диалог с просьбой о праве НЕ вызывается никогда: запрос — только кнопкой владельца в чек-листе прав (этап M4).
///
/// Ответ определённый только в двух случаях: чтение удалось (`success`, даже с пустым списком окон) — право есть;
/// система ответила «API выключен» (`apiDisabled`) — права нет. Всё остальное (Finder занят после сна, не запущен,
/// перезапускается, не отдаёт атрибут) ничего не говорит о праве: тогда читается следующее приложение, а если и оно не
/// дало определённого ответа — решает системный флаг. Иначе занятый Finder принимался бы за «права нет», и единственное
/// автоматическое восстановление после сна пропадало бы.
///
/// Чтение идёт на отдельной очереди GCD: зависший Finder не должен занимать общий пул задач.
public struct AXPermissionProbe: PermissionProbe {
    public static let finderBundleID = "com.apple.finder"

    /// Сколько приложений кроме Finder пробуем, если Finder ответил неопределённо.
    static let fallbackApps = 4

    /// Дольше всего проба идёт, когда ни Finder, ни остальные не дали определённого ответа: на каждом приложении до двух
    /// попыток по таймауту обращения. По этой цифре подобран сторожевой срок `--smoke-windows`.
    static var worstCaseSeconds: Double {
        Double(1 + fallbackApps) * 2 * Double(AX.messagingTimeout)
    }

    private static let queue = DispatchQueue(label: "agency.uxcode.monitor.ax.permission-probe", qos: .utility)

    public init() {}

    public func isTrusted() async -> Bool {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: Self.probe())
            }
        }
    }

    enum Verdict: Equatable {
        case trusted
        case denied
        case inconclusive
    }

    static func probe() -> Bool {
        _ = AX.processConfigured
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var candidates = NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).map(\.processIdentifier)
        let others = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID && $0.bundleIdentifier != finderBundleID }
            .map(\.processIdentifier)
        candidates.append(contentsOf: others.prefix(fallbackApps))
        for pid in candidates {
            switch verdict(for: pid) {
            case .trusted: return true
            case .denied: return false
            case .inconclusive: continue
            }
        }
        return AXIsProcessTrusted()
    }

    /// Читает список окон приложения и разбирает ответ.
    static func verdict(for pid: pid_t) -> Verdict {
        let app = AXUIElementCreateApplication(pid)
        AX.setTimeout(app)
        for _ in 0..<2 {
            var windows: CFTypeRef?
            switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) {
            case .success: return .trusted
            case .apiDisabled: return .denied
            case .cannotComplete: continue  // занято — один повтор
            default: return .inconclusive
            }
        }
        return .inconclusive
    }
}
