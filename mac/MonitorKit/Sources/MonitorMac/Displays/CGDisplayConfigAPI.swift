import CoreGraphics
import Foundation
import IOKit.graphics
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
        guard let config else { return DisplayConfigCodes.noTransaction }
        return CGConfigureDisplayOrigin(config, runtimeID, x, y).rawValue
    }

    func setMode(runtimeID: UInt32, mode: ModeSpec) -> Int32 {
        guard let config else { return DisplayConfigCodes.noTransaction }
        guard let target = LiveModes.find(runtimeID: runtimeID, matching: mode) else { return DisplayConfigCodes.modeNotFound }
        return CGConfigureDisplayWithDisplayMode(config, runtimeID, target, nil).rawValue
    }

    /// Видеоповтор (открытый вызов CoreGraphics): второй вход монитора повторяет оригинал; `nil` — снять повтор (`kCGNullDirectDisplay`).
    func setMirror(runtimeID: UInt32, of masterID: UInt32?) -> Int32 {
        guard let config else { return DisplayConfigCodes.noTransaction }
        return CGConfigureDisplayMirrorOfDisplay(config, runtimeID, masterID ?? kCGNullDirectDisplay).rawValue
    }

    func complete(option: ApplyOption) -> Int32 {
        guard let config else { return DisplayConfigCodes.noTransaction }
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

    /// Режим, который поставит запись: тот же размер в точках и пикселях, частота — ближайшая к нужной (у встроенного рядом стоят
    /// 60 и 59,94 Гц, обе «близки» к 60 — берётся точная, а не первая в списке).
    static func find(runtimeID: UInt32, matching wanted: ModeSpec) -> CGDisplayMode? {
        let close = all(for: runtimeID).filter { spec($0).isClose(to: wanted) }
        guard wanted.hz > 0 else { return close.first }
        return close.min { abs($0.refreshRate - wanted.hz) < abs($1.refreshRate - wanted.hz) }
    }
}

/// Каталог режимов для планировщика и для выбора разрешения владельцем: только чтение.
public struct CGModeCatalog: ModeCatalog {
    public init() {}

    public func modes(for runtimeID: UInt32) async -> [ModeSpec] {
        var seen: [ModeSpec] = []
        for mode in LiveModes.all(for: runtimeID).map(LiveModes.spec) where !seen.contains(mode) {
            seen.append(mode)
        }
        return seen
    }

    /// Режимы с пометками системы из флагов IOKit режима (`CGDisplayModeGetIOFlags`): «по умолчанию» (`kDisplayModeDefaultFlag`) и
    /// «родной» (`kDisplayModeNativeFlag`). Одинаковые режимы (система отдаёт дубли) сливаются, пометки складываются.
    public func catalog(for runtimeID: UInt32) async -> [CatalogMode] {
        var seen: [CatalogMode] = []
        for mode in LiveModes.all(for: runtimeID) {
            let flags = mode.ioFlags
            let entry = CatalogMode(
                spec: LiveModes.spec(mode),
                isDefault: flags & UInt32(kDisplayModeDefaultFlag) != 0,
                isNative: flags & UInt32(kDisplayModeNativeFlag) != 0)
            if let index = seen.firstIndex(where: { $0.spec == entry.spec }) {
                seen[index].isDefault = seen[index].isDefault || entry.isDefault
                seen[index].isNative = seen[index].isNative || entry.isNative
            } else {
                seen.append(entry)
            }
        }
        return seen
    }
}
