import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Блок «Профили» (владелец 09.11.2026) — чистые функции без экрана: строка состояния выбранного профиля, системный вопрос наверху над
// блоком (одна за раз, не повторяет состояние профиля), «Не вернула N окон» по окну с причиной словами и «Запомненные мониторы» для
// «Настроек».
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Что с выбранным профилем: «Всё на месте» крупно, «Профиль «Работа»» подписью — без вопросов системы")
struct ProfileStatusLineTests {
    private let now = MonitorFixtures.referenceNow
    private let zone = MonitorFixtures.timeZone

    private func line(_ status: RestoreStatus, misplaced: Int = 0, returning: Bool = false) -> ProfileStatusLine {
        ProfileStatusLine.make(status: status, profile: "Работа", misplacedWindows: misplaced, returning: returning, now: now, timeZone: zone)
    }

    @Test("Всё на месте — зелёная; окна не на месте — оранжевая и «Вернуть» главная; спокойные состояния — одинаково, после возврата — ещё и когда")
    func calm() {
        for status in [RestoreStatus.idle, .paused] {
            let calm = line(status)
            #expect(calm.title == "Всё на месте" && calm.detail == "Профиль «Работа»" && calm.tone == .good && calm.main == nil, "\(status)")
        }
        let returned = line(.applied(at: MonitorFixtures.ago(120)))
        #expect(returned.title == "Всё на месте" && returned.tone == .good)
        #expect(returned.detail == "Профиль «Работа» · вернула \(RussianText.dayAndClock(MonitorFixtures.ago(120), now: now, timeZone: zone))")
        #expect(line(.applied(at: nil)).detail == "Профиль «Работа» · вернула только что")
        for status in [RestoreStatus.idle, .paused] {
            let moved = line(status, misplaced: 2)
            #expect(moved.title == "2 окна не на месте" && moved.detail == "Профиль «Работа»" && !moved.tellsReturn, "\(status)")
            #expect(moved.tone == .attention && moved.main == .restore, "\(status)")
        }
        let movedLater = line(.applied(at: MonitorFixtures.ago(120)), misplaced: 2)
        #expect(movedLater.title == "2 окна не на месте" && movedLater.main == .restore && movedLater.tellsReturn)
        #expect(movedLater.detail == returned.detail && movedLater.note == returned.note, "когда вернула — видно и тогда: рядом «Отменить»")
        #expect(line(.idle, misplaced: 1).title == "1 окно не на месте")
        #expect(line(.idle, misplaced: 5).title == "5 окон не на месте")
    }

