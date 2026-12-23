import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы состояний: каждое состояние программы со своим значком в строке меню (с «3/4» и пометками) и панелью из него — с тем,
// что включено и что выключено именно в этом состоянии. Панель рисуется настоящим `MenuPopover`.
// ═══════════════════════════════════════════════════════════════════════════════

/// Модель, в которой состояние встречается на деле: у «нужен доступ» права нет, у «нет раскладки» нет профиля, у «ждём экраны» набор
/// неполный и монитор на макете погашен, после «вернула» есть что отменять. Окна не на месте — только в своей ячейке («misplaced»).
/// Имя ячейки выбирает и остальное: «duplicate», «newSet», «carried» — новый тройной монитор по шагам владельца (второй вход не решён →
/// взять прежние профили → взяли).
@MainActor
private func model(for name: String, status: RestoreStatus) -> AppModel {
    dressed(AppModel.showcase { values in
        values.windowVisible = false
        values.panelVisible = true
        if name != "misplaced" { values.canvas.desks = values.canvas.desks.withoutMisplaced }
        values.setStatus(status)
        switch name {
        case "assembling-shadow": values.settings.autoRestore = false
        case "applied", "partial": values.windows.canUndo = true
        case "noProfile", "incompleteSet": values.profiles = []
        case "duplicate": values.newMonitors(.duplicate)
        case "newSet": values.newMonitors(.carry)
        case "carried": values.newMonitors(.carried)
        default: break
        }
        switch status {
        case .assembling(_, _, let since): values.canvas = MonitorFixtures.lateRight(waitingFor: MonitorFixtures.referenceNow.timeIntervalSince(since))
        case .incompleteSet: values.canvas = MonitorFixtures.missingRight
        default: break
        }
        // Средняя пришла безымянной (замер 24.10.2026): «TriFold-M не узнан».
        if name.hasSuffix("-unrecognized") { values.canvas = MonitorFixtures.middleNotRecognized(waitingFor: 20) }
    })
}

private struct StatusCell: View {
    let name: String
    let status: RestoreStatus

    var body: some View {
        let model = model(for: name, status: status)
        let presentation = model.presentation
        VStack(alignment: .leading, spacing: 12) {
            CellLabel(text: name)
            HStack(spacing: 12) {
                MenuBarMock(glyph: presentation.glyph)
                StatusPill(presentation.compact, tone: presentation.tone.palette, symbol: presentation.symbol)
            }
            PopoverMock { MenuPopover(model: model) }
        }
    }
}

