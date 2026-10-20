import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы состояний: каждое состояние программы со своим значком в строке меню (с «3/4» и пометками), строкой
// состояния и макетом системного меню — с тем, что включено и что выключено именно в этом состоянии.
// ═══════════════════════════════════════════════════════════════════════════════

/// Контекст действий, в котором состояние встречается на деле: у «нужен доступ» права нет, у «нет раскладки» нет
/// профиля, у «ждём экраны» набор неполный, после «вернула» есть что отменять.
private func context(for name: String) -> ActionContext {
    switch name {
    case "needsPermission": ActionContext(permission: .notGranted)
    case "needsPermission-earlier-build": ActionContext(permission: .grantedToEarlierBuild)
    case "assembling": ActionContext(setIsComplete: false)
    case "noProfile": ActionContext(autoRestore: false, hasLayoutProfile: false, hasWindowProfile: false)
    case "incompleteSet": ActionContext(autoRestore: false, hasLayoutProfile: false, hasWindowProfile: false, setIsComplete: false)
    case "paused", "layoutDiffers": ActionContext(autoRestore: false)
    case "applied", "partial": ActionContext(autoRestore: true, canUndo: true)
    case "failed-storeCorrupt": ActionContext(hasLayoutProfile: false)
    default: ActionContext(autoRestore: true)
    }
}

private struct StatusCell: View {
    let name: String
    let status: RestoreStatus

    var body: some View {
        let presentation = StatusPresenter.present(status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone)
        let spec = MenuSpec.make(status: status, presentation: presentation, context: context(for: name))
        VStack(alignment: .leading, spacing: 12) {
            CellLabel(text: name)
            HStack(spacing: 12) {
                MenuBarMock(glyph: presentation.glyph)
                StatusPill(presentation.compact, tone: presentation.tone.palette, symbol: presentation.symbol)
            }
            HStack(alignment: .top, spacing: 10) {
                IconBadge(symbol: presentation.symbol, tone: presentation.tone.palette, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(presentation.title)
                        .font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle = presentation.subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let action = presentation.callToAction {
                        Text("кнопка: «\(action.title)»")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.blue)
                            .padding(.top, 2)
                    }
                }
            }
            .frame(width: 292, alignment: .leading)
            MenuMock(spec: spec)
        }
    }
}

@MainActor
private func statusSheet(name: String, title: String, subtitle: String, statuses: [(name: String, status: RestoreStatus)]) -> Sheet {
    Sheet(
        name: name, width: 1090,
        view: AnyView(
            SheetFrame(title: title, subtitle: subtitle) {
                HStack(alignment: .top, spacing: 32) {
                    ForEach(statuses, id: \.name) { item in
                        StatusCell(name: item.name, status: item.status)
                    }
                }
            }
        )
    )
}

@MainActor
func statusSheets() -> [Sheet] {
    let all = MonitorFixtures.allStatuses()
    func pick(_ names: [String]) -> [(name: String, status: RestoreStatus)] {
        names.compactMap { wanted in all.first { $0.name == wanted } }
    }
    return [
        statusSheet(
            name: "statuses-a", title: "Состояния · доступ, покой, ожидание",
            subtitle: "Значок в строке меню, плашка, строка состояния и системное меню: что включено и что выключено",
            statuses: pick(["needsPermission", "idle", "settling"])
        ),
        statusSheet(
            name: "statuses-b", title: "Состояния · работа и итог",
            subtitle: "Возвращаю 3 из 9, вернула, автовосстановление выключено",
            statuses: pick(["restoring", "applied", "paused"])
        ),
        statusSheet(
            name: "statuses-c", title: "Состояния · ждём экраны, частично, нет раскладки",
            subtitle: "«Ждём экраны 3 из 4 · 7 с», «Вернула 7 окон из 9» и призыв «Сохранить»",
            statuses: pick(["assembling", "partial", "noProfile"])
        ),
        statusSheet(
            name: "statuses-d", title: "Состояния · отказы",
            subtitle: "Файл повреждён, Accessibility молчит, слой экранов, слой окон",
            statuses: pick(["failed-storeCorrupt", "failed-axUnresponsive", "failed-displayLayer"])
        ),
        statusSheet(
            name: "statuses-e", title: "Состояния · остальное",
            subtitle: "Доступ выдан прежней сборке; раскладку не удалось применить; слой окон не работает",
            statuses: pick(["needsPermission-earlier-build", "failed-displayApply", "failed-windowLayer"])
        ),
        statusSheet(
            name: "statuses-f", title: "Состояния · режим тени и неполный набор",
            subtitle: "Автовосстановление выключено: «стоят не так» с призывом применить; «неполный набор» после срока ожидания — с призывом сохранить",
            statuses: pick(["paused", "layoutDiffers", "incompleteSet"])
        ),
        glyphSheet(),
    ]
}

/// Все значки строки меню крупно, на светлой и тёмной строке: что видно в углу экрана.
@MainActor
private func glyphSheet() -> Sheet {
    let all = MonitorFixtures.allStatuses()
    return Sheet(
        name: "menubar-glyphs", width: 1010, scale: 3,
        view: AnyView(
            SheetFrame(title: "Значок в строке меню", subtitle: "Шаблонная картинка: macOS красит её под строку меню; пометка справа — «3/4», галочка, пауза, плюс") {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(all, id: \.name) { item in
                        let presentation = StatusPresenter.present(item.status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone)
                        HStack(spacing: 18) {
                            MenuBarMock(glyph: presentation.glyph)
                                .frame(width: 240, alignment: .leading)
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 210, alignment: .leading)
                            Text(presentation.help)
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                    }
                }
            }
        )
    )
}