    @Test("Возвращаю — синяя (и по нажатию, пока слой ещё молчит), со счётом, когда он есть; вернула не все — «Вернула 3 окна из 8», ни одного — «Окна не вернулись»; мониторы стоят не так")
    func work() {
        let counting = line(.restoring(done: 1, total: 9))
        #expect(counting.title == "Возвращаю окна · 1 из 9" && counting.tone == .progress && counting.main == nil)
        #expect(line(.restoring(done: 0, total: 9)).title == "Возвращаю на места…")
        let pressed = line(.idle, misplaced: 3, returning: true)
        #expect(pressed.title == "Возвращаю на места…" && pressed.tone == .progress && pressed.main == nil,
                "нажали «Вернуть» — «возвращаю», а не «3 окна не на месте»")
        let partly = line(.partial(placed: 3, total: 8, reasons: []))
        #expect(partly.title == "Вернула 3 окна из 8" && partly.tone == .attention && partly.main == .restore)
        #expect(line(.partial(placed: 0, total: 5, reasons: [])).title == "Окна не вернулись")
        let monitors = line(.layoutDiffers(changes: 2))
        #expect(monitors.title == "Мониторы стоят не так" && monitors.tone == .attention && monitors.main == .restore)
        let unwritten = line(.noProfile)
        #expect(unwritten.title == "Мониторы ещё не запомнены" && unwritten.main == .remember, "положение мониторов запишет «Запомнить»")
    }

    @Test("Вопросы системы (доступ, ожидание мониторов, сбои) стоят на том же месте вместо неё — сама она только называет профиль; «Вернуть» не главная")
    func systemStatesOnlyNameTheProfile() {
        let system: [RestoreStatus] = [
            .needsPermission(.notGranted), .needsPermission(.grantedToEarlierBuild), .settling, .assembling(have: 3, want: 4, since: now),
            .incompleteSet(have: 3, want: 4), .failed(.storeCorrupt), .failed(.axUnresponsive), .failed(.displayLayer(reason: "x")),
            .failed(.displayApplyFailed(reason: "x")), .failed(.windowLayer(reason: "x")),
        ]
        for status in system {
            let quiet = line(status, misplaced: 2)
            #expect(quiet.title == "Профиль «Работа»" && quiet.detail == nil && quiet.tone == .neutral && quiet.main == nil, "\(status)")
        }
    }

    @Test("Профилей нет — «Профилей пока нет» и что сделать, серая; синей кнопки нет: шаг — карточка «Новый профиль»")
    func noProfiles() {
        for (_, status) in MonitorFixtures.allStatuses(now: now) {
            switch status {
            case .restoring, .layoutDiffers: continue  // о самих мониторах: `monitorsWithoutProfiles`
            default: #expect(ProfileStatusLine.make(status: status, profile: nil, misplacedWindows: 2) == .noProfiles, "\(status)")
            }
        }
        #expect(ProfileStatusLine.noProfiles.title == "Профилей пока нет" && ProfileStatusLine.noProfiles.main == nil)
        #expect(ProfileStatusLine.noProfiles.detail?.contains(NewProfileCard.title) == true, "называет карточку теми же словами")
    }

    @Test("Положение мониторов запомнено и без профилей: стоят не так — «Вернуть», а не «Профилей пока нет» (он позвал бы запомнить неверное положение); возвращает — говорит об этом")
    func monitorsWithoutProfiles() {
        let differs = ProfileStatusLine.make(status: .layoutDiffers(changes: 2), profile: nil)
        #expect(differs.title == "Мониторы стоят не так" && differs.main == .restore && differs.detail == nil && differs.tone == .attention)
        for status in [RestoreStatus.idle, .settling, .layoutDiffers(changes: 2), .restoring(done: 0, total: 3)] {
            let moving = ProfileStatusLine.make(status: status, profile: nil, returning: true)
            #expect(moving.title == "Возвращаю на места…" && moving.detail == nil && moving.tone == .progress && moving.main == nil, "\(status)")
        }
        #expect(ProfileStatusLine.make(status: .restoring(done: 1, total: 3), profile: nil).title == "Возвращаю окна · 1 из 3")
    }
}

@Suite("Крупно наверху — одно: вопрос системы, предложение взять прежние профили или что с профилем; синяя кнопка тоже одна")
struct DeskHeadlineTests {
    private let now = MonitorFixtures.referenceNow
    private let zone = MonitorFixtures.timeZone

    private func headline(
        _ status: RestoreStatus, profile: String? = "Работа", misplaced: Int = 0, offer: CarryOverPrompt? = nil
    ) -> DeskHeadline {
        DeskHeadline.make(
            banner: SystemBanner.make(status, now: now, timeZone: zone), offer: offer,
            line: ProfileStatusLine.make(status: status, profile: profile, misplacedWindows: misplaced, now: now, timeZone: zone))
    }

    private var offer: CarryOverPrompt {
        CarryOverPrompt.make(CarryOverSource(
            setID: MonitorFixtures.oldSetID, arrangements: [ArrangementInfo(id: "a", name: "Первая")], sharedScreens: 3))
    }

    @Test("Старшинство: вопрос системы → мониторы стоят не так → прежние профили → что с профилем")
    func order() {
        let question = headline(.needsPermission(.notGranted), offer: offer)
        #expect(question.kind == .question && question.title == SystemBanner.make(.needsPermission(.notGranted), now: now, timeZone: zone)?.title)
        #expect(question.primary != nil, "ответ на вопрос — кнопкой")
        let monitors = headline(.layoutDiffers(changes: 1), profile: nil, offer: offer)
        #expect(monitors.kind == .profile && monitors.title == "Мониторы стоят не так" && monitors.main == .restore, "профили подождут")
        let carry = headline(.idle, profile: nil, misplaced: 2, offer: offer)
        #expect(carry.kind == .offer && carry.title == offer.title && carry.detail == offer.subtitle)
        #expect(carry.primary == offer.take && carry.secondary == offer.decline)
        let calm = headline(.idle)
        #expect(calm.kind == .profile && calm.title == "Всё на месте" && calm.primary == nil && calm.secondary == nil)
    }

