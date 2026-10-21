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

    @Test("Ждём мониторы: «Мониторы поставлю на места…» обещано только при включённом автовосстановлении; при выключенном — «покажу, что изменится»")
    func assemblingPromise() {
        let status = RestoreStatus.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7))
        #expect(present(status, autoRestore: true).subtitle == "Мониторы поставлю на места, когда подключатся все")
        #expect(present(status, autoRestore: false).subtitle == "Когда подключатся все мониторы, покажу, что изменится")
        let model = AppModel.showcase {
            $0.setStatus(status)
            $0.settings.autoRestore = false
        }
        #expect(model.presentation.subtitle == "Когда подключатся все мониторы, покажу, что изменится", "модель передаёт своё значение переключателя")
        model.setAutoRestore(true)
        #expect(model.presentation.subtitle == "Мониторы поставлю на места, когда подключатся все")
    }

    @Test("Предел ожидания в заголовке — из настройки «Ожидание недостающего монитора»: модель передаёт её значение")
    func assemblingLimitFromSettings() {
        let model = AppModel.showcase {
            $0.setStatus(.assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)))
            $0.canvas = MonitorFixtures.lateRight(waitingFor: 7)
        }
        #expect(model.presentation.title == "Ждём TriFold-R · 7 с из 45", "по умолчанию ждём 45 с")
        model.setTuning(.partialSet, to: 120)
        #expect(model.presentation.title == "Ждём TriFold-R · 7 с из 2 мин", "поменяли настройку — предел в заголовке тот же")
    }

    @Test("«Мониторы стоят не так»: при выключенном «Возвращать само» так и сказано, при включённом — без утверждения, что оно выключено")
    func layoutDiffersSubtitle() {
        let status = RestoreStatus.layoutDiffers(changes: 2)
        #expect(present(status, autoRestore: false).subtitle == "Само не возвращаю: сдвинула бы 2 монитора. Нажмите «Вернуть»")
        #expect(present(status, autoRestore: true).subtitle == "Сдвинула бы 2 монитора", "включили, а слой ещё не принял значение: не говорим «выключено»")
    }

    @Test("Нет раскладки: подсказка называет кнопку той подписью, что стоит в панели и на странице")
    func noProfileNamesTheButton() throws {
        let spec = menu(.noProfile, ActionContext(hasLayoutProfile: false, hasWindowProfile: false))
        let remember = try #require(spec.command(.remember)).title
        let subtitle = try #require(present(.noProfile).subtitle)
        #expect(subtitle.contains("«\(remember)»"), "\(subtitle)")
        #expect(subtitle == "Расставьте окна как нужно и нажмите «Запомнить»")
    }

    @Test("«Возвращаю…» без счётчика, пока сделано ноль: ни «0 из 2» в подписи, ни «0/2» на значке; с настоящим счётчиком — как было")
    func restoringWithoutCounterAtZero() {
        let zero = present(.restoring(done: 0, total: 2))
        #expect(zero.compact == "Возвращаю…" && zero.title == "Возвращаю всё на места", "это и мониторы, и окна — не «расстановку»")
        #expect(zero.subtitle == nil)
        #expect(zero.glyph == MenuBarGlyph(symbol: "display.2", badge: .symbol("ellipsis")), "число на значке не рисуется")
        #expect(!zero.help.contains("0 из") && !zero.compact.contains("0 из") && zero.tone == .progress)
        let counting = present(.restoring(done: 1, total: 2))
        #expect(counting.compact == "Возвращаю · 1 из 2" && counting.subtitle == "1 из 2" && counting.glyph.badge == .text("1/2"))
    }

    @Test("Модель в состоянии «ставлю мониторы на места» (мост даёт 0 из N): подпись и значок без счётчика")
    func modelRestoringZero() {
        let model = AppModel.showcase { $0.display.status = .applying(done: 0, total: 2) }
        #expect(model.status == .restoring(done: 0, total: 2))
        #expect(model.presentation.compact == "Возвращаю…" && model.presentation.glyph.badge == .symbol("ellipsis"))
    }

    // MARK: Кнопки, которые открывают панель, не обещают запрос

    @Test("Пункты и кнопки, что только открывают «Права», называются «Открыть «Права»»; «Выдать доступ…» с многоточием — только у настоящего запроса")
    func ellipsisOnlyOnTheRealPrompt() {
        #expect(PermissionAction.request.title == "Выдать доступ…" && PermissionAction.request.command == .requestPermission)
        #expect(present(.needsPermission(.notGranted)).callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission))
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
        let permissionItem = menu(.needsPermission(.notGranted), ActionContext(permission: .notGranted)).callToAction
        #expect(permissionItem?.title == "Выдать доступ…" && permissionItem?.command == .requestPermission, "в панели из меню — тот же призыв")
        let earlierItem = menu(.needsPermission(.grantedToEarlierBuild), ActionContext(permission: .grantedToEarlierBuild)).callToAction
        #expect(earlierItem?.title == "Открыть «Права»" && earlierItem?.command == .openWindow(.permissions))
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
        #expect(ActionHints.autoRestoreUnavailable == "Сейчас переключить нельзя: PANO не следит за мониторами или файл с их положением повреждён.")
        #expect(present(.failed(.displayLayer(reason: "нет связи"))).title == "PANO не следит за мониторами")
        #expect(present(.failed(.windowLayer(reason: "нет связи"))).title == "PANO не следит за окнами")
        #expect(ActionHints.windows(status: .failed(.displayLayer(reason: "нет связи")), context: ActionContext())
                == "Окна ждут, пока PANO снова начнёт следить за мониторами")
        #expect(ActionHints.displays(status: .failed(.displayLayer(reason: "нет связи")), context: ActionContext())
                == "Кнопки заработают, когда PANO снова начнёт следить за мониторами", "причину говорит состояние — подсказка её не повторяет")
    }

    @Test("Глоссарий: в состояниях, подсказках и итогах нет «раскладки», «экранов-мониторов», «панелей», «слоя», «сборки», «снимка», «сеанса», «драйвера» и координат")
    func glossary() {
        // «экран» как устройство запрещён (это «монитор»); «Экран ноутбука», «во весь экран», «на экране» (место «экран» у безымянного) — можно.
        let banned = [
            "раскладк", "экраны", "экранов", "экрана ", "экраном", "панел", "слой", "слоя", "сборк", "снимок", "снимк", "сеанс",
            "драйвер", "профил", "проверка записи", "проверки записи", "(", "Встроенный дисплей", "Включить DisplayLink",
        ]
        func clean(_ text: String?, _ label: String) {
            guard let text else { return }
            for word in banned where text.contains(word) {
                Issue.record("\(label): «\(text)» — «\(word)»")
            }
        }
        let missing = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        let off = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true)
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for autoRestore in [false, true] {
                for who in [nil, missing, off] {
                    let p = StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: autoRestore, missing: who, waitLimit: 45)
                    clean(p.title, "\(name) заголовок"); clean(p.subtitle, "\(name) пояснение"); clean(p.compact, "\(name) короткая подпись")
                    clean(p.callToAction?.title, "\(name) призыв")
                }
            }
        }
        for permission in PermissionState.allCases {
            for (name, status) in MonitorFixtures.allStatuses(now: now) {
                for busy in [false, true] {
                    let context = ActionContext(
                        permission: permission, hasLayoutProfile: !busy, setIsComplete: busy, displayBusy: busy, savedLayoutWaitsForScreens: true)
                    clean(ActionHints.displays(status: status, context: context, missing: missing), "\(name) подсказка «Мониторы»")
                    clean(ActionHints.windows(status: status, context: context), "\(name) подсказка «Окна»")
                }
            }
            for row in PermissionChecklist.rows(for: permission) { clean(row.value, "право: слово"); clean(row.detail, "право: пояснение") }
        }
        for field in RestoreTuning.Field.allCases { clean(field.title, "пауза"); clean(field.hint, "пояснение паузы") }
        for check in WriteCheck.allCases { clean(check.title, "проверка"); clean(check.hint, "пояснение проверки") }
        for kind in PartialReason.Kind.allCases { clean(kind.phrase, "причина") }
        clean(ActionMessages.text(for: .done(count: 4), subject: .layout).text, "итог «Запомнить только мониторы»")
        clean(ActionMessages.applyLayout(.done()).text, "итог «Вернуть только мониторы»")
        clean(ActionMessages.writeCheck(.done()).text, "итог проверки")
        clean(ActionMessages.remembered(layout: .done(count: 4), windows: nil, permission: .notGranted).text, "итог «Запомнить»")
        clean(ActionMessages.restored(layout: .done(count: 2), windows: nil, windowsSkipped: "нужен доступ").text, "итог «Вернуть»")
        clean(WindowCounts(seen: 9, known: 29, saved: 9).caption, "подпись про окна")
    }

    @Test("Подсказки проверки мониторов: почему её не начать — своими словами для каждой причины")
    func writeCheckHints() {
        func hint(_ context: ActionContext, status: RestoreStatus = .idle, checking: Bool = false) -> String? {
            ActionHints.writeCheck(availability: ActionAvailability.make(status: status, context: context), context: context, isChecking: checking)
        }
        #expect(hint(ActionContext()) == nil, "проверка доступна — подсказки нет")
        #expect(hint(ActionContext(displayBusy: true), status: .settling) == "Подождите: мониторы ещё меняются.")
        #expect(hint(ActionContext(hasLayoutProfile: false), status: .noProfile) == "Сначала нажмите «Запомнить» на главной странице: проверке нужно запомненное положение мониторов.")
        #expect(hint(ActionContext(setIsComplete: false), status: .incompleteSet(have: 3, want: 4)) == "Набор неполный — подождите, пока подключатся все мониторы.")
        #expect(hint(ActionContext(), status: .failed(.displayLayer(reason: "x"))) == "Сейчас проверку не начать: PANO не следит за мониторами.")
        #expect(hint(ActionContext(displayBusy: true), status: .settling, checking: true) == nil, "проверка уже идёт — о ней говорит другая строка")
    }

    // MARK: Имя программы

    @Test("Имя программы в тексте права берётся у модели (у отладочной сборки оно другое), а не зашито в строку")
    func appNameInPermissionTexts() {
        for state in [PermissionState.notGranted, .grantedToEarlierBuild] {
            let normal = PermissionChecklist.rows(for: state)[0]
            #expect(normal.detail.contains("PANO"), "по умолчанию — «PANO»")
            let renamed = PermissionChecklist.rows(for: state, appName: "Тестовая программа")[0]
            #expect(renamed.detail.contains("Тестовая программа") && !renamed.detail.contains("PANO"), "\(state): имя взято из параметра")
        }
        #expect(PermissionChecklist.rows(for: .notGranted, appName: "PANO (dev)")[0].detail.contains("включите PANO (dev) в списке «Универсальный доступ»"))
        #expect(PermissionChecklist.rows(for: .grantedToEarlierBuild, appName: "PANO (dev)")[0].detail.contains("снова включите PANO (dev) в списке «Универсальный доступ»"))
        #expect(PermissionChecklist.rows(for: .granted, appName: "PANO (dev)")[0].detail == "Всё в порядке: PANO (dev) видит и двигает окна.")

        let model = AppModel.showcase { $0.permission = .notGranted }
        #expect(model.appName == "PANO", "в тестах — по умолчанию")
        model.appName = "PANO (dev)"
        #expect(model.checklist[0].detail.contains("включите PANO (dev) в списке"), "модель отдаёт чек-листу имя, которое поставила оболочка")
    }

    // MARK: «Видно N окон»

    @Test("Подпись про окна: видно не всё — сколько ещё и где они; видно всё — «Видно все N окон»")
    func windowCaption() {
        func caption(_ seen: Int, _ known: Int) -> String? { WindowCounts(seen: seen, known: known, saved: 0).caption }
        #expect(caption(9, 29) == "Ещё 20 окон свёрнуты или на других столах")
        #expect(caption(9, 9) == "Видно все 9 окон", "«ещё 0 окон…» — глупость")
        #expect(caption(2, 2) == "Видно все 2 окна")
        #expect(caption(21, 21) == "Видно все 21 окно")
        #expect(caption(1, 1) == "Видно 1 окно")
        #expect(caption(0, 0) == nil, "сведений об окнах нет — подписи нет")
        #expect(caption(0, 5) == "Ещё 5 окон свёрнуты или на других столах")
        #expect(caption(8, 9) == "Ещё 1 окно свёрнуто или на другом столе")
        #expect(caption(9, 12) == "Ещё 3 окна свёрнуты или на других столах")
        #expect(caption(9, 30) == "Ещё 21 окно свёрнуто или на других столах")
    }
}
