import Foundation
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Тексты для человека: обещают только то, что программа делает; называют кнопки их настоящими подписями; без жаргона
// («слой экранов», «слой окон») и без имён, зашитых в строки (имя программы у отладочной сборки другое).
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Тексты: обещают только то, что программа делает, и без жаргона")
struct TextsTests {
    let now = MonitorFixtures.referenceNow
    let zone = MonitorFixtures.timeZone

    func present(_ status: RestoreStatus, autoRestore: Bool = false) -> StatusPresentation {
        StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: autoRestore)
    }

    func menu(_ status: RestoreStatus, _ context: ActionContext = ActionContext()) -> MenuSpec {
        MenuSpec.make(status: status, presentation: present(status, autoRestore: context.autoRestore), context: context, timeZone: zone)
    }

    // MARK: Обещания

    @Test("Ждём экраны: «Верну раскладку…» обещано только при включённом автовосстановлении; при выключенном — «покажет, что изменится»")
    func assemblingPromise() {
        let status = RestoreStatus.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7))
        #expect(present(status, autoRestore: true).subtitle == "Верну раскладку, когда подключатся все экраны")
        #expect(present(status, autoRestore: false).subtitle == "Когда подключатся все экраны, программа покажет, что изменится")
        let model = AppModel.showcase {
            $0.setStatus(status)
            $0.settings.autoRestore = false
        }
        #expect(model.presentation.subtitle == "Когда подключатся все экраны, программа покажет, что изменится", "модель передаёт своё значение переключателя")
        model.setAutoRestore(true)
        #expect(model.presentation.subtitle == "Верну раскладку, когда подключатся все экраны")
    }

    @Test("«Экраны стоят не так»: при выключенном автовосстановлении так и сказано, при включённом — без утверждения, что оно выключено")
    func layoutDiffersSubtitle() {
        let status = RestoreStatus.layoutDiffers(changes: 2)
        #expect(present(status, autoRestore: false).subtitle == "Автовосстановление выключено: сдвинула бы 2 экрана")
        #expect(present(status, autoRestore: true).subtitle == "Сдвинула бы 2 экрана", "включили, а слой ещё не принял значение: не говорим «выключено»")
    }

    @Test("Нет раскладки: подсказка называет обе кнопки сохранения теми подписями, что стоят в меню")
    func noProfileNamesBothButtons() throws {
        let spec = menu(.noProfile, ActionContext(hasLayoutProfile: false, hasWindowProfile: false))
        let saveLayout = try #require(spec.command(.saveLayout)).title
        let saveWindows = try #require(spec.command(.saveWindows)).title
        let subtitle = try #require(present(.noProfile).subtitle)
        #expect(subtitle.contains("«\(saveLayout)»") && subtitle.contains("«\(saveWindows)»"), "\(subtitle)")
        #expect(subtitle == "Расставьте окна как нужно, нажмите «Сохранить текущую раскладку», а затем «Сохранить окна для этого набора»")
        #expect(!subtitle.contains("«Сохранить»"), "«Сохранить» сохраняет только экраны — одной кнопки на всё нет")
    }

    @Test("«Возвращаю…» без счётчика, пока сделано ноль: ни «0 из 2» в подписи, ни «0/2» на значке; с настоящим счётчиком — как было")
    func restoringWithoutCounterAtZero() {
        let zero = present(.restoring(done: 0, total: 2))
        #expect(zero.compact == "Возвращаю…" && zero.title == "Возвращаю расстановку")
        #expect(zero.subtitle == nil)
        #expect(zero.glyph == MenuBarGlyph(symbol: "display.2", badge: .symbol("ellipsis")), "число на значке не рисуется")
        #expect(!zero.help.contains("0 из") && !zero.compact.contains("0 из") && zero.tone == .progress)
        let counting = present(.restoring(done: 1, total: 2))
        #expect(counting.compact == "Возвращаю · 1 из 2" && counting.subtitle == "1 из 2" && counting.glyph.badge == .text("1/2"))
    }

    @Test("Модель в состоянии «записываю раскладку» (мост даёт 0 из N): подпись и значок без счётчика")
    func modelRestoringZero() {
        let model = AppModel.showcase { $0.display.status = .applying(done: 0, total: 2) }
        #expect(model.status == .restoring(done: 0, total: 2))
        #expect(model.presentation.compact == "Возвращаю…" && model.presentation.glyph.badge == .symbol("ellipsis"))
    }

    // MARK: Кнопки, которые открывают панель, не обещают запрос

    @Test("Пункты и кнопки, что только открывают «Права», называются «Открыть «Права»»; «Выдать доступ…» с многоточием — только у настоящего запроса")
    func ellipsisOnlyOnTheRealPrompt() {
        #expect(PermissionAction.request.title == "Выдать доступ…" && PermissionAction.request.command == .requestPermission)
        #expect(present(.needsPermission(.notGranted)).callToAction == StatusCallToAction(title: "Открыть «Права»", command: .openWindow(.permissions)))
        #expect(present(.needsPermission(.grantedToEarlierBuild)).callToAction?.title == "Открыть «Права»")
        let contexts = [ActionContext(), ActionContext(permission: .notGranted), ActionContext(permission: .grantedToEarlierBuild, canUndo: true)]
        var seen: [(title: String, command: AppCommand)] = []
        for (_, status) in MonitorFixtures.allStatuses(now: now) {
            if let cta = present(status).callToAction { seen.append((title: cta.title, command: cta.command)) }
            for context in contexts { seen += menu(status, context).commands.map { (title: $0.title, command: $0.command) } }
        }
        #expect(!seen.isEmpty)
        for (title, command) in seen {
            if title.contains("Выдать доступ") { #expect(command == .requestPermission, "«\(title)» с многоточием обещает запрос, а команда — \(command)") }
            if case .openWindow = command { #expect(!title.hasSuffix("…"), "«\(title)» только открывает окно") }
        }
        let permissionItem = menu(.needsPermission(.notGranted), ActionContext(permission: .notGranted)).command(.openWindow(.permissions))
        #expect(permissionItem?.title == "Открыть «Права»")
    }

    // MARK: Жаргон

    @Test("Жаргона «слой экранов» и «слой окон» в текстах для человека нет: состояния, подсказки, настройки")
    func noLayerJargon() {
        let banned = ["слой экранов", "слой окон", "слоя экранов", "слоя окон", "слою экранов", "слою окон"]
        func clean(_ text: String?, _ label: String) {
            guard let text else { return }
            #expect(!banned.contains { text.lowercased().contains($0) }, "\(label): «\(text)»")
        }
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for autoRestore in [false, true] {
                let p = present(status, autoRestore: autoRestore)
                clean(p.title, "\(name) заголовок"); clean(p.subtitle, "\(name) пояснение"); clean(p.compact, "\(name) короткая подпись"); clean(p.help, "\(name) подсказка")
            }
        }
        let permissions: [PermissionState] = [.granted, .notGranted, .grantedToEarlierBuild, .unknown]
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for permission in permissions {
                for flags in [(false, false, true), (true, false, false), (false, true, false), (false, false, false)] {
                    let context = ActionContext(
                        permission: permission, hasLayoutProfile: flags.2, hasWindowProfile: flags.2, setIsComplete: !flags.0,
                        displayBusy: flags.0, windowsBusy: flags.1, savedLayoutWaitsForScreens: true
                    )
                    clean(ActionHints.displays(status: status, context: context), "\(name) подсказка «Экраны»")
                    clean(ActionHints.windows(status: status, context: context), "\(name) подсказка «Окна»")
                    let availability = ActionAvailability.make(status: status, context: context)
                    clean(ActionHints.writeCheck(availability: availability, context: context, isChecking: false), "\(name) подсказка проверки записи")
                }
            }
        }
        clean(ActionHints.autoRestoreUnavailable, "переключатель автовосстановления")
        #expect(ActionHints.autoRestoreUnavailable.contains("часть программы, которая следит за экранами"))
        #expect(present(.failed(.displayLayer(reason: "нет связи"))).title == "Программа не следит за экранами")
        #expect(present(.failed(.windowLayer(reason: "нет связи"))).title == "Программа не следит за окнами")
        #expect(ActionHints.windows(status: .failed(.displayLayer(reason: "нет связи")), context: ActionContext())
                == "Окна ждут, пока заработает та часть программы, что следит за экранами")
    }

    @Test("Подсказки проверки записи: почему её не начать — своими словами для каждой причины")
    func writeCheckHints() {
        func hint(_ context: ActionContext, status: RestoreStatus = .idle, checking: Bool = false) -> String? {
            ActionHints.writeCheck(availability: ActionAvailability.make(status: status, context: context), context: context, isChecking: checking)
        }
        #expect(hint(ActionContext()) == nil, "проверка доступна — подсказки нет")
        #expect(hint(ActionContext(displayBusy: true), status: .settling) == "Подождите: экраны ещё меняются.")
        #expect(hint(ActionContext(hasLayoutProfile: false), status: .noProfile) == "Сначала сохраните раскладку на панели «Сейчас»: из неё берутся места экранов.")
        #expect(hint(ActionContext(setIsComplete: false), status: .incompleteSet(have: 3, want: 4)) == "Набор неполный — подождите, пока подключатся все экраны.")
        #expect(hint(ActionContext(), status: .failed(.displayLayer(reason: "x"))) == "Сейчас проверку не начать: часть программы, которая следит за экранами, не работает.")
        #expect(hint(ActionContext(displayBusy: true), status: .settling, checking: true) == nil, "проверка уже идёт — о ней говорит другая строка")
    }

    // MARK: Имя программы

    @Test("Имя программы в тексте права берётся у модели (у отладочной сборки оно другое), а не зашито в строку")
    func appNameInPermissionTexts() {
        for state in [PermissionState.notGranted, .grantedToEarlierBuild] {
            let normal = PermissionChecklist.rows(for: state)[0]
            #expect(normal.detail.contains("Monitor"), "по умолчанию — «Monitor»")
            let renamed = PermissionChecklist.rows(for: state, appName: "Тестовая программа")[0]
            #expect(renamed.detail.contains("Тестовая программа") && !renamed.detail.contains("Monitor"), "\(state): имя взято из параметра")
        }
        #expect(PermissionChecklist.rows(for: .notGranted, appName: "Monitor (dev)")[0].detail.contains("включите Monitor (dev) в списке «Универсальный доступ»"))
        #expect(PermissionChecklist.rows(for: .grantedToEarlierBuild, appName: "Monitor (dev)")[0].detail.contains("удалите строку Monitor (dev) кнопкой «−»"))

        let model = AppModel.showcase { $0.permission = .notGranted }
        #expect(model.appName == "Monitor", "в тестах — по умолчанию")
        model.appName = "Monitor (dev)"
        #expect(model.checklist[0].detail.contains("включите Monitor (dev) в списке"), "модель отдаёт чек-листу имя, которое поставила оболочка")
    }

    // MARK: «Видно N окон»

    @Test("Подпись над кнопками окон: видно не всё — объясняем, где остальные; видно всё — «Видно все N окон»")
    func windowCaption() {
        func caption(_ seen: Int, _ known: Int) -> String? { WindowCounts(seen: seen, known: known, saved: 0).caption }
        #expect(caption(9, 29) == "Видно 9 из 29: остальные на других столах, свёрнуты или служебные")
        #expect(caption(9, 9) == "Видно все 9 окон", "«Видно 9 из 9: остальные на других столах…» — глупость")
        #expect(caption(2, 2) == "Видно все 2 окна")
        #expect(caption(21, 21) == "Видно все 21 окно")
        #expect(caption(1, 1) == "Видно 1 окно")
        #expect(caption(0, 0) == nil, "сведений об окнах нет — подписи нет")
        #expect(caption(0, 5) == "Видно 0 из 5: остальные на других столах, свёрнуты или служебные")
    }
}
