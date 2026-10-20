import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Окно целиком в характерных состояниях: всё на месте, ждём экраны, нет раскладки, нужен доступ, «что изменится»,
// слой не подключён (так выглядит настоящая программа, пока слои не подключены). Модель — настоящая `AppModel` на
// подставных службах; окно рисуется тем же `MainWindow`, что и в программе.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
private func windowSheet(name: String, title: String, subtitle: String, pane: Pane = .now, _ configure: (inout AppModel.Showcase) -> Void) -> Sheet {
    let model = AppModel.showcase { values in
        values.pane = pane
        configure(&values)
    }
    return Sheet(
        name: name, width: 1000,
        view: AnyView(
            SheetFrame(title: title, subtitle: subtitle) {
                WindowMock(title: "Monitor", width: 936) {
                    MainWindow(model: model)
                        .frame(minHeight: 600, alignment: .top)
                }
            }
        )
    )
}

@MainActor
func windowSheets() -> [Sheet] {
    [
        windowSheet(name: "window-now-idle", title: "Окно · «Сейчас» · всё на месте", subtitle: "Полный набор, окна на местах; два призрака оранжевые — будут возвращены сюда") { _ in },

        windowSheet(name: "window-now-assembling", title: "Окно · «Сейчас» · ждём экраны 3 из 4", subtitle: "Правая панель DisplayLink собирается позже остальных: пунктир, её окна ждут") { values in
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorsCanvasModel(monitors: MonitorFixtures.lateRight(waitingFor: 7).monitors, ghosts: MonitorFixtures.windowGhosts(rightState: .waiting))
        },

        windowSheet(name: "window-now-noprofile", title: "Окно · «Сейчас» · раскладка не сохранена", subtitle: "Первый запуск: призыв «Сохранить», окон на холсте ещё нет") { values in
            values.display = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)
            values.windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false)
            values.canvas = MonitorFixtures.completeSet
            values.profiles = []
            values.settings = AppSettingsValues(autoRestore: false)
        },

        windowSheet(name: "window-now-shadow", title: "Окно · «Сейчас» · режим тени: экраны стоят не так", subtitle: "Автовосстановление выключено; левая и средняя поменялись местами (как после пробуждения). Призыв «Применить сейчас»") { values in
            values.display = DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true)
            values.settings = AppSettingsValues(autoRestore: false)
            var monitors = MonitorFixtures.monitors()
            monitors[0].bounds = CGRect(x: 8, y: -1280, width: 2048, height: 1280)
            monitors[1].bounds = CGRect(x: -2040, y: -1280, width: 2048, height: 1280)
            values.canvas = MonitorsCanvasModel(monitors: monitors, ghosts: MonitorFixtures.windowGhosts())
        },

        windowSheet(name: "window-now-incomplete", title: "Окно · «Сейчас» · набор неполный", subtitle: "Правая панель не пришла за срок ожидания: «Подключено 3 из 4», пунктир без отсчёта, «Сохранить» доступно") { values in
            values.display = DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: false, setIsComplete: false)
            values.settings = AppSettingsValues(autoRestore: false)
            values.canvas = MonitorFixtures.missingRightWithWindows
        },

        windowSheet(name: "window-now-permission", title: "Окно · «Сейчас» · нужен доступ к окнам", subtitle: "Универсальный доступ не выдан: кнопки окон выключены и объясняют почему") { values in
            values.permission = .notGranted
        },

        windowSheet(name: "window-now-preview", title: "Окно · «Сейчас» · «Показать, что изменится»", subtitle: "Левая и средняя поменялись местами — разница раскладки и сухой прогон окон; под окном сообщение об итоге") { values in
            values.preview = ChangePreview(
                layout: MonitorFixtures.swappedDiff,
                windows: WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 2)]),
                createdAt: MonitorFixtures.referenceNow
            )
            values.banner = Banner(id: 1, text: "Раскладка сохранена · 4 экрана", tone: .good)
            values.windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true)
        },

        windowSheet(name: "window-now-notconnected", title: "Окно · «Сейчас» · слой не подключён", subtitle: "Так выглядит программа, пока слои экранов и окон не подключены адаптерами") { values in
            values.display = .unavailable("слой не подключён")
            values.windows = .unavailable("слой не подключён")
            values.permission = .unknown
            values.canvas = .empty
            values.profiles = []
            values.settings = AppSettingsValues(autoRestore: false)
        },

        windowSheet(name: "window-update", title: "Окно · поверх открытой программы поставили новую сборку", subtitle: "Полоса «Перезапустить» сверху", pane: .settings) { values in
            values.installedUpdate = InstalledUpdate(version: "0.1.0 (75)")
        },
    ]
}
