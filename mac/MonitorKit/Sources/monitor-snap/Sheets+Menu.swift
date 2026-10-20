import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Меню с новой строкой «Последнее действие» и с кнопками, выключенными по занятости слоёв. Меню рисуется по тому же `MenuSpec`,
// по которому строится живое; ширина макета шире обычной: настоящее меню подгоняет её под самую длинную строку.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
func menuSheets() -> [Sheet] {
    let now = MonitorFixtures.referenceNow
    let zone = MonitorFixtures.timeZone
    func menu(_ status: RestoreStatus, _ context: ActionContext) -> MenuSpec {
        let presentation = StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: context.autoRestore)
        return MenuSpec.make(status: status, presentation: presentation, context: context, timeZone: zone)
    }
    func last(_ text: String, _ tone: StatusTone, minutesAgo: Double = 1) -> LastAction {
        LastAction(id: 1, text: text, tone: tone, at: now.addingTimeInterval(-minutesAgo * 60))
    }

    let longFailure = "Проверка записи: экраны не удалось вернуть на место (система отказала на записи (смена режима, код 1000)). "
        + "Расставьте их в «Системных настройках → Мониторы» или выйдите из системы: запись была только на сеанс"
    let cases: [(String, MenuSpec)] = [
        ("1 · успех из меню: «Раскладка сохранена»",
         menu(.idle, ActionContext(autoRestore: true, lastAction: last("Раскладка сохранена · 4 экрана", .good)))),
        ("2 · отказ из меню при закрытом окне",
         menu(.incompleteSet(have: 3, want: 4), ActionContext(
            autoRestore: false, hasLayoutProfile: false, setIsComplete: false, savedLayoutWaitsForScreens: true,
            lastAction: last("Имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите", .attention, minutesAgo: 4)))),
        ("3 · провал проверки записи: текст обрезан многоточием, время на месте",
         menu(.idle, ActionContext(autoRestore: true, lastAction: last(longFailure, .bad, minutesAgo: 9)))),
        ("4 · окна отказали, а экраны собирают набор: кнопки экранов выключены (занятость слоя экранов, а не общего состояния)",
         menu(.failed(.windowLayer(reason: "файл окон записан более новой версией программы")), ActionContext(
            autoRestore: true, canUndo: true, setIsComplete: false, displayBusy: true))),
    ]
    return [
        Sheet(
            name: "menu-last-action", width: 1760,
            view: AnyView(
                SheetFrame(title: "Меню · «Последнее действие» и занятость слоёв", subtitle: "Строка неактивная, живёт 10 минут после действия; кнопки экранов и окон гасит занятость своего слоя") {
                    VStack(alignment: .leading, spacing: 30) {
                        ForEach(chunked(cases, by: 2), id: \.first?.0) { pair in
                            HStack(alignment: .top, spacing: 30) {
                                ForEach(pair, id: \.0) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        CellLabel(text: item.0)
                                            .frame(width: 780, alignment: .leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        MenuMock(spec: item.1, width: 780)
                                    }
                                }
                            }
                        }
                    }
                }
            )
        ),
    ]
}
