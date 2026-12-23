import AppKit
import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Подпись монитора на макете: имя из паспорта и, когда есть что сказать, примечание — «ждём · 7 с», «не подключён», «второй вход»,
// «стол 2» (макет показывает не открытый стол). Стоит снаружи корпуса (`StageLayout`), внутри экрана — только когда снаружи занято: там
// у неё тёмная подложка, иначе на светлых обоях её не прочесть.
// ═══════════════════════════════════════════════════════════════════════════════

struct StageCaption: Equatable {
    enum Tone: Equatable {
        /// Просто сведения.
        case quiet
        /// Требует внимания.
        case orange
        /// Выбранное владельцем (показан другой стол).
        case accent
    }

    var name: String?
    var note: String?
    var tone: Tone = .quiet

    static let size: CGFloat = 12
    private static let spacing: CGFloat = 6

    // MARK: Что написано

    /// Варианты от полного к короткому: на узком мониторе примечание уходит целиком, а имя остаётся; у второго входа наоборот — остаётся
    /// примечание: имя у него то же, что у оригинала, и без «второй вход» он читался бы самим оригиналом. Пусто — подписи нет.
    ///
    /// - Parameters:
    ///   - compact: малый макет в панели из строки меню: подключённый монитор узнаётся по месту и обоям, подписан только тот, с которым
    ///     что-то не так.
    ///   - viewed: какой не открытый стол показывает макет.
    static func variants(
        for monitor: CanvasMonitor, now: Date, compact: Bool = false, unrecognized: Bool = false, viewed: DesktopOnScreen? = nil
    ) -> [StageCaption] {
        let name = monitor.name
        switch monitor.presence {
        case .active where monitor.duplicateOf != nil:
            let short = [StageCaption(note: "второй вход", tone: .orange), StageCaption(note: "второй", tone: .orange)]
            return compact ? short : [StageCaption(name: name, note: "второй вход", tone: .orange)] + short
        case .active:
            if compact { return [] }
            if let viewed {
                return [StageCaption(name: name, note: DesktopNames.short(viewed), tone: .accent), StageCaption(name: name)]
            }
            return [StageCaption(name: name)]
        case .inactive:
            return compact ? [StageCaption(note: "выключен")] : [StageCaption(name: name, note: "выключен"), StageCaption(name: name)]
        case .ghost(let waiting):
            var note = "не подключён"
            var tone = Tone.quiet
            if unrecognized {
                (note, tone) = ("не узнан", .orange)
            } else if let waiting {
                (note, tone) = ("ждём · \(RussianText.elapsed(Int(now.timeIntervalSince(waiting))))", .orange)
            }
            return compact
                ? [StageCaption(note: note, tone: tone)]
                : [StageCaption(name: name, note: note, tone: tone), StageCaption(name: name, tone: tone)]
        }
    }

    // MARK: Сколько места занимает

    /// Ширина строки тем же шрифтом, каким её рисует вид.
    @MainActor
    var width: CGFloat {
        func measure(_ text: String, _ weight: NSFont.Weight) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: Self.size, weight: weight)]).width
        }
        var width: CGFloat = 0
        if let name { width += measure(name, .semibold) }
        if let note { width += measure(note, .regular) }
        if name != nil, note != nil { width += Self.spacing }
        // Пара точек запаса: вид не должен ставить многоточие из-за округления.
        return width.rounded(.up) + 3
    }

    // MARK: Вид

    struct Label: View {
        let caption: StageCaption
        /// Внутри экрана: поверх обоев, на тёмной подложке.
        let inside: Bool

        var body: some View {
            HStack(spacing: StageCaption.spacing) {
                if let name = caption.name {
                    Text(name)
                        .font(.system(size: StageCaption.size, weight: .semibold))
                        .foregroundStyle(inside ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                }
                if let note = caption.note {
                    Text(note)
                        .font(.system(size: StageCaption.size))
                        .foregroundStyle(noteStyle)
                        .contentTransition(.numericText())
                }
            }
            .lineLimit(1)
            .frame(height: StageLayout.captionHeight)
            .background {
                if inside {
                    Capsule().fill(Color.black.opacity(0.55)).padding(.horizontal, -7).padding(.vertical, -2)
                }
            }
        }

        private var noteStyle: AnyShapeStyle {
            switch caption.tone {
            case .quiet: inside ? AnyShapeStyle(Color.white.opacity(0.75)) : AnyShapeStyle(.secondary)
            case .orange: inside ? AnyShapeStyle(Color(hex: 0xFF9F45)) : AnyShapeStyle(Palette.orangeText)
            case .accent: inside ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.accentColor)
            }
        }
    }
}