    @Test("Синяя кнопка на странице одна: есть кнопка у вопроса — «Запомнить» и «Вернуть» обычные")
    func oneBlueButton() {
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            for misplaced in [0, 2] {
                for offer in [nil, offer] as [CarryOverPrompt?] {
                    for profile in ["Работа", nil] {
                        let shown = headline(status, profile: profile, misplaced: misplaced, offer: offer)
                        #expect(shown.primary == nil || shown.main == nil, "\(name): \(shown)")
                    }
                }
            }
        }
        #expect(headline(.idle, misplaced: 2).main == .restore, "окна не на месте — главная «Вернуть»")
        #expect(headline(.idle).main == nil, "всё на месте — ни одной")
    }
}

@Suite("Полоса системного вопроса: одна за раз, только когда что-то нужно от человека или мониторов, своими кнопками")
struct SystemBannerTests {
    private let now = MonitorFixtures.referenceNow
    private let zone = MonitorFixtures.timeZone
    private let duplicate = StatusPresenter.DuplicateScreen(name: "TriFold-M", slot: MonitorFixtures.middleDuplicate)

    private func banner(
        _ status: RestoreStatus, missing: StatusPresenter.MissingScreen? = nil, setup: DisplayLinkSetup? = nil,
        duplicate: StatusPresenter.DuplicateScreen? = nil, appName: String = "PANO"
    ) -> SystemBanner? {
        SystemBanner.make(status, now: now, timeZone: zone, missing: missing, setup: setup, duplicate: duplicate, appName: appName)
    }

    @Test("Состояние профиля — не вопрос: всё на месте, возвращаю, вернула не всё, мониторы стоят не так, не запомнено — вопроса нет")
    func profileStatesHaveNoBanner() {
        for status in [RestoreStatus.idle, .paused, .applied(at: now), .restoring(done: 1, total: 3), .partial(placed: 3, total: 8, reasons: []),
                       .layoutDiffers(changes: 2), .noProfile] {
            #expect(banner(status) == nil, "\(status)")
        }
    }

