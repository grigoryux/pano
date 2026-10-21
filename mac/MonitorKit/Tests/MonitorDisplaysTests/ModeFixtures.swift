import CoreGraphics
import Foundation
import MonitorCore
@testable import MonitorDisplays

/// Каталоги режимов экранов владельца — замер 21.10.2026 (только чтение: `CGDisplayCopyAllDisplayModes` с дублями низкого разрешения,
/// годные для рабочего стола, флаги IOKit режима). Порядок — как отдаёт система.
enum ModeFixture {
    /// Режим в точках; пиксели — те же, если не указаны (нечёткий).
    static func spec(_ width: Int, _ height: Int, px: (Int, Int)? = nil, hz: Double = 60) -> ModeSpec {
        ModeSpec(width: width, height: height, pixelWidth: px?.0 ?? width, pixelHeight: px?.1 ?? height, hz: hz)
    }

    private static func c(_ width: Int, _ height: Int, px: (Int, Int)? = nil, hz: Double = 60, isDefault: Bool = false, isNative: Bool = false) -> CatalogMode {
        CatalogMode(spec: spec(width, height, px: px, hz: hz), isDefault: isDefault, isNative: isNative)
    }

    /// TriFold-L и TriFold-M (напрямую по USB-C): 20 годных режимов, все 60 Гц; сейчас стоит 2048×1280 без растяжения пикселей вдвое.
    static let panelLM: [CatalogMode] = [
        c(800, 500),
        c(800, 600, px: (1600, 1200)),
        c(800, 600),
        c(960, 540, px: (1920, 1080)),
        c(960, 600, px: (1920, 1200)),
        c(1024, 640, px: (2048, 1280)),
        c(1024, 640),
        c(1024, 768),
        c(1280, 720),
        c(1280, 800, px: (2560, 1600), isDefault: true, isNative: true),
        c(1280, 800),
        c(1280, 960),
        c(1344, 840),
        c(1344, 1008),
        c(1600, 1000),
        c(1600, 1200),
        c(1920, 1080),
        c(1920, 1200),
        c(2048, 1280),
        c(2560, 1600, isNative: true),
    ]

    /// TriFold-R (через DisplayLink): 26 годных режимов, все 60 Гц; сейчас стоит 2560×1600.
    static let panelR: [CatalogMode] = [
        c(800, 500),
        c(800, 600, px: (1600, 1200)),
        c(800, 600),
        c(960, 540, px: (1920, 1080)),
        c(960, 600, px: (1920, 1200)),
        c(960, 720, px: (1920, 1440)),
        c(1024, 576, px: (2048, 1152)),
        c(1024, 640),
        c(1024, 768, px: (2048, 1536)),
        c(1024, 768),
        c(1280, 720, px: (2560, 1440)),
        c(1280, 720),
        c(1280, 800),
        c(1280, 800, px: (2560, 1600), isDefault: true, isNative: true),
        c(1280, 960),
        c(1344, 840),
        c(1344, 1008),
        c(1600, 1000),
        c(1600, 1200),
        c(1920, 1080),
        c(1920, 1200),
        c(1920, 1440),
        c(2048, 1152),
        c(2048, 1536),
        c(2560, 1440),
        c(2560, 1600, isNative: true),
    ]

    /// Частоты встроенного у каждого размера, в порядке системы.
    static let builtinRates: [Double] = [120, 60, 59.94, 50, 48, 47.95]

    /// Встроенный (MacBook Pro 16″): 22 размера × 6 частот = 132 годных режима; сейчас стоит чёткий 2056×1329 при 120 Гц.
    /// «По умолчанию» у системы — чёткий 1728×1117 только при 120 Гц; «родные» — все 1728×1117 и все 3456×2234.
    static let builtin: [CatalogMode] = {
        let sizes: [(Int, Int, Int, Int)] = [
            (960, 600, 1920, 1200), (1168, 730, 2336, 1460), (1168, 755, 2336, 1510), (1280, 800, 2560, 1600), (1312, 820, 2624, 1640),
            (1312, 848, 2624, 1696), (1496, 935, 2992, 1870), (1496, 967, 2992, 1934), (1728, 1080, 3456, 2160), (1728, 1117, 3456, 2234),
            (1920, 1200, 1920, 1200), (2056, 1285, 4112, 2570), (2056, 1329, 4112, 2658), (2336, 1460, 2336, 1460), (2336, 1510, 2336, 1510),
            (2560, 1600, 2560, 1600), (2624, 1640, 2624, 1640), (2624, 1696, 2624, 1696), (2992, 1870, 2992, 1870), (2992, 1934, 2992, 1934),
            (3456, 2160, 3456, 2160), (3456, 2234, 3456, 2234),
        ]
        return sizes.flatMap { width, height, pixelWidth, pixelHeight in
            builtinRates.map { hz in
                let native = (pixelWidth, pixelHeight) == (3456, 2234)
                return c(width, height, px: (pixelWidth, pixelHeight), hz: hz,
                         isDefault: native && width == 1728 && hz == 120, isNative: native)
            }
        }
    }()

    /// Нынешние режимы (как их отдаёт `CGDisplayCopyDisplayMode`).
    static let currentLM = spec(2048, 1280)
    static let currentR = spec(2560, 1600)
    static let currentBuiltin = spec(2056, 1329, px: (4112, 2658), hz: 120)
}
