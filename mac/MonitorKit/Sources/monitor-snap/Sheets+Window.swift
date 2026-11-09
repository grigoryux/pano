import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Окно целиком в характерных состояниях: всё на месте, три профиля, после «Вернуть» с невернувшимися окнами и открытым меню «···»,
// поле имени на карточке, ждём экраны, нет раскладки, нужен доступ, «куда встанут окна», слой не подключён (так выглядит настоящая
// программа, пока слои не подключены), мониторов нет на месте, новый тройной монитор по шагам владельца (второй вход → взять профили →
// взяли). Модель — настоящая `AppModel` на подставных службах; окно рисуется тем же `MainWindow`, что и в программе.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
private func windowSheet(name: String, title: String, subtitle: String, pane: Pane = .now, height: CGFloat? = nil, _ configure: (inout AppModel.Showcase) -> Void) -> Sheet {
    let model = AppModel.showcase { values in
        values.pane = pane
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

        windowSheet(name: "window-now-misplaced", title: "Окно · страница · два окна сдвинуты", subtitle: "Мониторы на месте, а два окна сдвинули: оранжевые рамки на схеме, «Включён «Работа» · 2 окна не на месте» и «Вернуть» синяя") { _ in },

        windowSheet(name: "window-profiles-three", title: "Окно · профили · обычный день", subtitle: "Три профиля карточками с картинкой (мониторы этого набора и окна профиля — как на схеме, настоящие значки), «Новый профиль» последней; «Запомнить» и «Вернуть» — в блоке справа сверху") { values in
            values.threeProfiles()
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-profiles-missing", title: "Окно · профили · после «Вернуть»: не вернула 5 окон · меню «···»", subtitle: "Список — значок и имя программы, причина словами, «Отменить» и «Скрыть»; всплывающим сообщением итог не повторяется. У «Вечер» открыто меню «···»", height: 900) { values in
            values.threeProfiles()
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
            values.windows = WindowLayerState(
                status: .restored(placed: 4, total: 9, reasons: [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)], at: MonitorFixtures.referenceNow),
                counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true)
            values.lastMissing = MonitorFixtures.fiveMissing()
            values.profileMenu = "arr-evening"
        },

        windowSheet(name: "window-profiles-editing", title: "Окно · профили · имя прямо на карточке", subtitle: "«Переименовать…» у «Монтаж» — поле прямо на карточке: Return — сохранить, Esc — отмена; такое имя уже есть или оно длиннее 40 знаков — почему, под полем") { values in
            values.threeProfiles()
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
            values.renamingArrangement = "arr-edit"
            values.arrangementDraft = "Монтаж видео"
        },

        windowSheet(name: "window-now-viewing-desktop", title: "Окно · страница · на левой показан неоткрытый стол", subtitle: "Владелец нажал точку «2» под плиткой левой панели: плитка показывает окна стола 2, подпись «· стол 2» и точка стола оранжевые, строка стола в карточке отмечена") { values in
            values.viewedDesktops = [MonitorFixtures.left: MonitorFixtures.Desks.left2]
        },

        windowSheet(name: "window-now-assembling", title: "Окно · страница · ждём экраны 3 из 4", subtitle: "Правая панель DisplayLink собирается позже остальных: пунктир, её окна ждут") { values in
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.lateRight(waitingFor: 7).monitors, ghosts: MonitorFixtures.windowGhosts(rightState: .waiting),
                desks: MonitorFixtures.desks())
        },

        windowSheet(name: "window-now-unrecognized", title: "Окно · страница · средняя не узнана", subtitle: "После перезагрузки средняя по HDMI пришла безымянным «Монитором» 1920×1080: «TriFold-M не узнан» и что сделать руками, без «Запомнить»") { values in
            values.display = DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: true, setIsComplete: false)
            // Ждать перестали («3 из 4»): у пропавшего отсчёта нет — оранжевый он потому, что не узнан.
            var canvas = MonitorFixtures.middleNotRecognized()
            canvas.monitors[1].presence = .ghost(waitingSince: nil)
            values.canvas = canvas
        },

        windowSheet(name: "window-now-noprofile", title: "Окно · страница · мониторы не запомнены", subtitle: "Первый запуск: «У этих мониторов пока нет профилей» и карточка «Новый профиль»; окна уже видны на схеме и в карточках мониторов — видно, что запомнится") { values in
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

        windowSheet(name: "window-now-incomplete", title: "Окно · страница · набор неполный", subtitle: "Правая панель не пришла за срок ожидания: «Подключено 3 из 4»; в её пунктире и в её маленькой карточке под остальными — «4 окна ждут»; «Запомнить» доступно, но не навязано") { values in
            values.display = DisplayLayerState(status: .incomplete(have: 3, want: 4), hasProfile: false, setIsComplete: false)
            values.settings = AppSettingsValues(autoRestore: false)
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.missingRightWithWindows.monitors, ghosts: MonitorFixtures.missingRightWithWindows.ghosts,
                desks: MonitorFixtures.desks())
        },

        windowSheet(name: "window-now-missing-three", title: "Окно · страница · три монитора не подключены", subtitle: "Ноутбук без панелей, DisplayLink Manager выключен: полная карточка — только у ноутбука, левая, средняя и правая — маленькими под ней («2 окна ждут», у правой — «Выключен DisplayLink Manager»); их пунктиры — на своих местах над ноутбуком") { values in
            let canvas = MonitorFixtures.missingThree(displayLinkOff: true)
            values.display = DisplayLayerState(status: .incomplete(have: 1, want: 4), hasProfile: true, setIsComplete: false)
            values.canvas = canvas
        },

        windowSheet(name: "window-now-ghost-shifted", title: "Окно · страница · пунктир вытолкнут из-под плитки", subtitle: "После сна macOS поставила левую на место средней, а средняя ещё не пришла (ждём 7 с): её пунктир — рядом с плитками, а не под левой; подписи не налезают друг на друга") { values in
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorFixtures.ghostShifted
        },

        windowSheet(name: "window-new-1-duplicate", title: "Окно · новые мониторы · 1 · TriFold-M подключён дважды", subtitle: "Новый тройной монитор: второй вход средней через DisplayLink — невидимый экран слева сверху (сплошная оранжевая рамка). Вопрос — полосой над профилями: «Спрятать» или «Это другой монитор»; до ответа «Новый профиль» ждёт и говорит почему") { values in
            values.newMonitors(.duplicate)
        },

        windowSheet(name: "window-new-2-carry", title: "Окно · новые мониторы · 2 · взять профили прежних", subtitle: "Второй вход спрятан (повторяет среднюю): в блоке «Профили» — «От прежних мониторов остались «Первая» и «Вторая»» с «Взять» и «Не нужно» (один раз); рядом — «Новый профиль» с полем имени") { values in
            values.newMonitors(.carry)
            values.newProfileDraft = "Работа"
        },

        windowSheet(name: "window-new-3-carried", title: "Окно · новые мониторы · 3 · профили взяты", subtitle: "Карточки «✓ Первая» и «Вторая» нового набора: нажатие ставит мониторы и окна целиком; под окном итог «Перенесла профили «Первая» и «Вторая»». Прежние мониторы — в «Настройках → Запомненные мониторы»") { values in
            values.newMonitors(.carried)
            values.banner = .afterCarryingOver(names: MonitorFixtures.carriedArrangements().map(\.name))
        },

        windowSheet(name: "window-now-permission", title: "Окно · страница · нужен доступ к окнам", subtitle: "Универсальный доступ не выдан: полоса над профилями с одной кнопкой «Выдать доступ…»; карточки профилей бледные и объясняют почему") { values in
            values.permission = .notGranted
        },

        windowSheet(name: "window-now-preview", title: "Окно · страница · мышь над «Вернуть»: куда встанут окна", subtitle: "Левая и средняя поменялись местами: на схеме пунктир — куда встанут окна, под ней — что будет с мониторами; ничего не двигается. Под окном сообщение об итоге") { values in
            values.preview = ChangePreview(
                layout: MonitorFixtures.swappedDiff,
                windows: WindowRestoreReport(dryRun: true, planned: 9, moved: 0, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 2)]),
                createdAt: MonitorFixtures.referenceNow
            )
            values.banner = Banner(id: 1, text: "Мониторы запомнены · 4 монитора", tone: .good)
            values.windows = WindowLayerState(status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true)
        },

        windowSheet(name: "window-now-preview-refusal", title: "Окно · страница · куда встанут окна · окна отказались считать", subtitle: "Мониторы ещё не подтверждены: пунктира окон нет, а что будет с мониторами — под схемой") { values in
            values.preview = ChangePreview(
                layout: MonitorFixtures.swappedDiff,
                windows: WindowRestoreReport(
                    dryRun: true, planned: 0, moved: 0, refusal: "мониторы ещё не подтверждены — подождите несколько секунд"),
                createdAt: MonitorFixtures.referenceNow
            )
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-now-preview-session", title: "Окно · страница · куда встанут окна · только до выхода из системы", subtitle: "Подключён лишний монитор (телевизор): «Вернуть» поставит мониторы только до выхода из системы — об этом сказано под схемой до нажатия") { values in
            values.canvas = MonitorsCanvasModel(
                monitors: MonitorFixtures.monitors() + [
                    CanvasMonitor(slot: SlotID("телевизор"), name: "LG TV", bounds: CGRect(x: 4616, y: 0, width: 1920, height: 1080), presence: .active),
                ])
            values.preview = ChangePreview(
                layout: LayoutDiff(changes: MonitorFixtures.swappedDiff.changes, persistence: .session, sessionReasons: [.extra(["LG TV"])]),
                windows: nil,
                createdAt: MonitorFixtures.referenceNow
            )
        },

        windowSheet(name: "window-now-preview-missed", title: "Окно · страница · куда встанут окна · сдвигать нечего", subtitle: "Мониторы на местах, сдвигать нечего: на схеме пунктира нет, под ней — «Мониторы на местах»") { values in
            values.preview = ChangePreview(
                layout: LayoutDiff(changes: []),
                windows: WindowRestoreReport(dryRun: true, planned: 0, moved: 0, reasons: missedReasons),
                createdAt: MonitorFixtures.referenceNow
            )
            // Сдвигать нечего — значит и рамок «не на месте» нет (рамки — это окна, которые план сдвинул бы).
            values.canvas.desks = MonitorFixtures.desks().withoutMisplaced
        },

        windowSheet(name: "window-profiles-banner-missed", title: "Окно · «Вернуть только окна» · сдвигать нечего, но окна не нашлись", subtitle: "Сообщение под окном после «Вернуть только окна» из «Настроек → Дополнительно»: причины вместо «Окна уже на местах»", pane: .settings) { values in
            values.banner = .afterApplyingWindows(WindowRestoreReport(dryRun: false, planned: 0, moved: 0, reasons: missedReasons))
        },

        windowSheet(name: "window-inspector-settings", title: "Окно · настройки открыты справа", subtitle: "Значок шестерёнки в углу — единственный в шапке: «Доступ к окнам», переключатели, скорость курсора, стекло окна, «Запомненные мониторы» («Забыть» — только у неподключённых); остальное свёрнуто под «Дополнительно»", pane: .settings, height: 1300) { _ in },

        windowSheet(name: "window-inspector-settings-advanced", title: "Окно · настройки · «Дополнительно» раскрыто", subtitle: "Отдельные шаги, проверка мониторов и паузы ожидания; закрывается тем же нажатием", pane: .settings, height: 2050) { values in
            values.settingsAdvancedOpen = true
        },

        windowSheet(name: "window-inspector-access", title: "Окно · доступ к окнам не выдан · настройки открыты", subtitle: "Полоса над профилями с «Выдать доступ…» и та же строка «Доступ к окнам» в «Настройках» — «не выдан», «Выдать доступ…» и «Проверить»", pane: .settings, height: 1300) { values in
            values.permission = .notGranted
        },

        windowSheet(name: "window-now-writecheck-failed", title: "Окно · проверка мониторов провалилась: итог висит с крестиком", subtitle: "Два предложения с советом; не исчезает за 8 секунд, пока владелец сам не закроет") { values in
            values.banner = .afterWriteCheck(.failed(
                "мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова"))
        },

        windowSheet(name: "window-now-displaylink-off", title: "Окно · выключен DisplayLink Manager: правой нет", subtitle: "Состояние говорит, кого ждём и почему он не появится, и предлагает запустить DisplayLink Manager; на карточке правой — то же") { values in
            values.display = DisplayLayerState(status: .assembling(have: 3, want: 4, since: MonitorFixtures.ago(12)), hasProfile: true, setIsComplete: false)
            values.canvas = MonitorFixtures.rightWithDisplayLinkOff(waitingFor: 12)
            values.canvas.ghosts = MonitorFixtures.windowGhosts(rightState: .waiting)
            values.canvas.desks = MonitorFixtures.desks()
        },

        windowSheet(name: "window-now-notconnected", title: "Окно · страница · программа не смогла начать следить за мониторами", subtitle: "Редкий сбой запуска: состояние предлагает перезапустить PANO") { values in
            values.display = .unavailable(NotConnected.displaysReason)
            values.windows = .unavailable(NotConnected.windowsReason)
            values.permission = .unknown
            values.canvas = .empty
            values.profiles = []
            values.settings = AppSettingsValues(autoRestore: false)
        },

        windowSheet(name: "window-update", title: "Окно · поверх открытой программы поставили новую сборку", subtitle: "«Перезапустить» в шапке, слева от «⚙»", pane: .settings, height: 1300) { values in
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