    @Test("Нужен доступ — оранжевая с «Выдать доступ…» (системный запрос); выдан прежней сборке — «Открыть настройки» и что там сделать, по имени программы")
    func permission() throws {
        let plain = try #require(banner(.needsPermission(.notGranted)))
        #expect(plain == SystemBanner(
            title: "Нужен доступ к окнам", subtitle: "Без него окна не вернуть", symbol: "accessibility", tone: .attention,
            primary: StatusCallToAction(title: "Выдать доступ…", command: .requestPermission)))
        let earlier = try #require(banner(.needsPermission(.grantedToEarlierBuild), appName: "PANO (dev)"))
        #expect(earlier.title == "Включите доступ заново" && earlier.tone == .attention)
        #expect(earlier.subtitle == "macOS сбросила его после обновления: выключите и снова включите PANO (dev) в списке")
        #expect(earlier.primary == StatusCallToAction(title: "Открыть настройки", command: .openAccessibilitySettings))
    }

    @Test("Ожидание — нейтральная: «Мониторы подключаются…» без кнопки, «Ждём TriFold-R · 7 с»; выключен DisplayLink Manager — оранжевая с «Запустить DisplayLink Manager»")
    func waiting() throws {
        let settling = try #require(banner(.settling))
        #expect(settling.title == "Мониторы подключаются…" && settling.tone == .neutral && settling.primary == nil)
        let late = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        let waiting = try #require(banner(.assembling(have: 3, want: 4, since: now.addingTimeInterval(-7)), missing: late))
        #expect(waiting.title == "Ждём TriFold-R · 7 с" && waiting.subtitle == "Он через DisplayLink — появляется позже")
        #expect(waiting.tone == .neutral && waiting.primary == nil)
        let off = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true)
        let stopped = try #require(banner(.assembling(have: 3, want: 4, since: now), missing: off))
        #expect(stopped.tone == .attention && stopped.primary?.command == .startDisplayLink)
    }

    @Test("Неполный набор: что делать — подключить или завести новый профиль (не «Запомнить»: у этих мониторов профилей нет); кнопка — только «Запустить DisplayLink Manager»")
    func incompleteSet() throws {
        let missing = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: false, displayLinkOff: false)
        let shown = try #require(banner(.incompleteSet(have: 3, want: 4), missing: missing))
        #expect(shown.title == "Подключено 3 из 4 мониторов" && shown.tone == .attention)
        #expect(shown.subtitle == "Подключите TriFold-R или создайте новый профиль" && shown.primary == nil)
        #expect(banner(.incompleteSet(have: 1, want: 4))?.subtitle == "Подключите недостающие мониторы или создайте новый профиль")
        let viaDisplayLink = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: false)
        #expect(banner(.incompleteSet(have: 3, want: 4), missing: viaDisplayLink)?.subtitle == "Проверьте провод TriFold-R или создайте новый профиль")
        let off = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true)
        let stopped = try #require(banner(.incompleteSet(have: 3, want: 4), missing: off))
        #expect(stopped.subtitle == "Выключен DisplayLink Manager — без него TriFold-R не появится")
        #expect(stopped.primary == StatusCallToAction(title: "Запустить DisplayLink Manager", command: .startDisplayLink))
        // В строке состояния (панель из строки меню) — по-прежнему «Запомнить»: там эта кнопка есть.
        #expect(StatusPresenter.present(.incompleteSet(have: 3, want: 4), now: now, missing: missing).subtitle == "Подключите TriFold-R или нажмите «Запомнить»")
    }

    @Test("Сбои — красная, с действием, которое помогает: файл повреждён — «Запомнить заново», мониторы не встали — «Повторить», не видно — «Перезапустить PANO», окна молчат — «Проверить доступ»")
    func failures() throws {
        let corrupt = try #require(banner(.failed(.storeCorrupt)))
        #expect(corrupt.title == "Файл с мониторами повреждён" && corrupt.subtitle == "Запомненное положение мониторов потерялось")
        #expect(corrupt.primary == StatusCallToAction(title: "Запомнить заново", command: .remember))
        #expect(banner(.failed(.displayApplyFailed(reason: "macOS вернула своё")))?.primary?.command == .restore)
        #expect(banner(.failed(.displayLayer(reason: "x")))?.primary?.command == .relaunch)
        #expect(banner(.failed(.windowLayer(reason: "x")))?.primary?.command == .relaunch)
        #expect(banner(.failed(.axUnresponsive))?.primary == StatusCallToAction(title: "Проверить доступ", command: .recheckPermission))
        for failure in [RestoreFailure.storeCorrupt, .axUnresponsive, .displayLayer(reason: "x"), .displayApplyFailed(reason: "x"), .windowLayer(reason: "x")] {
            #expect(banner(.failed(failure))?.tone == .bad, "\(failure)")
        }
    }

    @Test("Вопросы мониторов поверх спокойного: настройка DisplayLink, «не узнан» (без кнопки — помогает кабель), «подключён дважды» со «Спрятать» и тихим «Это другой монитор»")
    func monitorQuestions() throws {
        let setup = try #require(banner(.idle, setup: .notInstalled))
        #expect(setup.title == "Нужен DisplayLink Manager" && setup.primary?.command == .installDisplayLink && setup.tone == .attention)
        let unrecognized = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false, unrecognized: true)
        let notKnown = try #require(banner(.incompleteSet(have: 3, want: 4), missing: unrecognized))
        #expect(notKnown.title == "TriFold-M не узнан" && notKnown.subtitle == "Выньте и снова вставьте его кабель" && notKnown.primary == nil)
        let twice = try #require(banner(.noProfile, duplicate: duplicate))
        #expect(twice.title == "TriFold-M подключён дважды" && twice.tone == .attention)
        #expect(twice.primary == StatusCallToAction(title: "Спрятать", command: .hideDuplicate(MonitorFixtures.middleDuplicate)))
        #expect(twice.secondary == StatusCallToAction(title: "Это другой монитор", command: .notDuplicate(MonitorFixtures.middleDuplicate)))
    }

    @Test("Одна за раз, по старшинству строки состояния: настройка DisplayLink > «не узнан» > второй вход > нужен доступ; пока мониторы подключаются — ожидание")
    func priority() {
        let unrecognized = StatusPresenter.MissingScreen(name: "TriFold-M", viaDisplayLink: false, displayLinkOff: false, unrecognized: true)
        #expect(banner(.needsPermission(.notGranted), setup: .notInstalled, duplicate: duplicate)?.title == "Нужен DisplayLink Manager")
        #expect(banner(.incompleteSet(have: 3, want: 4), missing: unrecognized, duplicate: duplicate)?.title == "TriFold-M не узнан")
        #expect(banner(.needsPermission(.notGranted), duplicate: duplicate)?.title == "TriFold-M подключён дважды",
                "пока не решено про второй вход, мониторы не запомнить — сначала он")
        #expect(banner(.settling, duplicate: duplicate)?.title == "Мониторы подключаются…", "мониторы в движении — второй вход ещё не главное")
        for (name, status) in MonitorFixtures.allStatuses(now: now) {
            guard let shown = banner(status, duplicate: duplicate) else { continue }
            let line = StatusPresenter.present(status, now: now, timeZone: zone, duplicate: duplicate)
            #expect(shown.title == line.title, "\(name): вопрос — о том же, о чём строка состояния")
        }
    }
}

