import CoreGraphics
import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Разрешения, которые владелец может поставить экрану (как в «Системных настройках → Мониторы»): из каталога режимов экрана —
// по одному варианту на размер в точках. Чистая функция: каталог и нынешний режим ей передают (живой каталог — `CGModeCatalog`
// в MonitorMac, только чтение).
//
// Замер 21.10.2026 на экранах владельца (только чтение): у встроенного 132 годных режима — 22 размера по 6 частот (120, 60, 59,94,
// 50, 48, 47,95 Гц); у панелей TriFold-L/M — 20 (17 размеров), у правой (DisplayLink) — 26 (22 размера). Флаг системы «по умолчанию»
// (kDisplayModeDefaultFlag) стоит ровно на одном режиме экрана: у панелей — чёткий 1280×800 (пиксели 2560×1600), у встроенного — чёткий
// 1728×1117 при 120 Гц. Флаг «родной» (kDisplayModeNativeFlag) — у всех режимов, чьи пиксели совпадают с пикселями панели: и у 2560×1600
// без растяжения, и у чёткого 1280×800.
//
// Правила:
//  • один вариант на размер в точках; из нескольких — чёткий (Retina: пикселей вдвое больше точек), если он есть;
//  • частота — нынешняя, если она есть у этого размера, иначе наибольшая;
//  • размер, который стоит сейчас, представляет сам нынешний режим: что на экране, то и «сейчас» (и выбрать его — «менять нечего»);
//    если сейчас нечёткий, а у этого размера есть чёткий, — чёткий двойник отдельным вариантом сразу после него (иначе на него не
//    переключиться);
//  • «по умолчанию» — ровно один вариант: по флагу системы; нет флага — по флагу «родной» (чёткий раньше); нет и его — самый крупный
//    нечёткий (пиксели панели);
//  • от большего к меньшему.
// ═══════════════════════════════════════════════════════════════════════════════

/// Режим из каталога экрана вместе с пометками системы (флаги IOKit режима, `CGDisplayModeGetIOFlags`).
public struct CatalogMode: Sendable, Hashable {
    public var spec: ModeSpec
    /// «По умолчанию» у системы (kDisplayModeDefaultFlag): так экран стоит, пока владелец не выбрал другое.
    public var isDefault: Bool
    /// Пиксели режима — это пиксели панели, без растяжения (kDisplayModeNativeFlag): и режим 1:1, и чёткий вдвое меньший.
    public var isNative: Bool

    public init(spec: ModeSpec, isDefault: Bool = false, isNative: Bool = false) {
        self.spec = spec
        self.isDefault = isDefault
        self.isNative = isNative
    }
}

/// Вариант разрешения для владельца: размер в точках с выбранным режимом.
public struct ModeChoice: Sendable, Hashable, Identifiable {
    /// Устойчивый ключ варианта: размер в точках («2048x1280»; у чёткого двойника нынешнего нечёткого — «1280x800-hidpi»). Не зависит
    /// ни от номера экрана в системе (у панели DisplayLink он новый при каждом подключении), ни от частоты.
    public var id: String
    /// Какой режим поставится.
    public var spec: ModeSpec
    /// Стоит сейчас.
    public var isCurrent: Bool
    /// «По умолчанию» у системы (см. правила выше): ровно один вариант у экрана.
    public var isDefault: Bool

    public init(id: String, spec: ModeSpec, isCurrent: Bool, isDefault: Bool) {
        self.id = id
        self.spec = spec
        self.isCurrent = isCurrent
        self.isDefault = isDefault
    }
}

public enum ModeChoices {
    /// Ключ варианта по размеру в точках.
    public static func id(width: Int, height: Int) -> String { "\(width)x\(height)" }

