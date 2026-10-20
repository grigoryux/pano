import CoreGraphics
import Foundation
import MonitorDisplays

/// Настоящий API настройки экранов: CoreGraphics. ЕДИНСТВЕННОЕ место, где программа меняет конфигурацию экранов
/// (за этим следит scripts/lint.sh: вызовы `CGBeginDisplayConfiguration` и родственные разрешены только в этой папке).
///
/// Тесты и гейт сюда НЕ заходят: в тестах стоит подставной API. Вызывается только координатором после решения
/// стабилизатора (автоприменение включено владельцем) или по кнопке «Применить сейчас».
public struct CGDisplayConfigAPI: DisplayConfigAPI {
    public init() {}

    public func begin() -> (any DisplayConfigTransaction)? {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return nil }
        return CGTransaction(config: config)
    }
}

/// Одна открытая транзакция CoreGraphics. Живёт внутри одного `commit` (без `await`). Незавершённую отменяет при уничтожении.
private final class CGTransaction: DisplayConfigTransaction {
    private var config: CGDisplayConfigRef?

    init(config: CGDisplayConfigRef) {
        self.config = config
    }

    func setOrigin(runtimeID: UInt32, x: Int32, y: Int32) -> Int32 {
        guard let config else { return -1 }
        return CGConfigureDisplayOrigin(config, runtimeID, x, y).rawValue
    }

    func setMode(runtimeID: UInt32, mode: ModeSpec) -> Int32 {
        guard let config else { return -1 }
        guard let target = LiveModes.find(runtimeID: runtimeID, matching: mode) else { return -2 }
        return CGConfigureDisplayWithDisplayMode(config, runtimeID, target, nil).rawValue
    }

    func complete(option: ApplyOption) -> Int32 {
        guard let config else { return -1 }
        let result = CGCompleteDisplayConfiguration(config, option == .permanently ? .permanently : .forSession)
        self.config = nil
        return result.rawValue
    }

    func cancel() {
        guard let config else { return }
        CGCancelDisplayConfiguration(config)
        self.config = nil
    }

    deinit {
        cancel()
    }
}

/// Режимы экранов из CoreGraphics (только пригодные для рабочего стола, включая «дубли» низкого разрешения Retina).
enum LiveModes {
    static func all(for id: CGDirectDisplayID) -> [CGDisplayMode] {
        let options: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        return modes.filter { $0.isUsableForDesktopGUI() }
    }

    static func spec(_ mode: CGDisplayMode) -> ModeSpec {
        ModeSpec(width: mode.width, height: mode.height, pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight, hz: mode.refreshRate)
    }

    static func find(runtimeID: UInt32, matching wanted: ModeSpec) -> CGDisplayMode? {
        all(for: runtimeID).first { spec($0).isClose(to: wanted) }
    }
}

/// Каталог режимов для планировщика: только чтение.
public struct CGModeCatalog: ModeCatalog {
    public init() {}

    public func modes(for runtimeID: UInt32) async -> [ModeSpec] {
        var seen: [ModeSpec] = []
        for mode in LiveModes.all(for: runtimeID).map(LiveModes.spec) where !seen.contains(mode) {
            seen.append(mode)
        }
        return seen
    }
}