@Suite("«Не вернула N окон»: по программе, причина словами и что дальше — по «Возвращать после сна»")
struct MissingWindowsPresenterTests {
    private typealias A = MonitorFixtures.Apps

    private let missing = [
        MissingWindow(id: "1", bundleID: A.telegram, kind: .appNotRunning),
        MissingWindow(id: "2", bundleID: A.telegram, kind: .appNotRunning),
        MissingWindow(id: "3", bundleID: A.zalo, kind: .appNotRunning),
        MissingWindow(id: "4", bundleID: A.safari, kind: .otherSpace, desktop: 2),
        MissingWindow(id: "5", bundleID: A.figma, kind: .otherSpace, desktop: 3),
        MissingWindow(id: "6", bundleID: A.mail, kind: .windowNotFound),
    ]

    @Test("Заголовок — сколько окон: «Не вернула 6 окон»; пусто — заголовка нет")
    func title() {
        #expect(MissingWindowsPresenter.title(missing) == "Не вернула 6 окон")
        #expect(MissingWindowsPresenter.title(Array(missing.prefix(1))) == "Не вернула 1 окно")
        #expect(MissingWindowsPresenter.title(Array(missing.prefix(2))) == "Не вернула 2 окна")
        #expect(MissingWindowsPresenter.title([]) == nil)
    }

