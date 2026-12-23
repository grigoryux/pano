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
        let headline = DeskHeadline.panel(
            status, profile: context.hasWindowProfile ? "Работа" : nil, autoRestore: context.autoRestore, now: now, timeZone: zone)
        return MenuSpec.make(status: status, headline: headline, context: context, timeZone: zone)
    }

    // MARK: Обещания

    @Test("Ждём мониторы: ничего не обещаем ни при каком положении «Возвращать после сна» — пояснения нет (владелец: меньше текста)")
    func assemblingPromise() {
        let status = RestoreStatus.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7))
        #expect(present(status, autoRestore: true).subtitle == nil)
        #expect(present(status, autoRestore: false).subtitle == nil)
    }

    @Test("Предел ожидания в заголовке не показываем: «Ждём TriFold-R · 7 с» при любой настройке «Ожидание недостающего монитора»")
    func assemblingWithoutLimit() {
        let model = AppModel.showcase {
            $0.setStatus(.assembling(have: 3, want: 4, since: MonitorFixtures.ago(7)))
            $0.canvas = MonitorFixtures.lateRight(waitingFor: 7)
        }
        #expect(model.presentation.title == "Ждём TriFold-R · 7 с")
        model.setTuning(.partialSet, to: 120)
        #expect(model.presentation.title == "Ждём TriFold-R · 7 с")
    }

    @Test("«Мониторы стоят не так»: при выключенном «Возвращать после сна» — «Нажмите «Вернуть»», при включённом пояснения нет (встанут сами); модель передаёт своё значение переключателя")
    func layoutDiffersSubtitle() {
        let status = RestoreStatus.layoutDiffers(changes: 2)
        #expect(present(status, autoRestore: false).subtitle == "Нажмите «Вернуть»")
        #expect(present(status, autoRestore: true).subtitle == nil)
        let model = AppModel.showcase {
            $0.setStatus(status)
            $0.settings.autoRestore = false
        }
        #expect(model.presentation.subtitle == "Нажмите «Вернуть»")
        model.setAutoRestore(true)
        #expect(model.presentation.subtitle == nil)
    }

    @Test("Нет раскладки: подсказка называет кнопку той подписью, что стоит в панели и на странице")
    func noProfileNamesTheButton() throws {
        let spec = menu(.noProfile, ActionContext(hasLayoutProfile: false, hasWindowProfile: false))
        let remember = try #require(spec.command(.remember)).title
        let subtitle = try #require(present(.noProfile).subtitle)
        #expect(subtitle.contains("«\(remember)»"), "\(subtitle)")
        #expect(subtitle == "Расставьте окна и нажмите «Запомнить»")
    }

    @Test("«Возвращаю…» без счётчика, пока сделано ноль: ни «0 из 2» в подписи, ни «0/2» на значке; с настоящим счётчиком — как было")
    func restoringWithoutCounterAtZero() {
        let zero = present(.restoring(done: 0, total: 2))
        #expect(zero.compact == "Возвращаю…" && zero.title == "Возвращаю на места…", "это и мониторы, и окна — не «расстановку»")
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

    @Test("Пункты и кнопки, что только открывают окно или настройки, — без многоточия; «Выдать доступ…» с многоточием — только у настоящего запроса")
    func ellipsisOnlyOnTheRealPrompt() {
        #expect(PermissionAction.request.title == "Выдать доступ…" && PermissionAction.request.command == .requestPermission)
        #expect(present(.needsPermission(.notGranted)).callToAction == StatusCallToAction(title: "Выдать доступ…", command: .requestPermission))
        #expect(present(.needsPermission(.grantedToEarlierBuild)).callToAction == StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings))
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
        #expect(earlierItem?.title == "Открыть настройки" && earlierItem?.command == .openAccessibilitySettings)
        // У вопроса наверху — те же кнопки, что у строки состояния.
        for (_, status) in MonitorFixtures.allStatuses(now: now) {
            guard let banner = SystemBanner.make(status, now: now, timeZone: zone) else { continue }
            for action in [banner.primary, banner.secondary].compactMap({ $0 }) where action.title.contains("Выдать доступ") {
                #expect(action.command == .requestPermission, "«\(action.title)» наверху обещает запрос, а команда — \(action.command)")
            }
        }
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
        #expect(ActionHints.autoRestoreUnavailable == "Сейчас не переключить: PANO не видит мониторы или файл с ними повреждён.")
        #expect(present(.failed(.displayLayer(reason: "нет связи"))).title == "PANO не видит мониторы")
        #expect(present(.failed(.windowLayer(reason: "нет связи"))).title == "PANO не видит окна")
        #expect(ActionHints.windows(status: .failed(.displayLayer(reason: "нет связи")), context: ActionContext())
                == "Окна ждут, пока PANO снова увидит мониторы")
        #expect(ActionHints.displays(status: .failed(.displayLayer(reason: "нет связи")), context: ActionContext())
                == "Кнопки заработают, когда PANO снова увидит мониторы", "причину говорит состояние — подсказка её не повторяет")
    }

    @Test("Глоссарий: в состояниях, подсказках и итогах нет «раскладки», «расстановки» (это «профиль»), «экранов-мониторов», «панелей», «слоя», «сборки», «снимка», «сеанса», «драйвера» и координат")
    func glossary() {
        // «экран» как устройство запрещён (это «монитор»); «Экран ноутбука», «во весь экран», «на экране» (место «экран» у безымянного) — можно.
        // Сохранённая расстановка окон для человека — «профиль» (владелец 09.11.2026): «профил» можно, «расстановк» — нет.
        let banned = [
            "раскладк", "расстановк", "экраны", "экранов", "экрана ", "экраном", "панел", "слой", "слоя", "сборк", "снимок", "снимк", "сеанс",
            "драйвер", "проверка записи", "проверки записи", "(", "Встроенный дисплей", "Включить DisplayLink",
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
                    let p = StatusPresenter.present(status, now: now, timeZone: zone, autoRestore: autoRestore, missing: who)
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
        // Второй вход и перенос — поверх каждого состояния, куда они проходят; подписи кнопок, пока действие идёт.
        let duplicate = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for names in [["Первая"], ["Первая", "Вторая"], ["Первая", "Вторая", "Третья"]] {
                let offer = StatusPresenter.CarryOverOffer(setID: MonitorFixtures.oldSetID, names: names)
                for p in [
                    StatusPresenter.present(status, now: now, timeZone: zone, duplicate: duplicate),
                    StatusPresenter.present(status, now: now, timeZone: zone, carryOver: offer),
                ] {
                    clean(p.title, "\(name) заголовок"); clean(p.subtitle, "\(name) пояснение"); clean(p.compact, "\(name) короткая подпись")
                    clean(p.callToAction?.title, "\(name) призыв"); clean(p.secondaryAction?.title, "\(name) ссылка")
                }
            }
        }
        for activity in [
            Activity.hidingDuplicate, .decidingDuplicate, .carryingOver, .showingDuplicate, .applyingArrangement, .savingArrangement, .remembering,
        ] {
            clean(activity.title, "идёт: \(activity)")
        }
        for kind in [ArrangementApply.Kind.switching, .reapplying, .remembering] { clean(ArrangementApply(id: "a", kind: kind).title, "карточка: \(kind)") }
        // Блок «Профили»: строка состояния, вопрос наверху, «Не вернула N окон», «Запомненные мониторы», карточки, их меню и подсказки.
        let duplicateScreen = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)
        let unrecognized = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false, unrecognized: true)
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for profile in [nil, "Работа"] as [String?] {
                for misplaced in [0, 2] {
                    for returning in [false, true] {
                        let line = ProfileStatusLine.make(status: status, profile: profile, misplacedWindows: misplaced, returning: returning)
                        clean(line.title, "\(name) что с профилем"); clean(line.detail, "\(name) подпись профиля")
                    }
                }
            }
            for who in [nil, missing, off, unrecognized] as [StatusPresenter.MissingScreen?] {
                for setup in [nil, .notInstalled, .installerOpened, .off, .noPicture] as [DisplayLinkSetup?] {
                    for duplicate in [nil, duplicateScreen] as [StatusPresenter.DuplicateScreen?] {
                        guard let banner = SystemBanner.make(status, now: now, timeZone: zone, missing: who, setup: setup, duplicate: duplicate)
                        else { continue }
                        clean(banner.title, "\(name) вопрос"); clean(banner.subtitle, "\(name) пояснение вопроса")
                        clean(banner.primary?.title, "\(name) кнопка вопроса"); clean(banner.secondary?.title, "\(name) ссылка вопроса")
                    }
                }
            }
        }
        for kind in PartialReason.Kind.allCases {
            for desktop in [nil, 2] {
                for autoRestore in [false, true] {
                    clean(MissingWindowsPresenter.reason(kind, desktop: desktop, autoRestore: autoRestore), "причина окна \(kind)")
                }
            }
        }
        clean(MissingWindowsPresenter.title([MissingWindow(id: "w", bundleID: "app", kind: .appNotRunning)]), "«Не вернула N окон»")
        clean(MissingWindowsPresenter.undo, "«Отменить» под списком")
        clean(MissingWindowsPresenter.appName(nil), "имя программы без имени")
        for names in [["Первая"], ["Первая", "Вторая"], ["Первая", "Вторая", "Третья"]] {
            let source = CarryOverSource(
                setID: MonitorFixtures.oldSetID, arrangements: names.map { ArrangementInfo(id: $0, name: $0) }, sharedScreens: 3)
            let prompt = CarryOverPrompt.make(source)
            for text in [prompt.title, prompt.subtitle, prompt.take.title, prompt.decline.title] { clean(text, "предложение взять профили") }
        }
        let remembered = ProfileRow.merge(display: MonitorFixtures.carriedSetProfiles(), windows: MonitorFixtures.carriedSetWindowProfiles())
        for row in RememberedMonitors.rows(remembered, now: now, timeZone: zone) { clean(row.title, "запомненные мониторы"); clean(row.detail, "запомненные мониторы") }
        for pane in Pane.allCases { clean(pane.title, "панель") }
        // Виды блока «Профили»: подсказки и озвучка карточек и капсул, меню «···», «Новый профиль», переключатель, подсказки под схемой.
        for item in MonitorFixtures.threeArrangements() {
            for (canApply, hint) in [(true, nil), (false, "Сначала выдайте доступ к окнам")] as [(Bool, String?)] {
                for applying in [nil, ArrangementApply(id: item.id, kind: .switching), ArrangementApply(id: item.id, kind: .remembering)] {
                    let look = ProfileLook.make(
                        item: item, canApply: canApply, hint: hint, applying: applying, activity: applying == nil ? nil : .applyingArrangement)
                    clean(look.help, "карточка профиля: подсказка"); clean(look.accessibilityLabel, "карточка профиля: озвучка")
                    clean(look.busyTitle, "карточка профиля: занята")
                }
            }
            clean(item.summary, "карточка профиля: строка")
            clean(ProfileMenu.question(item.name), "меню профиля: вопрос")
        }
        for text in [ProfileMenu.rememberIntoTitle, ProfileMenu.renameTitle, ProfileMenu.deleteTitle, NewProfileCard.caption,
                     AutoRestoreSwitch.title, AutoRestoreSwitch.subtitle, MissingWindowsPresenter.hide] {
            clean(text, "блок «Профили»")
        }
        for count in [1, 2, 5] {
            for preview in [false, true] { clean(DeskFooter.misplacedHint(count, preview: preview), "подсказка под схемой") }
        }
        for permission in PermissionState.allCases {
            let model = AppModel.showcase {
                $0.permission = permission
                $0.newMonitors(.duplicate)
            }
            clean(model.newProfileHint, "«Новый профиль» нельзя: \(permission)")
        }
        for field in RestoreTuning.Field.allCases { clean(field.title, "пауза"); clean(field.hint, "пояснение паузы") }
        for check in WriteCheck.allCases { clean(check.title, "проверка"); clean(check.hint, "пояснение проверки") }
        for kind in PartialReason.Kind.allCases { clean(kind.phrase, "причина") }
        clean(ActionMessages.text(for: .done(count: 4), subject: .layout).text, "итог «Запомнить только мониторы»")
        clean(ActionMessages.applyLayout(.done()).text, "итог «Вернуть только мониторы»")
        clean(ActionMessages.writeCheck(.done()).text, "итог проверки")
        clean(ActionMessages.remembered(layout: .done(count: 4), windows: nil, permission: .notGranted).text, "итог «Запомнить»")
        clean(ActionMessages.remembered(layout: .done(count: 4), windows: .done(count: 9), permission: .granted, profile: "Работа").text, "итог «Запомнить»")
        clean(ActionMessages.restored(layout: .done(count: 2), windows: nil, windowsSkipped: "нужен доступ").text, "итог «Вернуть»")
        for result in [ActionResult.done(count: 9), .nothingToDo, .refused("имя длиннее 40 знаков"), .failed("не удалось записать файл окон")] {
            clean(ActionMessages.profileCreated(result, name: "Третий").text, "итог «Новый профиль»")
            clean(ActionMessages.text(for: result, subject: .arrangement).text, "итог действия с профилем")
            clean(ActionMessages.text(for: result, subject: .profile).text, "итог «Забыть»")
        }
        clean(WindowCounts(seen: 9, known: 29, saved: 9).caption, "подпись про окна")
    }

    @Test("Профили прежних мониторов, карточки и второй вход: коротко, «профиль» (а не «расстановка» и не «раскладка»), без жаргона и скобок")
    func carryOverAndDuplicateTexts() {
        let three = ["Первая", "Вторая", "Третья"]
        let done = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        #expect(ActionMessages.carriedOver(names: ["Первая", "Вторая"]).text == "Перенесла профили «Первая» и «Вторая»")
        #expect(ActionMessages.carriedOver(names: ["Первая"]).text == "Перенесла профиль «Первая»")
        #expect(ActionMessages.carriedOver(names: three).text == "Перенесла 3 профиля")
        #expect(ActionMessages.carriedOver(names: [], count: 5).text == "Перенесла 5 профилей")
        #expect(ActionMessages.notCarriedOver(.refused("у этих мониторов уже есть свои профили")).text
            == "Не перенесла — у этих мониторов уже есть свои профили")
        #expect(ActionMessages.switched(done, name: "Вечер", autoRestore: true).text == "Включила профиль «Вечер»")
        #expect(ActionMessages.profileCreated(.done(count: 9), name: "Третий").text == "Создала профиль «Третий»")
        #expect(ActionMessages.profileCreated(.refused("имя длиннее 40 знаков"), name: "x").text == "Не создала профиль — имя длиннее 40 знаков")
        #expect(ActionMessages.remembered(layout: .done(count: 4), windows: .done(count: 9), permission: .granted, profile: "Работа").text
            == "Запомнила в «Работа»")
        #expect(ActionMessages.remembered(layout: .done(count: 4), windows: .done(count: 9), permission: .granted, profile: "Первый", created: true).text
            == "Создала профиль «Первый»")
        #expect(ActionMessages.remembered(layout: .done(count: 4), windows: .done(count: 9), permission: .granted).text == "Запомнила",
                "имени нет — коротко")
        #expect(ActionMessages.text(for: .failed("профиль не найден"), subject: .arrangement).text == "Не вышло с профилем: профиль не найден")
        #expect(ActionMessages.text(for: .done(), subject: .profile).text == "Забыла эти мониторы")
        #expect(ActionMessages.duplicateHidden(.done(count: 1)).text == "Спрятала второй вход")
        #expect(ActionMessages.duplicateHidden(.nothingToDo).text == "Второй вход уже спрятан")
        #expect(ActionMessages.duplicateDistinct(.done()).text == "Запомнила: это другой монитор")
        #expect(ActionMessages.duplicateShown(.done(count: 1)).text == "Показала второй вход")
        #expect(RussianText.profiles(1) == "1 профиль" && RussianText.profiles(3) == "3 профиля" && RussianText.profiles(5) == "5 профилей")
        #expect(RussianText.quotedNames(["А"]) == "«А»" && RussianText.quotedNames(three) == "«Первая», «Вторая» и «Третья»")
        #expect(ArrangementApply(id: "a", kind: .switching).title == "Включаю…", "владелец 09.11.2026: на карточке «Включаю…»")
        #expect(ArrangementApply(id: "a", kind: .reapplying).title == "Возвращаю…")
        #expect(ArrangementApply(id: "a", kind: .remembering).title == "Запоминаю…")
        #expect(Activity.applyingArrangement.title == "Включаю…")
        #expect(Activity.carryingOver.title == "Переношу…" && Activity.hidingDuplicate.title == "Прячу…" && Activity.showingDuplicate.title == "Показываю…")
        #expect(Pane.allCases.map(\.title) == ["Сейчас", "Настройки"], "правая панель — одни «Настройки»")

        let banned = ["раскладк", "расстановк", "экраны", "экранов", "экрана ", "панел", "слой", "слоя", "сеанс", "("]
        var texts = [
            ActionMessages.carriedOver(names: ["Первая"]).text,
            ActionMessages.notCarriedOver(.failed("мониторы изменились — повторите")).text,
            ActionMessages.switched(layout: .failed("macOS вернула своё"), windows: nil, windowsSkipped: nil, name: "Вторая", autoRestore: false).text,
            ActionMessages.switched(layout: .nothingToDo, windows: nil, windowsSkipped: "Сначала выдайте доступ к окнам", name: "Вторая", autoRestore: false).text,
            ActionMessages.duplicateHidden(.refused("мониторы ещё меняются — повторите через несколько секунд")).text,
            ActionMessages.duplicateShown(.failed("macOS не показала второй вход")).text,
            ActionMessages.duplicateDistinct(.failed("не удалось записать файл с положением мониторов")).text,
            ActionHints.duplicateFirst("TriFold-M"),
            StatusPresenter.carryOverQuestion(["Первая", "Вторая"]),
        ]
        for status in [RestoreStatus.idle, .settling, .noProfile, .incompleteSet(have: 3, want: 4), .failed(.displayApplyFailed(reason: "x")),
                       .failed(.storeCorrupt), .failed(.axUnresponsive), .failed(.displayLayer(reason: "x"))] {
            for context in [ActionContext(), ActionContext(setIsComplete: false), ActionContext(displayBusy: true), ActionContext(duplicateUndecided: true)] {
                if let hint = ActionHints.carryOver(status: status, context: context, duplicate: "TriFold-M") { texts.append(hint) }
            }
        }
        for text in texts {
            for word in banned where text.contains(word) { Issue.record("«\(text)» — «\(word)»") }
        }
    }

    @Test("Подсказки проверки мониторов: почему её не начать — своими словами для каждой причины")
    func writeCheckHints() {
        func hint(_ context: ActionContext, status: RestoreStatus = .idle, checking: Bool = false) -> String? {
            ActionHints.writeCheck(availability: ActionAvailability.make(status: status, context: context), context: context, isChecking: checking)
        }
        #expect(hint(ActionContext()) == nil, "проверка доступна — подсказки нет")
        #expect(hint(ActionContext(displayBusy: true), status: .settling) == "Мониторы ещё подключаются.")
        #expect(hint(ActionContext(hasLayoutProfile: false), status: .noProfile) == "Сначала нажмите «Запомнить».")
        #expect(hint(ActionContext(setIsComplete: false), status: .incompleteSet(have: 3, want: 4)) == "Подключены не все мониторы.")
        #expect(hint(ActionContext(), status: .failed(.displayLayer(reason: "x"))) == "Сейчас не начать: PANO не видит мониторы.")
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
        #expect(PermissionChecklist.rows(for: .notGranted, appName: "PANO (dev)")[0].detail.contains("включите PANO (dev) в списке"))
        #expect(PermissionChecklist.rows(for: .grantedToEarlierBuild, appName: "PANO (dev)")[0].detail.contains("снова включите PANO (dev) в списке"))
        #expect(PermissionChecklist.rows(for: .granted, appName: "PANO (dev)")[0].detail.isEmpty, "выдан — пояснять нечего: «выдан ✓»")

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