@MainActor
private func statusSheet(name: String, title: String, subtitle: String, statuses: [(name: String, status: RestoreStatus)]) -> Sheet {
    Sheet(
        name: name, width: 1200,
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
        (name: "misplaced", status: RestoreStatus.idle),
        (name: "assembling-shadow", status: RestoreStatus.assembling(have: 3, want: 4, since: MonitorFixtures.ago(7))),
        (name: "restoring-zero", status: RestoreStatus.restoring(done: 0, total: 2)),
        (name: "assembling-unrecognized", status: RestoreStatus.assembling(have: 3, want: 4, since: MonitorFixtures.ago(20))),
        (name: "incompleteSet-unrecognized", status: RestoreStatus.incompleteSet(have: 3, want: 4)),
        // Новый тройной монитор: состояния выводит не `RestoreStatus`, а подключённые мониторы (`model(for:)` берёт их по имени).
        (name: "duplicate", status: RestoreStatus.noProfile),
        (name: "newSet", status: RestoreStatus.noProfile),
        (name: "carried", status: RestoreStatus.idle),
    ]
    func pick(_ names: [String]) -> [(name: String, status: RestoreStatus)] {
        names.compactMap { wanted in all.first { $0.name == wanted } }
    }
    return [
        statusSheet(
            name: "statuses-a", title: "Состояния · доступ, покой, ожидание",
            subtitle: "Значок в строке меню, плашка и панель: что включено и что выключено",
            statuses: pick(["needsPermission", "idle", "settling"])
        ),
        statusSheet(
            name: "statuses-b", title: "Состояния · работа и итог",
            subtitle: "Возвращаю 3 из 9, вернула, автовосстановление выключено",
            statuses: pick(["restoring", "applied", "paused"])
        ),
        statusSheet(
            name: "statuses-c", title: "Состояния · ждём монитор, частично, ничего не запомнено",
            subtitle: "«Ждём TriFold-R · 7 с», «Вернула 7 окон из 9» с причинами и «Профилей пока нет» — «Запомнить» синяя",
            statuses: pick(["assembling", "partial", "noProfile"])
        ),
        statusSheet(
            name: "statuses-d", title: "Состояния · отказы",
            subtitle: "Файл повреждён, окна не отвечают, PANO не видит мониторы",
            statuses: pick(["failed-storeCorrupt", "failed-axUnresponsive", "failed-displayLayer"])
        ),
        statusSheet(
            name: "statuses-e", title: "Состояния · остальное",
            subtitle: "Доступ выдан прежней сборке; мониторы не удалось поставить на места; программа не следит за окнами",
            statuses: pick(["needsPermission-earlier-build", "failed-displayApply", "failed-windowLayer"])
        ),
        statusSheet(
            name: "statuses-f", title: "Состояния · не на месте",
            subtitle: "Окна сдвинули или мониторы стоят не так — «Вернуть» синяя; неполный набор — «Проверьте провод … или нажмите «Запомнить»»",
            statuses: pick(["misplaced", "layoutDiffers", "incompleteSet"])
        ),
        statusSheet(
            name: "statuses-g", title: "Состояния · ждём монитор и «Возвращаю…» без счётчика",
            subtitle: "Ждём монитор: коротко, без обещаний при любом положении «Возвращать после сна»; возврат мониторов без «0 из 2»",
            statuses: pick(["assembling", "assembling-shadow", "restoring-zero"])
        ),
        statusSheet(
            name: "statuses-h", title: "Состояния · монитор не узнан",
            subtitle: "Вместо TriFold-M подключён безымянный монитор (запасной паспорт по кабелю): «TriFold-M не узнан» — вынуть и вставить кабель; «Запомнить» не предлагается",
            statuses: pick(["incompleteSet", "assembling-unrecognized", "incompleteSet-unrecognized"])
        ),
        statusSheet(
            name: "statuses-i", title: "Состояния · новый тройной монитор",
            subtitle: "Второй вход TriFold-M не решён — «Спрятать» и тихая ссылка «Это другой монитор»; второй вход спрятан — «Взять прежние профили?»; взяли — «Всё на месте» и профили нового набора капсулами",
            statuses: pick(["duplicate", "newSet", "carried"])
        ),
        glyphSheet(),
    ]
}

/// Все значки строки меню крупно, на светлой и тёмной строке: что видно в углу экрана. В конце — два состояния, которые выводят
/// подключённые мониторы (второй вход и перенос расстановок), а не `RestoreStatus`.
@MainActor
private func glyphSheet() -> Sheet {
    let all = MonitorFixtures.allStatuses().map { item in
        (name: item.name, presentation: StatusPresenter.present(item.status, now: MonitorFixtures.referenceNow, timeZone: MonitorFixtures.timeZone))
    } + MonitorFixtures.monitorOffers()
    return Sheet(
        name: "menubar-glyphs", width: 1010, scale: 3,
        view: AnyView(
            SheetFrame(title: "Значок в строке меню", subtitle: "Шаблонная картинка: macOS красит её под строку меню; пометка справа — «3/4», галочка, пауза, плюс, восклицательный знак") {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(all, id: \.name) { item in
                        HStack(spacing: 18) {
                            MenuBarMock(glyph: item.presentation.glyph)
                                .frame(width: 240, alignment: .leading)
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 210, alignment: .leading)
                            Text(item.presentation.help)
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                    }
                }
            }
        )
    )
}