    /// Варианты экрана по каталогу его режимов. `current` — режим, который стоит сейчас (его нет в каталоге — добавляется: на экране он есть).
    public static func build(catalog: [CatalogMode], current: ModeSpec?) -> [ModeChoice] {
        var entries = catalog.filter { $0.spec.width > 0 && $0.spec.height > 0 }
        let current = current.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        if let current, !entries.contains(where: { $0.spec.isClose(to: current) }) {
            entries.append(CatalogMode(spec: current))
        }
        struct Size: Hashable {
            var width: Int
            var height: Int
        }
        let groups = Dictionary(grouping: entries) { Size(width: $0.spec.width, height: $0.spec.height) }
        let sizes = groups.keys.sorted { ($0.width, $0.height) > ($1.width, $1.height) }
        var picked = sizes.map { size -> (representative: CatalogMode, group: [CatalogMode]) in
            let group = groups[size] ?? []
            return (representative(of: group, current: current), group)
        }
        // Сейчас стоит нечёткий режим, а у того же размера есть чёткий: иначе на него было бы не переключиться (один вариант на размер,
        // и этот вариант — нынешний). Чёткий двойник — отдельным вариантом сразу после нынешнего.
        var sharpTwin: Int?
        if let current, !current.isHiDPI, let index = picked.firstIndex(where: { $0.representative.spec.isClose(to: current) }) {
            let sharp = picked[index].group.filter(\.spec.isHiDPI)
            if !sharp.isEmpty {
                picked[index].group.removeAll(where: \.spec.isHiDPI)
                picked.insert((representative(of: sharp, current: current), sharp), at: index + 1)
                sharpTwin = index + 1
            }
        }
        let defaultIndex = defaultChoice(picked)
        return picked.enumerated().map { index, item in
            let size = id(width: item.representative.spec.width, height: item.representative.spec.height)
            return ModeChoice(
                id: index == sharpTwin ? size + sharpSuffix : size,
                spec: item.representative.spec,
                isCurrent: current.map { item.representative.spec.isClose(to: $0) } ?? false,
                isDefault: index == defaultIndex)
        }
    }

    /// Хвост ключа у чёткого двойника нынешнего нечёткого режима того же размера («1280x800-hidpi»).
    public static let sharpSuffix = "-hidpi"

    /// Какой режим представляет размер: нынешний (если этот размер стоит сейчас), иначе чёткий, если есть, с нынешней частотой, если есть,
    /// иначе с наибольшей.
    static func representative(of group: [CatalogMode], current: ModeSpec?) -> CatalogMode {
        if let current, let same = nearestHz(group.filter { $0.spec.isClose(to: current) }, to: current.hz) { return same }
        let sharp = group.filter(\.spec.isHiDPI)
        let candidates = sharp.isEmpty ? group : sharp
        if let current, current.hz > 0,
           let sameHz = nearestHz(candidates.filter { $0.spec.hz > 0 && abs($0.spec.hz - current.hz) <= 0.5 }, to: current.hz) {
            return sameHz
        }
        // Наибольшая частота; при равной — больше пикселей. Порядок полный: итог не зависит от порядка каталога.
        return candidates.max { a, b in
            (a.spec.hz, a.spec.pixelWidth * a.spec.pixelHeight, a.spec.pixelWidth) < (b.spec.hz, b.spec.pixelWidth * b.spec.pixelHeight, b.spec.pixelWidth)
        } ?? group[0]
    }

    /// Ближайший по частоте (59,94 и 60 Гц оба «близки» к 60 — берётся точный).
    private static func nearestHz(_ modes: [CatalogMode], to hz: Double) -> CatalogMode? {
        modes.min { abs($0.spec.hz - hz) < abs($1.spec.hz - hz) }
    }

    /// Номер варианта «по умолчанию» среди уже упорядоченных (от большего к меньшему). nil — вариантов нет.
    static func defaultChoice(_ picked: [(representative: CatalogMode, group: [CatalogMode])]) -> Int? {
        guard !picked.isEmpty else { return nil }
        let indices = Array(picked.indices)
        // 1. Флаг системы «по умолчанию»; если он почему-то у нескольких размеров — тот, чей вариант сам с флагом, потом чёткий.
        let flagged = indices.filter { picked[$0].group.contains(where: \.isDefault) }
        if let best = flagged.min(by: { rank(picked[$0], \.isDefault) < rank(picked[$1], \.isDefault) }) { return best }
        // 2. Флаг «родной»: чёткий раньше (так система выбирает «по умолчанию» у панелей Retina).
        let native = indices.filter { picked[$0].group.contains(where: \.isNative) }
        if let best = native.min(by: { rank(picked[$0], \.isNative) < rank(picked[$1], \.isNative) }) { return best }
        // 3. Флагов нет (виртуальный экран): самый крупный нечёткий — пиксели панели.
        if let plain = indices.first(where: { !picked[$0].representative.spec.isHiDPI }) { return plain }
        return indices.first
    }

    /// Меньше — лучше: вариант сам с флагом, потом чёткий; дальше порядок списка (от большего к меньшему).
    private static func rank(_ item: (representative: CatalogMode, group: [CatalogMode]), _ flag: KeyPath<CatalogMode, Bool>) -> Int {
        (item.representative[keyPath: flag] ? 0 : 2) + (item.representative.spec.isHiDPI ? 0 : 1)
    }
}