    @Test("Строки по порядку: окна одной программы с одной причиной — одной строкой с числом; разные столы — разными строками")
    func rows() {
        let rows = MissingWindowsPresenter.rows(missing, autoRestore: true)
        #expect(rows.map(\.bundleID) == [A.telegram, A.zalo, A.safari, A.figma, A.mail])
        #expect(rows.map(\.windows) == [2, 1, 1, 1, 1] && rows.map(\.count) == ["2 окна", nil, nil, nil, nil])
        #expect(rows.map(\.id) == ["1", "3", "4", "5", "6"], "номер строки — первого окна")
        #expect(rows.map(\.reason) == [
            "программа закрыта — вернётся, когда откроете",
            "программа закрыта — вернётся, когда откроете",
            "окно на рабочем столе 2: встанет само, когда перейдёте туда",
            "окно на рабочем столе 3: встанет само, когда перейдёте туда",
            "окна нет: его закрыли",
        ])
    }

    @Test("Причины словами; «Возвращать после сна» выключено — само не встанет: «нажмите «Вернуть»»")
    func reasons() {
        func reason(_ kind: PartialReason.Kind, _ desktop: Int? = nil, auto: Bool = true) -> String {
            MissingWindowsPresenter.reason(kind, desktop: desktop, autoRestore: auto)
        }
        #expect(reason(.appNotRunning, auto: false) == "программа закрыта — откройте её и нажмите «Вернуть»")
        #expect(reason(.otherSpace, 2, auto: false) == "окно на рабочем столе 2: перейдите туда и нажмите «Вернуть»")
        #expect(reason(.otherSpace) == "окно на другом рабочем столе: встанет само, когда перейдёте туда")
        #expect(reason(.displayMissing) == "его монитор не подключён")
        #expect(reason(.minimizedOrFullscreen) == "свёрнуто или во весь экран — не трогаю")
        #expect(reason(.appNotResponding) == "программа не отвечает")
        #expect(reason(.couldNotMove) == "не получилось сдвинуть")
        for kind in PartialReason.Kind.allCases {
            #expect(reason(kind).first?.isLowercase == true, "\(kind): со строчной — идёт после имени программы")
        }
    }

    @Test("Имя программы — из системы; не нашлось — «Программа» (сам идентификатор не показываем); под списком — «Отменить» и «Скрыть»")
    func appNameAndLinks() {
        #expect(MissingWindowsPresenter.appName("Telegram") == "Telegram")
        #expect(MissingWindowsPresenter.appName(nil) == "Программа" && MissingWindowsPresenter.appName("  ") == "Программа")
        #expect(MissingWindowsPresenter.undo == "Отменить — поставить окна, как было до «Вернуть»")
        #expect(MissingWindowsPresenter.hide == "Скрыть")
    }
}

@Suite("«Запомненные мониторы»: понятное имя, отличие, подключены ли, сколько профилей; «Забыть» — только у неподключённых")
struct RememberedMonitorsTests {
    private typealias F = MonitorFixtures
    private let now = MonitorFixtures.referenceNow
    private let zone = MonitorFixtures.timeZone

    @Test("Имена мониторов слева направо по запомненному месту, экран ноутбука последним: «TriFold-L, TriFold-M, TriFold-R и экран ноутбука»")
    func title() {
        #expect(RememberedMonitors.title(F.savedScreens()) == "TriFold-L, TriFold-M, TriFold-R и экран ноутбука")
        #expect(RememberedMonitors.title([F.savedScreens()[0]]) == "Экран ноутбука")
        #expect(RememberedMonitors.title(Array(F.savedScreens().prefix(2))) == "TriFold-L и экран ноутбука")
        var swapped = F.savedScreens()
        swapped[1].frame?.origin.x = 8  // левая стоит правее средней
        #expect(RememberedMonitors.title(swapped) == "TriFold-M, TriFold-L, TriFold-R и экран ноутбука", "по месту, а не по имени")
        let unplaced = F.savedScreens().map { screen -> DisplayProfileSummary.Screen in
            var copy = screen
            copy.frame = nil
            return copy
        }
        #expect(RememberedMonitors.title(unplaced) == "TriFold-L, TriFold-M, TriFold-R и экран ноутбука", "места нет — как пришли, ноутбук последним")
    }

    @Test("Разрешения внешних слева направо: одинаковые — «3 × 2560×1440», разные — по одному; у одного ноутбука — его")
    func resolutions() {
        #expect(RememberedMonitors.resolutions(F.newTripleScreens()) == "3 × 2560×1440")
        #expect(RememberedMonitors.resolutions(F.savedScreens()) == "2048×1280, 2048×1280, 2560×1600")
        #expect(RememberedMonitors.resolutions([F.savedScreens()[0]]) == "2056×1329")
        #expect(RememberedMonitors.resolutions([.init(slot: F.left, name: "TriFold-L")]) == nil, "размер неизвестен — не выдумываем")
    }

