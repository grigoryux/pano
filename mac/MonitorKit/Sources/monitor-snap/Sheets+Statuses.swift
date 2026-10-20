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
    var context: ActionContext
    switch name {
    case "needsPermission": context = ActionContext(permission: .notGranted)
    case "needsPermission-earlier-build": context = ActionContext(permission: .grantedToEarlierBuild)
    case "assembling": context = ActionContext(autoRestore: true, setIsComplete: false)
    case "assembling-shadow": context = ActionContext(autoRestore: false, setIsComplete: false)
    case "noProfile": context = ActionContext(autoRestore: false, hasLayoutProfile: false, hasWindowProfile: false)
    case "incompleteSet": context = ActionContext(autoRestore: false, hasLayoutProfile: false, hasWindowProfile: false, setIsComplete: false)
    case "paused", "layoutDiffers": context = ActionContext(autoRestore: false)
    case "applied", "partial": context = ActionContext(autoRestore: true, canUndo: true)
    case "failed-storeCorrupt": context = ActionContext(hasLayoutProfile: false)
    default: context = ActionContext(autoRestore: true)
    }
    // На листах «экраны меняются», «возвращаю» и «ждём экраны» — это слой экранов в движении (как их собирает `Showcase`).
    if ["settling", "restoring", "restoring-zero", "assembling", "assembling-shadow"].contains(name) { context.displayBusy = true }
    return context
}

private struct StatusCell: View {
    let name: String
    let status: RestoreStatus

    var body: some View {
        let context = context(for: name)
        let presentation = StatusPresenter.present(
            status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone, autoRestore: context.autoRestore
        )
        let spec = MenuSpec.make(status: status, presentation: presentation, context: context, timeZone: MonitorFixtures.timeZone)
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
    // Состояния, которых нет среди заготовок: те же, но с другим значением переключателя или с числом ноль.
    let all = MonitorFixtures.allStatuses() + [
        (name: "assembling-shadow", status: RestoreStatus.assembling(have: 3, want: 4, since: MonitorFixtures.ago(7))),
        (name: "restoring-zero", status: RestoreStatus.restoring(done: 0, total: 2)),
    ]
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
            subtitle: "Файл повреждён, Accessibility молчит, «Программа не следит за экранами»",
            statuses: pick(["failed-storeCorrupt", "failed-axUnresponsive", "failed-displayLayer"])
        ),
        statusSheet(
            name: "statuses-e", title: "Состояния · остальное",
            subtitle: "Доступ выдан прежней сборке; раскладку не удалось применить; «Программа не следит за окнами»",
            statuses: pick(["needsPermission-earlier-build", "failed-displayApply", "failed-windowLayer"])
        ),
        statusSheet(
            name: "statuses-f", title: "Состояния · режим тени и неполный набор",
            subtitle: "Автовосстановление выключено: «стоят не так» с призывом применить; «неполный набор» после срока ожидания — с призывом сохранить",
            statuses: pick(["paused", "layoutDiffers", "incompleteSet"])
        ),
        statusSheet(
            name: "statuses-g", title: "Состояния · обещания по значению переключателя и «Возвращаю…» без счётчика",
            subtitle: "Ждём экраны: при включённом автовосстановлении «Верну…», при выключенном «программа покажет, что изменится»; запись раскладки без «0 из 2»",
            statuses: pick(["assembling", "assembling-shadow", "restoring-zero"])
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
