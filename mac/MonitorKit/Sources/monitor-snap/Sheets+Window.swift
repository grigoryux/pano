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
private func windowSheet(name: String, title: String, subtitle: String, pane: Pane = .now, height: CGFloat? = nil, _ configure: (inout AppModel.Showcase) -> Void) -> Sheet {
    let model = AppModel.showcase { values in
        values.pane = pane
        values.journal = MonitorFixtures.journalEvents()
        configure(&values)
    }
    model.icons = SystemAppIcons()
    return Sheet(
        name: name, width: 1180,
        view: AnyView(
            SheetFrame(title: title, subtitle: subtitle) {
                WindowMock(title: "PANO", width: 1100) {
                    MainWindow(model: model)
                        // С открытой правой панелью лист выше: у листа нет прокрутки, и длинная панель иначе обрезалась бы снизу.
                        .frame(minHeight: height ?? (pane == .now ? 600 : 1280), alignment: .top)
                }
            }
        )
    )
}

/// Три окна не нашлись: приложение закрыто (два) и окно на другом столе (одно).
private let missedReasons = [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 1)]

@MainActor
func windowSheets() -> [Sheet] {
    [
        windowSheet(name: "window-now-idle", title: "Окно · страница · всё на месте", subtitle: "Полный набор; на плитках — окна открытых столов, все на своих местах; у каждого экрана свои рабочие столы") { values in
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-now-misplaced", title: "Окно · страница · два окна не на своих местах", subtitle: "Экраны на месте, а два окна сдвинули: оранжевые рамки на плитках и тот же смысл в заголовке — «Вернуть» поставит их обратно, «Запомнить» запомнит так") { _ in },

        windowSheet(name: "window-now-viewing-desktop", title: "Окно · страница · на левой показан неоткрытый стол", subtitle: "Владелец нажал точку «2» под плиткой левой панели: плитка показывает окна стола 2, подпись «· стол 2» и точка стола оранжевые, строка стола в карточке отмечена") { values in
            values.viewedDesktops = [MonitorFixtures.left: MonitorFixtures.Desks.left2]
        },

        windowSheet(name: "window-now-assembling", title: "Окно · страница · ждём экраны 3 из 4", subtitle: "Правая панель DisplayLink собирается позже остальных: пунктир, её окна ждут") { values in
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.lateRight(waitingFor: 7).monitors, ghosts: MonitorFixtures.windowGhosts(rightState: .waiting),
                desks: MonitorFixtures.desks())
        },

        windowSheet(name: "window-now-noprofile", title: "Окно · страница · расстановка не запомнена", subtitle: "Первый запуск: главная кнопка — «Запомнить»; окна уже видны на плитках и в карточках — видно, что запомнится") { values in
            values.display = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)
            values.windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 0), hasProfile: false, canUndo: false)
            values.canvas = MonitorFixtures.completeSet
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
            values.profiles = []
            values.settings = AppSettingsValues(autoRestore: false)
        },

        windowSheet(name: "window-now-shadow", title: "Окно · страница · режим тени: экраны стоят не так", subtitle: "Автовосстановление выключено; левая и средняя поменялись местами (как после пробуждения), окна переехали вместе с ними. Главная — «Вернуть»") { values in
            values.display = DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true)
            values.settings = AppSettingsValues(autoRestore: false)
            let before = MonitorFixtures.monitors()
            var monitors = before
            monitors[0].bounds = CGRect(x: 8, y: -1280, width: 2048, height: 1280)
            monitors[1].bounds = CGRect(x: -2040, y: -1280, width: 2048, height: 1280)
            // macOS двигает окна вместе с экраном: окна левой и средней — на новых местах своих экранов.
            var desks = MonitorFixtures.desks().withoutMisplaced
            for index in desks.windows.indices {
                guard let old = before.first(where: { $0.slot == desks.windows[index].slot }),
                      let new = monitors.first(where: { $0.slot == desks.windows[index].slot }) else { continue }
                desks.windows[index].frame = desks.windows[index].frame.offsetBy(dx: new.bounds.minX - old.bounds.minX, dy: new.bounds.minY - old.bounds.minY)
            }
            values.canvas = MonitorsCanvasModel(monitors: monitors, ghosts: MonitorFixtures.windowGhosts(), desks: desks)
        },

        windowSheet(name: "window-now-incomplete", title: "Окно · страница · набор неполный", subtitle: "Правая панель не пришла за срок ожидания: «Подключено 3 из 4», в пунктире — сколько её окон запомнено; «Запомнить» доступно, но не навязано") { values in
            values.display = DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: false, setIsComplete: false)
            values.settings = AppSettingsValues(autoRestore: false)
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.missingRightWithWindows.monitors, ghosts: MonitorFixtures.missingRightWithWindows.ghosts,
                desks: MonitorFixtures.desks())
        },

        windowSheet(name: "window-now-permission", title: "Окно · страница · нужен доступ к окнам", subtitle: "Универсальный доступ не выдан: кнопки окон выключены и объясняют почему") { values in
            values.permission = .notGranted
        },

        windowSheet(name: "window-now-preview", title: "Окно · страница · «Показать, что изменится»", subtitle: "Левая и средняя поменялись местами — разница раскладки и сухой прогон окон; под окном сообщение об итоге") { values in
            values.preview = ChangePreview(
                layout: MonitorFixtures.swappedDiff,
                windows: WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 2)]),
                createdAt: MonitorFixtures.referenceNow
            )
            values.banner = Banner(id: 1, text: "Раскладка запомнена · 4 экрана", tone: .good)
            values.windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true)
        },

        windowSheet(name: "window-now-preview-refusal", title: "Окно · страница · «Что изменится» · окна отказались считать", subtitle: "Экраны ещё не подтверждены: в разделе «Окна» причина жёлтым, а не «Окна уже на местах»") { values in
            values.preview = ChangePreview(
                layout: MonitorFixtures.swappedDiff,
                windows: WindowRestoreReport(
                    dryRun: true, planned: 0, moved: 0, refusal: "экраны ещё не подтверждены — подождите несколько секунд"),
                createdAt: MonitorFixtures.referenceNow
            )
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-now-preview-session", title: "Окно · страница · «Что изменится» · запись только на сеанс", subtitle: "К экранам подключён лишний (телевизор): «Применить сейчас» запишет раскладку только до выхода из системы — об этом сказано до нажатия") { values in
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.monitors() + [
                    CanvasMonitor(slot: SlotID("телевизор"), name: "LG TV", bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080), presence: .active),
                ])
            values.preview = ChangePreview(
                layout: LayoutDiff(changes: MonitorFixtures.swappedDiff.changes, persistence: .session),
                windows: nil,
                createdAt: MonitorFixtures.referenceNow
            )
        },

        windowSheet(name: "window-now-preview-missed", title: "Окно · страница · «Что изменится» · сдвигать нечего, но окна не нашлись", subtitle: "Три окна не нашлись (приложение закрыто, другой стол): вместо «Окна уже на местах» — заголовок «Сдвигать нечего, но 3 окна не нашла» и причины ниже") { values in
            values.preview = ChangePreview(
                layout: LayoutDiff(changes: []),
                windows: WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: missedReasons),
                createdAt: MonitorFixtures.referenceNow
            )
            // Сдвигать нечего — значит и рамок «не на месте» нет (рамки — это окна, которые план сдвинул бы).
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-profiles-banner-missed", title: "Окно · «Применить окна» · сдвигать нечего, но окна не нашлись", subtitle: "То же сообщение под окном, когда владелец нажал «Применить окна»: причины вместо «Окна уже на местах» (панель «Профили» — чтобы сообщение ничего не закрывало)", pane: .profiles) { values in
            values.banner = .afterApplyingWindows(WindowRestoreReport(dryRun: false, planned: 0, moved: 0, reasons: missedReasons))
        },

        windowSheet(name: "window-inspector-settings", title: "Окно · настройки открыты справа", subtitle: "Значок шестерёнки в углу: два переключателя, остальное свёрнуто под «Для тонкой настройки»", pane: .settings, height: 1100) { _ in },

        windowSheet(name: "window-inspector-settings-advanced", title: "Окно · настройки · тонкая настройка раскрыта", subtitle: "Отдельные действия, проверка записи раскладки и паузы ожидания; закрывается тем же нажатием", pane: .settings, height: 2050) { values in
            values.settingsAdvancedOpen = true
        },

        windowSheet(name: "window-inspector-journal", title: "Окно · журнал открыт справа", subtitle: "Значок журнала: события по-русски, свежие сверху", pane: .journal) { _ in },

        windowSheet(name: "window-inspector-profiles", title: "Окно · профили открыты справа", subtitle: "Значок профилей: сохранённые наборы экранов и окон, удаление с подтверждением", pane: .profiles) { _ in },

        windowSheet(name: "window-inspector-permissions", title: "Окно · доступ к окнам не выдан", subtitle: "Оранжевая кнопка «Нужен доступ» в шапке открывает «Права» справа", pane: .permissions) { values in
            values.permission = .notGranted
        },

        windowSheet(name: "window-now-writecheck-failed", title: "Окно · проверка записи провалилась: итог не обрезан и висит с крестиком", subtitle: "Текст ~200 знаков с советом, до 6 строк; не исчезает за 8 секунд, пока владелец сам не закроет") { values in
            values.banner = .afterWriteCheck(.failed(
                "экраны не удалось вернуть на место (система отказала на записи (смена режима, код 1000)). "
                    + "Расставьте их в «Системных настройках → Мониторы» или выйдите из системы: запись была только на сеанс"))
        },

        windowSheet(name: "window-now-notconnected", title: "Окно · страница · слой не подключён", subtitle: "Так выглядит программа, пока слои экранов и окон не подключены адаптерами") { values in
            values.display = .unavailable("слой не подключён")
            values.windows = .unavailable("слой не подключён")
            values.permission = .unknown
            values.canvas = .empty
            values.profiles = []
            values.settings = AppSettingsValues(autoRestore: false)
        },

        windowSheet(name: "window-update", title: "Окно · поверх открытой программы поставили новую сборку", subtitle: "«Перезапустить» в шапке, слева от значков", pane: .settings) { values in
            values.installedUpdate = InstalledUpdate(version: "0.1.0 (75)")
        },

        windowSheet(name: "window-glass-dense", title: "Окно · «Стекло окна» на самом плотном", subtitle: "Подложка окна почти сплошная (в программе сквозь неё едва виден рабочий стол)") { values in
            values.settings.windowGlass = 0
        },

        windowSheet(name: "window-glass-clear", title: "Окно · «Стекло окна» на самом прозрачном", subtitle: "Подложки нет: в программе сквозь окно виден размытый рабочий стол (здесь — ровный «стол» листа)") { values in
            values.settings.windowGlass = 1
        },
    ]
}

extension DesksSnapshot {
    /// Те же столы, но все окна на своих местах (без оранжевых рамок).
    var withoutMisplaced: DesksSnapshot {
        var copy = self
        copy.windows = copy.windows.map { window in
            var window = window
            window.misplacedGhostID = nil
            return window
        }
        return copy
    }
}
