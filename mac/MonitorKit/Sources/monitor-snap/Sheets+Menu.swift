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

    let longFailure = "Мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова"
    let cases: [(String, AppModel)] = [
        ("1 · успех при закрытом окне: «Мониторы запомнены»", AppModel.showcase { values in
            values.calmPanel()
            values.lastAction = last("Мониторы запомнены · 4 монитора", .good)
        }),
        ("2 · отказ при закрытом окне: монитор не узнан", AppModel.showcase { values in
            values.calmPanel()
            values.setStatus(.incompleteSet(have: 3, want: 4))
            values.canvas = MonitorFixtures.missingRight
            values.lastAction = last("Не запомнила — монитор не узнан, выньте и снова вставьте его кабель", .attention, minutesAgo: 4)
        }),
        ("3 · провал проверки мониторов: длинный текст, время на месте", AppModel.showcase { values in
            values.calmPanel()
            values.lastAction = last(longFailure, .bad, minutesAgo: 9)
        }),
        ("4 · окна отказали, экраны собирают набор: кнопки погашены занятостью слоя экранов", AppModel.showcase { values in
            values.calmPanel()
            values.setStatus(.failed(.windowLayer(reason: "файл окон записан более новой версией программы")))
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.windows.canUndo = true
            values.canvas = MonitorFixtures.lateRight(waitingFor: 7)
        }),
        ("5 · выключен DisplayLink Manager: правой нет, кнопка запускает его", AppModel.showcase { values in
            values.calmPanel()
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(12)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorFixtures.rightWithDisplayLinkOff(waitingFor: 12)
        }),
    ]
    return [
        Sheet(
            name: "menu-last-action", width: 2040,
            view: AnyView(
                SheetFrame(title: "Панель из строки меню · «Последнее действие», занятость и выключенный DisplayLink Manager", subtitle: "Строка живёт 10 минут после действия; кнопки гасит занятость; без DisplayLink Manager — кнопка «Запустить DisplayLink Manager»") {
                    HStack(alignment: .top, spacing: 30) {
                        ForEach(cases, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                CellLabel(text: item.0)
                                    .frame(width: MenuPopover.width, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                PopoverMock { MenuPopover(model: dressed(item.1)) }
                            }
                        }
                    }
                }
            )
        ),
    ]
}

private extension AppModel.Showcase {
    /// Открыта панель, окно закрыто, все окна на местах.
    mutating func calmPanel() {
        windowVisible = false
        panelVisible = true
        canvas.desks = canvas.desks.withoutMisplaced
    }
}