    @Test("Новый и прежний тройной с теми же именами: отличие — разрешения; подключённый — «подключены сейчас», прежний — «запомнены 25.10», число профилей; «Забыть» только у неподключённых")
    func rows() throws {
        let profiles = ProfileRow.merge(display: F.carriedSetProfiles(), windows: F.carriedSetWindowProfiles())
        let rows = RememberedMonitors.rows(profiles, now: now, timeZone: zone)
        try #require(rows.count == 3)
        #expect(rows[0] == RememberedMonitorsRow(
            id: F.newSetID, title: "TriFold-L, TriFold-M, TriFold-R и экран ноутбука", detail: "3 × 2560×1440 · подключены сейчас · 2 профиля",
            isConnected: true))
        #expect(!rows[0].canForget, "подключённые не забываем")
        let old = try #require(rows.first { $0.id == F.oldSetID })
        #expect(old.title == rows[0].title)
        #expect(old.detail == "2048×1280, 2048×1280, 2560×1600 · запомнены сегодня · 2 профиля", "\(old.detail)")
        #expect(old.canForget)
        let laptop = try #require(rows.first { $0.id == "c4417e6d9a03" })
        #expect(laptop.title == "Экран ноутбука" && laptop.detail == "запомнен 17.10 · без профилей", "имя одно — без разрешений: \(laptop.detail)")
    }

    @Test("Модель отдаёт строки по своим наборам — те же, что у чистой функции")
    @MainActor
    func model() {
        let model = AppModel.showcase { _ in }
        #expect(model.rememberedMonitors == RememberedMonitors.rows(model.profiles, now: model.now, timeZone: model.timeZone))
        #expect(model.rememberedMonitors.first?.detail == "подключены сейчас · 2 профиля", "одинаковых имён нет — разрешения не нужны")
    }
}

@Suite("Предложение «Взять профили прежних мониторов»: что осталось, вопрос и две кнопки — «Взять» и «Не нужно»")
struct CarryOverPromptTests {
    private typealias F = MonitorFixtures

    private func source(_ names: [String]) -> CarryOverSource {
        CarryOverSource(
            setID: F.oldSetID,
            arrangements: names.enumerated().map { ArrangementInfo(id: "a\($0.offset)", name: $0.element, isActive: $0.offset == 0) },
            sharedScreens: 3)
    }

    @Test("Крупно — вопрос; под ним чьи профили: два — оба по имени, один — по имени, три и больше — числом; кнопки — «Взять» и «Не нужно» с набором-источником")
    func wording() {
        let two = CarryOverPrompt.make(source(["Первая", "Вторая"]))
        #expect(two.title == "Взять прежние профили?")
        #expect(two.subtitle == "«Первая» и «Вторая» остались от прежних мониторов — окна встанут на те же места")
        #expect(two.take == StatusCallToAction(title: "Взять", command: .carryOverArrangements(from: F.oldSetID)))
        #expect(two.decline == StatusCallToAction(title: "Не нужно", command: .declineCarryOver(F.oldSetID)))
        let one = CarryOverPrompt.make(source(["Работа"]))
        #expect(one.title == "Взять прежний профиль?")
        #expect(one.subtitle == "«Работа» остался от прежних мониторов — окна встанут на те же места")
        #expect(CarryOverPrompt.make(source(["А", "Б", "В"])).subtitle == "3 профиля остались от прежних мониторов — окна встанут на те же места")
        #expect(CarryOverPrompt.make(source(["А", "Б", "В", "Г", "Д"])).subtitle.hasPrefix("5 профилей осталось от"))
    }

    @Test("Модель: предложение — пока есть что брать; про второй вход не решено или уже решено — предложения нет")
    @MainActor
    func model() {
        let carry = AppModel.showcase { $0.newMonitors(.carry) }
        #expect(carry.carryOverPrompt?.title == "Взять прежние профили?")
        #expect(AppModel.showcase { $0.newMonitors(.duplicate) }.carryOverPrompt == nil)
        #expect(AppModel.showcase { $0.newMonitors(.carried) }.carryOverPrompt == nil, "взяли — предлагать нечего")
        #expect(AppModel.showcase { _ in }.carryOverPrompt == nil, "у этих мониторов свои профили")
    }
}
