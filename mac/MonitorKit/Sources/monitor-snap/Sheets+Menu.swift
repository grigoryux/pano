import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель из строки меню со строкой «Последнее действие» и кнопками, выключенными по занятости слоёв. Рисуется тем же `MenuPopover`,
// что стоит в программе, на модели с заданным состоянием; рамку поповера (подложку, тень) добавляет макет.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
func menuSheets() -> [Sheet] {
    let now = MonitorFixtures.referenceNow
    func last(_ text: String, _ tone: StatusTone, minutesAgo: Double = 1) -> LastAction {
        LastAction(id: 1, text: text, tone: tone, at: now.addingTimeInterval(-minutesAgo * 60))
    }

    let longFailure = "Проверка записи: экраны не удалось вернуть на место (система отказала на записи (смена режима, код 1000)). "
        + "Расставьте их в «Системных настройках → Мониторы» или выйдите из системы: запись была только на сеанс"
    let cases: [(String, AppModel)] = [
        ("1 · успех при закрытом окне: «Раскладка запомнена»", AppModel.showcase { values in
            values.windowVisible = false
            values.lastAction = last("Раскладка запомнена · 4 экрана", .good)
        }),
        ("2 · отказ при закрытом окне: имя экрана не пришло", AppModel.showcase { values in
            values.windowVisible = false
            values.setStatus(.incompleteSet(have: 3, want: 4))
            values.canvas = MonitorFixtures.missingRight
            values.lastAction = last("Имя одного из экранов ещё не пришло от системы — подождите несколько секунд и повторите", .attention, minutesAgo: 4)
        }),
        ("3 · провал проверки записи: длинный текст, время на месте", AppModel.showcase { values in
            values.lastAction = last(longFailure, .bad, minutesAgo: 9)
        }),
        ("4 · окна отказали, экраны собирают набор: кнопки погашены занятостью слоя экранов", AppModel.showcase { values in
            values.setStatus(.failed(.windowLayer(reason: "файл окон записан более новой версией программы")))
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.windows.canUndo = true
            values.canvas = MonitorFixtures.lateRight(waitingFor: 7)
        }),
    ]
    return [
        Sheet(
            name: "menu-last-action", width: 1560,
            view: AnyView(
                SheetFrame(title: "Панель из строки меню · «Последнее действие» и занятость слоёв", subtitle: "Строка живёт 10 минут после действия; кнопки гасит занятость своего слоя") {
                    HStack(alignment: .top, spacing: 30) {
                        ForEach(cases, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                CellLabel(text: item.0)
                                    .frame(width: MenuPopover.width, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                PopoverMock { MenuPopover(model: item.1) }
                            }
                        }
                    }
                }
            )
        ),
    ]
}