// MARK: - Озвучка

extension CanvasMonitor {
    /// «TriFold-R, правая, 2560×1600, подключён, открыт рабочий стол 1».
    func accessibilityText(desktops: ScreenDesktops?, viewed: DesktopOnScreen?, unrecognized: Bool) -> String {
        let size = RussianText.size(Int(bounds.width.rounded()), Int(bounds.height.rounded()))
        let state = switch presence {
        case .active where duplicateOf != nil: "второй вход через DisplayLink, его не видно"
        case .active: "подключён"
        case .inactive: "выключен"
        case .ghost: unrecognized ? "не узнан" : "не подключён"
        }
        // У второго входа место — оригинала («средняя»): «средняя 2» владельцу ничего не говорит.
        var text = "\(name), \((duplicateOf ?? slot).rawValue), \(size), \(state)"
        if let desktops, desktops.desktops.count > 1 {
            if let viewed {
                text += ", показан \(DesktopNames.long(viewed)) (не открыт)"
            } else if let open = desktops.current {
                text += ", открыт \(DesktopNames.long(open))"
            }
        }
        return text
    }
}

// MARK: - Названия столов

/// Как называть стол: «стол 2», «рабочий стол 2» (как в Mission Control), «во весь экран».
enum DesktopNames {
    /// Коротко, для подписи монитора: «стол 2».
    static func short(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "стол \($0)" } ?? "открытый стол"
        case .fullScreen: "во весь экран"
        }
    }

    /// Полно, для подсказки и озвучки: «рабочий стол 2», «стол с программой во весь экран».
    static func long(_ desktop: DesktopOnScreen) -> String {
        switch desktop.kind {
        case .regular(let number): number.map { "рабочий стол \($0)" } ?? "открытый стол"
        case .fullScreen: "стол с программой во весь экран"
        }
    }

    /// Больше имён подряд никто не прочтёт: остальные — числом.
    private static let maximumNames = 8

    /// Стол и что на нём, для подсказки и озвучки картинки: «Рабочий стол 1 · 4 окна: Safari, Figma, Telegram», «Safari во весь экран»,
    /// «Рабочий стол 3 · пусто». Имена — всех программ стола: окно, закрытое другими, на картинке не видно.
    /// - Parameters:
    ///   - notes: что ещё сказать о самом столе, сразу после названия («открыт»).
    ///   - name: имя программы по идентификатору пакета (`AppIconProviding.name`).
    static func summary(_ desktop: DesktopOnScreen, notes: [String] = [], separator: String = " · ", name: (String) -> String?) -> String {
        var title = long(desktop).capitalizedFirst
        var isTold = false
        if desktop.kind == .fullScreen, let app = desktop.apps.first.flatMap({ name($0.bundleID) }) {
            title = "\(app) во весь экран"
            // Кроме неё на таком столе обычно никого нет — и сказано уже всё.
            isTold = desktop.apps.count == 1
        }
        title = ([title] + notes).joined(separator: ", ")
        return isTold ? title : title + separator + contents(desktop, name: name)
    }

    /// «4 окна: Safari, Figma, Telegram», «пусто»; имён больше восьми — «… и ещё 3».
    static func contents(_ desktop: DesktopOnScreen, name: (String) -> String?) -> String {
        guard !desktop.isEmpty else { return "пусто" }
        let names = desktop.apps.compactMap { name($0.bundleID) }.prefix(maximumNames)
        let windows = RussianText.windows(desktop.windowCount)
        guard !names.isEmpty else { return windows }
        let rest = desktop.apps.count - names.count
        return "\(windows): \(names.joined(separator: ", "))" + (rest > 0 ? " и ещё \(rest)" : "")
    }
}

extension String {
    /// Первая буква заглавная («Рабочий стол 2» в подсказке).
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
