import AppKit
import Foundation
import MonitorCore
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Модель блока «Профили» (владелец 09.11.2026) на подставных службах: «Новый профиль» (имя по умолчанию — мужского рода), «Запомнить
// сюда» (выбрать без движения окон и запомнить), список «Не вернула N окон» после «Вернуть» (всплывающим сообщением итог не повторяется),
// «куда встанут окна», пока мышь над «Вернуть», строка профиля и вопрос наверху, имена программ из системы.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Блок «Профили»: модель на подставных службах", .serialized, .timeLimit(.hangGuard))
struct ProfilesBlockTests {
    private typealias F = MonitorFixtures

    private func selects(_ rig: ModelRig) -> [FakeWindowControl.Call] {
        rig.windows.calls.filter { if case .selectArrangement = $0 { true } else { false } }
    }

    private func restores(_ rig: ModelRig, dryRun: Bool = false) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: dryRun) }.count
    }

    /// Профили набора — «Первый» и «Второй» (имена по умолчанию), выбран «Первый».
    private func defaultNamedRig() -> ModelRig {
        let rig = ModelRig()
        var infos = F.windowProfiles()
        infos[0].arrangements = [
            ArrangementInfo(id: "p1", name: "Первый", windows: F.workWindows(prefix: "p1"), desktops: 4, isActive: true),
            ArrangementInfo(id: "p2", name: "Второй", windows: F.editWindows(prefix: "p2"), desktops: 2),
        ]
        rig.windows.infoList = infos
        return rig
    }

    // MARK: Новый профиль

    @Test("«Новый профиль» с пустым именем при «Первом» и «Втором» — «Третий»: мониторы, затем окна; он выбран; итог — «Создала профиль «Третий»»")
    func createWithEmptyName() async {
        let rig = defaultNamedRig()
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.createProfile(name: "   "))
        #expect(rig.displays.calls.contains(.saveCurrentLayout), "положение мониторов общее у профилей — запоминается тоже")
        #expect(rig.windows.calls.contains(.saveNewArrangement("Третий")), "\(rig.windows.calls)")
        #expect(rig.model.arrangements.map(\.name) == ["Первый", "Второй", "Третий"] && rig.model.activeArrangement?.name == "Третий")
        #expect(rig.model.banner?.text == "Создала профиль «Третий»", "\(rig.model.banner as Any)")
        #expect(rig.model.activeArrangement?.windowCount == 9, "у нового профиля — окна для картинки карточки")
    }

    @Test("«Новый профиль» с именем: пробелы по краям срезаны; имя как у другого (без учёта регистра) или длиннее 40 знаков — отказ словами, ничего не запомнено")
    func createWithName() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        #expect(rig.model.newProfileNameProblem("  ") == nil, "пустое — годится: имя будет по порядку")
        #expect(rig.model.newProfileNameProblem("работа") == "«работа» уже есть — нужно другое имя")
        #expect(rig.model.newProfileNameProblem(String(repeating: "я", count: 41)) == "Имя — не длиннее 40 знаков")
        await rig.model.run(.createProfile(name: "работа"))
        #expect(rig.model.banner?.text == "«работа» уже есть — нужно другое имя")
        await rig.model.run(.createProfile(name: String(repeating: "я", count: 41)))
        #expect(!rig.displays.calls.contains(.saveCurrentLayout) && !rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } })
        await rig.model.run(.createProfile(name: "  Вечер "))
        #expect(rig.windows.calls.contains(.saveNewArrangement("Вечер")))
        #expect(rig.model.activeArrangement?.name == "Вечер" && rig.model.banner?.text == "Создала профиль «Вечер»")
    }

    @Test("Без доступа к окнам «Новый профиль» и «Запомнить сюда» не идут: профиль был бы пустым")
    func createNeedsPermission() async {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        defer { rig.model.stop() }
        #expect(!rig.model.canSaveNewArrangement)
        await rig.model.run(.createProfile(name: ""))
        await rig.model.run(.rememberInto("arr-edit"))
        #expect(!rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.windows.calls.isEmpty, "\(rig.windows.calls)")
    }

    // MARK: Запомнить сюда

    @Test("«Запомнить сюда» у другого профиля: выбрать его БЕЗ движения окон, затем «Запомнить» — мониторы и окна в него; на карточке — «Запоминаю…»")
    func rememberIntoSelectsWithoutMoving() async throws {
        let rig = ModelRig()
        let gate = Gate()
        rig.displays.saveGate = gate
        await rig.start()
        defer { rig.model.stop() }
        rig.model.perform(.rememberInto("arr-edit"))
        #expect(await eventually { rig.displays.calls.contains(.saveCurrentLayout) })
        #expect(rig.model.activity == .remembering)
        #expect(rig.model.applyingArrangement == ArrangementApply(id: "arr-edit", kind: .remembering))
        #expect(rig.model.applyingArrangement?.title == "Запоминаю…")
        #expect(selects(rig) == [.selectArrangement("arr-edit")], "выбран до записи")
        await gate.open()
        await rig.model.waitForActions()
        #expect(restores(rig) == 0 && !rig.displays.calls.contains(.applyNow), "окна и мониторы не двигались")
        let order = rig.windows.calls.compactMap { call -> String? in
            switch call {
            case .selectArrangement: "select"
            case .saveWindows(pinned: true): "save"
            default: nil
            }
        }
        #expect(order == ["select", "save"], "сначала выбор, потом окна — в выбранный")
        #expect(rig.model.activeArrangement?.id == "arr-edit")
        #expect(rig.model.banner?.text == "Запомнила в «Монтаж»", "\(rig.model.banner as Any)")
        #expect(rig.model.applyingArrangement == nil && rig.model.activity == nil)
    }

    @Test("«Запомнить сюда» у выбранного — просто «Запомнить» (выбирать нечего); выбор не записался — ничего не запоминается, итог словами")
    func rememberIntoEdgeCases() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.rememberInto("arr-work"))
        #expect(selects(rig).isEmpty && rig.windows.calls.contains(.saveWindows(pinned: true)))
        #expect(rig.model.banner?.text == "Запомнила в «Работа»")

        let failing = ModelRig()
        failing.windows.arrangementResult = .failed("не удалось записать файл окон — ничего не изменилось")
        await failing.start()
        defer { failing.model.stop() }
        await failing.model.run(.rememberInto("arr-edit"))
        #expect(!failing.displays.calls.contains(.saveCurrentLayout) && !failing.windows.calls.contains(.saveWindows(pinned: true)))
        #expect(failing.model.banner?.text == "Не вышло с профилем: не удалось записать файл окон — ничего не изменилось")
        await failing.model.run(.rememberInto("нет-такого"))
        #expect(selects(failing).count == 1, "чужой номер ничего не начинает")
    }

    @Test("Переименование и удаление начинаются с карточки по номеру профиля — без открытия панели")
    func renameAndDeleteFromACard() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.beginRename("arr-edit")
        #expect(rig.model.renamingArrangement == "arr-edit" && rig.model.arrangementDraft == "Монтаж" && rig.model.selectedPane == .now)
        rig.model.arrangementDraft = "Видео"
        rig.model.commitRename()
        await rig.model.waitForActions()
        #expect(rig.windows.calls.contains(.renameArrangement("arr-edit", "Видео")) && rig.model.renamingArrangement == nil)
        rig.model.requestArrangementDeletion("arr-edit")
        #expect(rig.model.pendingArrangementDeletion == "arr-edit" && rig.model.selectedPane == .now)
        await rig.time.advance(1)
        await rig.model.confirmArrangementDeletion()
        #expect(rig.windows.calls.contains(.deleteArrangement("arr-edit")))
        #expect(rig.model.banner?.text == "Удалила профиль «Видео»", "\(rig.model.banner as Any)")
    }

    // MARK: «Не вернула N окон»

    private let missing = [
        MissingWindow(id: "1", bundleID: F.Apps.telegram, kind: .appNotRunning),
        MissingWindow(id: "2", bundleID: F.Apps.safari, kind: .otherSpace, desktop: 2),
    ]

    @Test("«Вернуть» вернул не все: список окон — у модели, всплывающим сообщением итог не повторяется (а в строке меню он есть); всё вернулось — коротко «Вернула на места»")
    func restoreKeepsTheMissingList() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.windows.restoreReport = WindowRestoreReport(
            dryRun: false, planned: 4, moved: 2, reasons: [PartialReason(.appNotRunning, 1), PartialReason(.otherSpace, 1)], missing: missing)
        await rig.model.run(.restore)
        #expect(rig.model.lastMissing == missing)
        #expect(rig.model.banner == nil, "итог — списком под профилями, не сообщением внизу")
        #expect(rig.model.lastAction?.text.hasPrefix("Вернула не всё") == true, "строка «Последнее действие» в меню — есть: \(rig.model.lastAction as Any)")

        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        await rig.model.run(.restore)
        #expect(rig.model.lastMissing.isEmpty, "следующий возврат заменяет список")
        #expect(rig.model.banner?.text == "Вернула на места")
    }

    @Test("Список снимается: «Отменить», «Запомнить», «Скрыть», мониторы поменялись; сухой прогон («куда встанут окна») его не трогает")
    func missingListIsDropped() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        func restoreWithMissing() async {
            rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 4, moved: 2, reasons: [PartialReason(.appNotRunning, 2)], missing: missing)
            await rig.model.run(.restore)
            #expect(rig.model.lastMissing == missing)
        }
        await restoreWithMissing()
        rig.windows.dryRunReport = WindowRestoreReport(dryRun: true, planned: 2, moved: 0, missing: missing.reversed())
        await rig.model.run(.previewChanges)
        #expect(rig.model.lastMissing == missing, "сухой прогон — не возврат")
        rig.windows.emit(WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: F.oldSetID))
        #expect(await eventually { rig.model.availability.undo })
        await rig.model.run(.undo)
        #expect(rig.model.lastMissing.isEmpty, "«Отменить»: окна, как были до «Вернуть»")

        await restoreWithMissing()
        await rig.model.run(.remember)
        #expect(rig.model.lastMissing.isEmpty, "«Запомнить»: запомнено, как стоит, — список про прежнее")

        await restoreWithMissing()
        rig.model.dismissLastMissing()
        #expect(rig.model.lastMissing.isEmpty, "«Скрыть»")

        await restoreWithMissing()
        rig.displays.emit(DisplayLayerState(status: .settling(since: F.referenceNow), hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.lastMissing.isEmpty }, "мониторы меняются (сон, переподключение) — итог про другое")
    }

    @Test("Нажатие на карточку другого профиля: вернулись не все — список и без сообщения; окна набора сменились — список снят")
    func cardKeepsTheMissingList() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 2, reasons: [PartialReason(.appNotRunning, 1)], missing: [missing[0]])
        await rig.model.run(.applyArrangement("arr-edit"))
        #expect(rig.model.lastMissing == [missing[0]] && rig.model.banner == nil)
        #expect(rig.model.lastAction?.text == "Включила профиль «Монтаж»: вернула 2 окна из 3", "\(rig.model.lastAction as Any)")
        var infos = F.windowProfiles()
        infos[0].isCurrent = false
        infos[1].isCurrent = true
        rig.windows.infoList = infos
        rig.windows.emit(WindowLayerState(status: .idle, counts: .zero, hasProfile: true, canUndo: false, confirmedSetID: infos[1].setID))
        #expect(await eventually { rig.model.lastMissing.isEmpty }, "набор сменился — итог про прежние мониторы")
    }

    @Test("Новые мониторы: имя нового профиля ещё набирают, а PANO впервые записала окна набора сама — поле и набранное на месте; набор сменился — закрыто")
    func firstRecordKeepsTheNewName() async {
        let fresh = WindowLayerState(status: .idle, counts: .zero, hasProfile: false, canUndo: false, confirmedSetID: "f00d")
        let rig = ModelRig(windows: fresh)
        rig.windows.infoList = []
        await rig.start()
        defer { rig.model.stop() }
        rig.model.beginNewProfile()
        #expect(rig.model.newProfileOpen, "\(rig.model.newProfileHint as Any)")
        rig.model.newProfileDraft = "Видео"

        rig.windows.infoList = [WindowProfileInfo(setID: "f00d", lastGoodCount: 7, isCurrent: true)]
        rig.windows.emit(fresh)
        #expect(await eventually { rig.model.currentWindows != nil })
        await rig.model.reloadProfiles()
        #expect(rig.model.newProfileOpen && rig.model.newProfileDraft == "Видео")

        rig.windows.emit(WindowLayerState(status: .idle, counts: .zero, hasProfile: true, canUndo: false, confirmedSetID: F.oldSetID))
        #expect(await eventually { !rig.model.newProfileOpen && rig.model.newProfileDraft.isEmpty })
    }

    // MARK: Куда встанут окна — мышь над «Вернуть»

    @Test("Мышь над «Вернуть»: через 0,3 с — сухой прогон и разница мониторов, макет показывает, куда встанут окна; мышь ушла — убрано")
    func hoverShowsThenHides() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.beginReturnPreview()
        #expect(await eventually { rig.time.clock.sleeperCount >= 1 })
        #expect(restores(rig, dryRun: true) == 0, "сразу — ничего: пролёт мимо кнопки окна не опрашивает")
        await rig.time.advance(milliseconds: 300)
        #expect(await eventually { rig.model.preview != nil })
        #expect(restores(rig, dryRun: true) == 1 && rig.displays.calls.contains(.previewDiff))
        #expect(rig.model.preview?.windows?.dryRun == true && rig.model.activity == nil, "кнопки при этом не гаснут")
        rig.model.beginReturnPreview()
        #expect(restores(rig, dryRun: true) == 1, "уже показано — второй прогон не нужен")
        rig.model.endReturnPreview()
        #expect(rig.model.preview == nil)
        #expect(restores(rig, dryRun: false) == 0, "ничего не двигалось")
    }

    @Test("Мышь ушла раньше паузы — прогона нет вовсе; пока идёт действие или мониторы меняются — наведение ничего не делает")
    func hoverLeftEarlyOrBusy() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        rig.model.beginReturnPreview()
        #expect(await eventually { rig.time.clock.sleeperCount >= 1 })
        rig.model.endReturnPreview()
        await rig.time.advance(milliseconds: 400)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(restores(rig, dryRun: true) == 0 && rig.model.preview == nil)

        let gate = Gate()
        rig.displays.applyGate = gate
        rig.displays.emit(DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        #expect(await eventually { rig.model.displayState.status == .differs(changes: 2) })
        rig.model.perform(.restore)
        #expect(await eventually { rig.model.activity == .restoringAll })
        rig.model.beginReturnPreview()
        await rig.time.advance(milliseconds: 400)
        #expect(restores(rig, dryRun: true) == 0, "идёт «Вернуть» — наведение ничего не начинает")
        await gate.open()
        await rig.model.waitForActions()

        let moving = ModelRig(display: DisplayLayerState(status: .settling(since: F.referenceNow), hasProfile: true, setIsComplete: true))
        await moving.start()
        defer { moving.model.stop() }
        moving.model.beginReturnPreview()
        await moving.time.advance(milliseconds: 400)
        #expect(moving.windows.calls.isEmpty && moving.model.preview == nil, "мониторы меняются — сравнивать не с чем")
    }

    @Test("«Что изменится», открытое кнопкой, наведение не трогает и уход мыши не закрывает")
    func explicitPreviewSurvivesHover() async {
        let rig = ModelRig()
        await rig.start()
        defer { rig.model.stop() }
        await rig.model.run(.previewChanges)
        let shown = rig.model.preview
        #expect(shown != nil && restores(rig, dryRun: true) == 1)
        rig.model.beginReturnPreview()
        rig.model.endReturnPreview()
        #expect(rig.model.preview == shown && restores(rig, dryRun: true) == 1)
    }

    @Test("Нажали «Вернуть», пока сухой прогон наведения ещё идёт у слоя: «Вернуть» его дожидается и идёт следом — не «возврат уже идёт»")
    func restoreWaitsForTheHoverRun() async {
        let rig = ModelRig()
        let gate = Gate()
        rig.windows.dryRunGate = gate
        await rig.start()
        defer { rig.model.stop() }
        rig.model.beginReturnPreview()
        #expect(await eventually { rig.time.clock.sleeperCount >= 1 })
        await rig.time.advance(milliseconds: 300)
        #expect(await eventually { restores(rig, dryRun: true) == 1 }, "прогон начался и держит слой")
        rig.model.endReturnPreview()
        rig.model.perform(.restore)
        #expect(await eventually { rig.model.activity == .restoringAll })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(restores(rig) == 0, "пока прогон у слоя — «Вернуть» ждёт")
        await gate.open()
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "дождался и вернул")
        let order = rig.windows.calls.compactMap { call -> Bool? in if case .restoreNow(let dry) = call { dry } else { nil } }
        #expect(order == [true, false])
        #expect(rig.model.preview == nil, "ушедшая мышь — показанного нет")
    }

    // MARK: Крупная строка наверху

    @Test("Модель: крупно — по выбранному профилю и окнам открытых столов (пока окно открыто), вместо него — вопрос системы с именем программы или прежние профили")
    func headlineFromTheModel() {
        let calm = AppModel.showcase { _ in }
        #expect(calm.headline.title == "2 окна не на месте", "у заготовки две оранжевые рамки на открытых столах")
        #expect(calm.headline.detail == "Профиль «Работа»")
        #expect(calm.headline.tone == .attention && calm.headline.main == .restore && calm.headline.kind == .profile)
        #expect(calm.systemBanner == nil)
        let hidden = AppModel.showcase { $0.windowVisible = false }
        #expect(hidden.headline.title == "Всё на месте", "окно закрыто — числа сдвинутых окон нет (как у строки состояния)")
        let busy = AppModel.showcase {
            $0.activity = .applyingArrangement
            $0.applyingArrangement = ArrangementApply(id: "arr-edit", kind: .switching)
        }
        #expect(busy.headline.title == "Возвращаю на места…" && busy.headline.main == nil)
        let empty = AppModel.showcase { $0.noArrangements() }
        #expect(empty.profileStatus == ProfileStatusLine.noProfiles && empty.headline.title == ProfileStatusLine.noProfiles.title)
        let earlier = AppModel.showcase { $0.setStatus(.needsPermission(.grantedToEarlierBuild)) }
        earlier.appName = "PANO (dev)"
        #expect(earlier.headline.kind == .question)
        #expect(earlier.headline.detail == "macOS сбросила его после обновления: выключите и снова включите PANO (dev) в списке")
        let duplicate = AppModel.showcase { $0.newMonitors(.duplicate) }
        #expect(duplicate.headline.title == "TriFold-M подключён дважды" && duplicate.headline.secondary?.title == "Это другой монитор")
        let carry = AppModel.showcase { $0.newMonitors(.carry) }
        #expect(carry.systemBanner == nil && carry.headline.kind == .offer, "профили прежних мониторов — предложением, не вопросом системы")
        #expect(carry.carryOverSource?.setID == F.oldSetID && carry.profileStatus == ProfileStatusLine.noProfiles)
    }

    @Test("Профилей нет, а мониторы стоят не так: крупно об этом, «Вернуть» справа и синяя, «+» спокойный; встали — снова «Профилей пока нет» без кнопок")
    func monitorsDifferWithoutProfiles() {
        let differs = AppModel.showcase {
            $0.noArrangements()
            $0.setStatus(.layoutDiffers(changes: 2))
        }
        #expect(differs.headline.title == "Мониторы стоят не так" && differs.headline.main == .restore)
        #expect(differs.showsMainButtons && !differs.newProfileIsNextStep, "синяя на странице одна")
        let returning = AppModel.showcase {
            $0.noArrangements()
            $0.setStatus(.settling)
            $0.activity = .restoringAll
        }
        #expect(returning.headline.title == "Возвращаю на места…" && returning.showsMainButtons, "кнопка не исчезает под мышью")
        let calm = AppModel.showcase { $0.noArrangements() }
        #expect(!calm.showsMainButtons && calm.newProfileIsNextStep)
    }

    @Test("«Вернуть» двигает мониторы сама: пока слой экранов ждёт тишины, крупно — «Возвращаю на места…», а не «Мониторы подключаются…»")
    func returningIsNotSettling() {
        let connecting = AppModel.showcase { $0.setStatus(.settling) }
        #expect(connecting.headline.title == "Мониторы подключаются…" && connecting.headline.kind == .question)
        for activity in [Activity.restoringAll, .applyingArrangement] {
            let returning = AppModel.showcase {
                $0.setStatus(.settling)
                $0.activity = activity
            }
            #expect(returning.headline.title == "Возвращаю на места…" && returning.headline.kind == .profile, "\(activity)")
        }
        let lost = AppModel.showcase {
            $0.setStatus(.assembling(have: 3, want: 4, since: F.ago(7)))
            $0.canvas = F.lateRight(waitingFor: 7)
            $0.activity = .restoringAll
        }
        #expect(lost.headline.title == "Ждём TriFold-R · 7 с", "а пропавший монитор — по-прежнему крупно")
    }

    // MARK: Имена программ

    @Test("Имена программ из системы: Safari — «Safari», Finder — «Finder», неизвестный пакет — нет имени; «.app» в конце убирается; без системы — имён нет")
    func appNames() {
        let system = SystemAppIcons()
        #expect(system.name(forBundleID: "com.apple.Safari") == "Safari")
        #expect(system.name(forBundleID: "com.apple.finder") == "Finder")
        #expect(system.name(forBundleID: "com.example.нет-такой-программы") == nil)
        #expect(system.name(forBundleID: "com.example.нет-такой-программы") == nil, "второй раз — из памяти, тот же ответ")
        #expect(SystemAppIcons.displayName("Telegram.app") == "Telegram" && SystemAppIcons.displayName("Google Chrome") == "Google Chrome")
        #expect(SystemAppIcons.displayName(" .app ") == nil && SystemAppIcons.displayName("") == nil)
        #expect(NoAppIcons.shared.name(forBundleID: "com.apple.Safari") == nil)
        let fixture = FixtureAppIcons()
        #expect(fixture.name(forBundleID: F.Apps.mail) == "Почта" && fixture.name(forBundleID: F.Apps.telegram) == "Telegram")
        #expect(fixture.icon(forBundleID: F.Apps.mail) == nil)
        #expect(MissingWindowsPresenter.appName(NoAppIcons.shared.name(forBundleID: F.Apps.mail)) == "Программа")
    }

    // MARK: Настройки

    @Test("settings.json: решённые предложения переноса пишутся и читаются; файл прежней версии без них читается (ничего не решено); повторы убираются")
    func carryOverHandledInSettings() throws {
        let values = AppSettingsValues(autoRestore: true, carryOverHandled: ["old-set", "old-set", "other"])
        #expect(values.carryOverHandled == ["old-set", "other"])
        let data = try JSONEncoder().encode(values)
        #expect(try JSONDecoder().decode(AppSettingsValues.self, from: data) == values)
        let legacy = Data(#"{"schemaVersion":1,"autoRestore":true}"#.utf8)
        let read = try JSONDecoder().decode(AppSettingsValues.self, from: legacy)
        #expect(read.carryOverHandled.isEmpty && read.autoRestore)
        #expect(AppSettingsValues.schemaVersion == 1, "поле добавлено без смены схемы: прежние сборки файл читают")
    }
}
