import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Блок «Профили» в окне «как человек» (владелец 09.11.2026): настоящее окно программы в невидимом окне тестов, нажатия настоящими
// событиями мыши, имя — через редактор системного поля (как печатает человек), Return и Esc — тому же окну (в систему ничего не уходит).
// Карточка — профиль целиком, «···» — меню карточки (своё, внутри окна), «Новый профиль» — поле прямо в карточке, «Не вернула N окон» —
// список с «Отменить» и «Скрыть». И рамки: кнопки блока — справа сверху при любой ширине, карточки рядами без наложений, значок каждого
// окна на картинке — внутри своего окна, а окно — внутри картинки.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Блок «Профили»: нажатия доходят до службы один раз, рамки на месте", .serialized, .timeLimit(.hangGuard))
struct ProfilesWindowTests {
    private typealias F = MonitorFixtures

    private func restores(_ rig: ModelRig) -> Int {
        rig.windows.calls.filter { $0 == .restoreNow(dryRun: false) }.count
    }

    private func selects(_ rig: ModelRig, _ id: String) -> Int {
        rig.windows.calls.filter { $0 == .selectArrangement(id) }.count
    }

    /// Три профиля, как в макете: «Работа» (выбран), «Вечер», «Монтаж».
    private func threeRig(permission: PermissionState = .granted) -> ModelRig {
        let rig = ModelRig(permission: permission)
        rig.windows.infoList = F.threeProfileWindowProfiles()
        return rig
    }

    /// Открыть меню «···» карточки настоящим нажатием.
    private func openMenu(_ window: HiddenWindow, _ rig: ModelRig, _ id: String) async -> Bool {
        guard await window.click("profile.\(id).more") else { return false }
        guard await eventually({ rig.model.profileMenu == id }) else { return false }
        return await window.frame("profile.menu") != nil
    }

    // MARK: Карточка — профиль целиком

    @Test("Карточка другого профиля — выбор и сразу окна («Включила профиль «Монтаж»»); второй щелчок двойного по ставшей выбранной ничего не запускает; через секунду выбранная — то же, что «Вернуть»")
    func cardAppliesProfile() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.activeArrangement?.name == "Работа")
        #expect(await window.click("profile.arr-edit"))
        #expect(await eventually { rig.windows.calls.contains(.selectArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "включить — значит сразу поставить окна, как в нём")
        #expect(!rig.displays.calls.contains(.applyNow), "мониторы стоят как надо — их не двигаем")
        #expect(selects(rig, "arr-edit") == 1)
        #expect(rig.model.activeArrangement?.name == "Монтаж")
        #expect(rig.model.banner?.text == "Включила профиль «Монтаж»", "\(rig.model.banner as Any)")

        await window.settle(200)
        #expect(await window.click("profile.arr-edit"))  // второй щелчок того же двойного — уже по выбранной
        await rig.model.waitForActions()
        #expect(restores(rig) == 1, "второй щелчок двойного «Вернуть» не запускает")

        await rig.time.advance(1)
        rig.windows.restoreReport = WindowRestoreReport(dryRun: false, planned: 3, moved: 3)
        #expect(await window.click("profile.arr-edit"))
        await rig.model.waitForActions()
        #expect(restores(rig) == 2, "нажатие на выбранную — «Вернуть»")
        #expect(selects(rig, "arr-edit") == 1, "выбирать уже нечего")
        #expect(rig.model.banner?.text == "Вернула на места", "\(rig.model.banner as Any)")
    }

    @Test("Пока профиль включается, на его картинке «Включаю…», остальные карточки не нажимаются; кончилось — надписи нет")
    func busyCardSaysSo() async throws {
        let rig = ModelRig(display: DisplayLayerState(status: .differs(changes: 2), hasProfile: true, setIsComplete: true))
        let gate = Gate()
        rig.displays.applyGate = gate
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("profile.arr-edit"))
        #expect(await eventually { rig.model.activity == .applyingArrangement && rig.displays.calls.contains(.applyNow) })
        #expect(rig.model.applyingArrangement == ArrangementApply(id: "arr-edit", kind: .switching))
        let busy = try #require(await window.frame("profile.arr-edit.busy"), "на картинке «Включаю…»")
        let picture = try #require(await window.frame("profile.arr-edit.picture"))
        #expect(picture.insetBy(dx: -1, dy: -1).contains(busy), "надпись — на картинке своей карточки: \(busy) в \(picture)")
        #expect(window.frames.frame("profile.arr-work.busy") == nil, "у другой карточки надписи нет")
        _ = await window.click("profile.arr-work")
        await gate.open()
        await rig.model.waitForActions()
        #expect(selects(rig, "arr-work") == 0, "пока шло другое — нажатие на карточку не дошло")
        #expect(await window.gone("profile.arr-edit.busy"), "кончилось — надписи нет")
    }

    // MARK: Меню «···»

    @Test("«···» → «Запомнить сюда, как всё стоит сейчас»: профиль выбран БЕЗ движения окон и в него запомнены мониторы и окна; меню закрылось")
    func menuRemembersInto() async {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await openMenu(window, rig, "arr-edit"))
        #expect(await window.click("profile.menu.rememberInto"))
        #expect(await eventually { rig.windows.calls.contains(.saveWindows(pinned: true)) })
        await rig.model.waitForActions()
        #expect(selects(rig, "arr-edit") == 1 && restores(rig) == 0 && !rig.displays.calls.contains(.applyNow), "окна и мониторы не двигались")
        #expect(rig.displays.calls.contains(.saveCurrentLayout))
        #expect(rig.model.activeArrangement?.id == "arr-edit")
        #expect(rig.model.banner?.text == "Запомнила в «Монтаж»", "\(rig.model.banner as Any)")
        #expect(rig.model.profileMenu == nil)
        #expect(await window.gone("profile.menu"), "меню закрылось")
    }

    @Test("«···» → «Переименовать…»: поле имени прямо на карточке; набрали «Видео» и Return — имя ушло в службу один раз; меню закрыто")
    func menuRenamesWithReturn() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await openMenu(window, rig, "arr-edit"))
        #expect(await window.click("profile.menu.rename"))
        #expect(await eventually { rig.model.renamingArrangement == "arr-edit" && rig.model.profileMenu == nil })
        let field = try #require(await window.frame("profile.arr-edit.name"), "поле — на карточке")
        let card = try #require(await window.frame("profile.arr-edit"))
        #expect(card.insetBy(dx: -1, dy: -1).contains(field), "поле внутри своей карточки: \(field) в \(card)")
        #expect(await window.type("  Видео ", into: "profile.arr-edit.name"), "в поле можно печатать")
        #expect(await eventually { rig.model.arrangementDraft == "  Видео " }, "набранное дошло до модели: «\(rig.model.arrangementDraft)»")
        #expect(window.pressReturn(), "Return — в поле")
        #expect(await eventually { rig.windows.calls.contains(.renameArrangement("arr-edit", "Видео")) }, "имя без лишних пробелов")
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { if case .renameArrangement = $0 { true } else { false } }.count == 1)
        #expect(rig.model.renamingArrangement == nil)
        #expect(rig.model.arrangements.first { $0.id == "arr-edit" }?.name == "Видео")
    }

    @Test("Поле имени на карточке: Esc — отмена, ничего не ушло; «Сохранить» нажимается мышью (не сразу: двойной щелчок не закроет поле); имя как у другого — почему, под полем, «Сохранить» погашена")
    func renameCancelSaveAndProblem() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        rig.model.beginRename("arr-edit")
        #expect(await window.frame("profile.arr-edit.name") != nil)
        #expect(window.pressEscape(), "Esc нашёл «Отмену» поля")
        #expect(await eventually { rig.model.renamingArrangement == nil }, "Esc закрыл поле")
        #expect(await window.gone("profile.arr-edit.name"))
        rig.model.beginRename("arr-edit")
        #expect(await window.click("profile.arr-edit.cancelName"), "«Отмена» — нажатием мыши")
        #expect(await eventually { rig.model.renamingArrangement == nil })
        #expect(await window.gone("profile.arr-edit.name"))

        rig.model.beginRename("arr-edit")
        #expect(await window.frame("profile.arr-edit.name") != nil)
        #expect(await window.type("работа", into: "profile.arr-edit.name"))
        #expect(await eventually { rig.model.arrangementDraft == "работа" })
        #expect(await window.frame("profile.arr-edit.nameProblem") != nil, "««работа» уже есть» — под полем")
        await rig.time.advance(1)
        _ = await window.click("profile.arr-edit.saveName")
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .renameArrangement = $0 { true } else { false } }, "плохое имя не уходит")
        #expect(rig.model.renamingArrangement == "arr-edit", "поле осталось с набранным")

        #expect(await window.type("Видео", into: "profile.arr-edit.name"))
        #expect(await eventually { rig.model.arrangementDraft == "Видео" })
        #expect(await window.gone("profile.arr-edit.nameProblem"))
        #expect(await window.click("profile.arr-edit.saveName"))
        #expect(await eventually { rig.windows.calls.contains(.renameArrangement("arr-edit", "Видео")) })
        await rig.model.waitForActions()
        #expect(rig.model.renamingArrangement == nil, "сохранено — поля нет")
        #expect(await window.gone("profile.arr-edit.name"))
    }

    @Test("«···» → «Удалить профиль»: вопрос тут же, в меню; «Удалить» сразу после вопроса не принимается (двойной щелчок), через секунду — удаляет один раз; «Отмена» возвращает пункты")
    func menuDeletesWithConfirmation() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await openMenu(window, rig, "arr-edit"))
        #expect(await window.click("profile.menu.delete"))
        #expect(await eventually { rig.model.pendingArrangementDeletion == "arr-edit" })
        #expect(await window.frame("profile.menu.question") != nil, "вопрос — в том же меню")
        #expect(await window.click("profile.menu.cancelDelete"))
        #expect(await eventually { rig.model.pendingArrangementDeletion == nil })
        #expect(await window.frame("profile.menu.delete") != nil && rig.model.profileMenu == "arr-edit", "«Отмена» вернула пункты, меню открыто")

        #expect(await window.click("profile.menu.delete"))
        #expect(await eventually { rig.model.pendingArrangementDeletion == "arr-edit" })
        #expect(await window.click("profile.menu.confirmDelete"))
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains(.deleteArrangement("arr-edit")), "сразу после вопроса «Удалить» не принимается")
        await rig.time.advance(1)
        #expect(await window.click("profile.menu.confirmDelete"))
        #expect(await eventually { rig.windows.calls.contains(.deleteArrangement("arr-edit")) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .deleteArrangement("arr-edit") }.count == 1)
        #expect(rig.model.banner?.text == "Удалила профиль «Монтаж»", "\(rig.model.banner as Any)")
        #expect(await window.gone("profile.arr-edit"), "карточки удалённого нет")
        #expect(rig.model.profileMenu == nil)
    }

    @Test("Меню «···» закрывается нажатием мимо (оно никуда больше не идёт: карточка под ним не включается) и Esc; повторное «···» — тоже закрывает")
    func menuClosesOutside() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await openMenu(window, rig, "arr-work"))
        let other = try #require(await window.frame("profile.arr-edit"))
        window.click(at: CGPoint(x: other.midX, y: other.midY))  // мимо меню — по соседней карточке
        #expect(await eventually { rig.model.profileMenu == nil }, "нажатие мимо закрыло меню")
        await rig.model.waitForActions()
        #expect(selects(rig, "arr-edit") == 0, "и только: карточка под нажатием не включилась")

        #expect(await openMenu(window, rig, "arr-work"))
        #expect(window.pressEscape(), "Esc нашёл, кому закрыть меню")
        #expect(await eventually { rig.model.profileMenu == nil })

        #expect(await openMenu(window, rig, "arr-work"))
        #expect(await window.click("profile.arr-work.more"))
        #expect(await eventually { rig.model.profileMenu == nil }, "повторное «···» закрывает меню")
        #expect(rig.windows.calls.isEmpty, "ничего не включилось и не запомнилось")
    }

    @Test("Двойной щелчок по «Переименовать…»: второй щелчок не включает профиль, оказавшийся под меню; поле имени осталось")
    func doubleClickOnMenuItem() async throws {
        let rig = threeRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: 760, height: 1500))
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await openMenu(window, rig, "arr-work"))
        let rename = try #require(await window.frame("profile.menu.rename"))
        let spot = CGPoint(x: rename.midX, y: rename.midY)
        window.click(at: spot)
        #expect(await eventually { rig.model.renamingArrangement == "arr-work" })
        await window.settle(150)
        window.click(at: spot)  // второй щелчок того же двойного — по тому, что теперь под этой точкой
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(rig.windows.calls.allSatisfy { if case .selectArrangement = $0 { false } else { true } } && restores(rig) == 0,
                "ни один профиль не включился: \(rig.windows.calls)")
        #expect(rig.model.renamingArrangement == "arr-work", "поле имени на месте")
    }

    // MARK: «Новый профиль»

    @Test("«Новый профиль»: поле прямо в карточке, «Вечер» и «Создать» — мониторы, затем окна новым профилем «Вечер», он выбран")
    func newProfileWithName() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("profiles.new"))
        #expect(await eventually { rig.model.newProfileOpen })
        let field = try #require(await window.frame("profiles.new.name"))
        let card = try #require(await window.frame("profiles.new"))
        #expect(card.insetBy(dx: -1, dy: -1).contains(field), "поле — в карточке: \(field) в \(card)")
        #expect(await window.type("Вечер", into: "profiles.new.name"))
        #expect(await eventually { rig.model.newProfileDraft == "Вечер" })
        #expect(await window.click("profiles.new.create"))
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Вечер")) })
        await rig.model.waitForActions()
        #expect(rig.displays.calls.contains(.saveCurrentLayout), "положение мониторов общее у профилей — запоминается тоже")
        #expect(rig.model.activeArrangement?.name == "Вечер")
        #expect(rig.model.banner?.text == "Создала профиль «Вечер»", "\(rig.model.banner as Any)")
        #expect(!rig.model.newProfileOpen && rig.model.newProfileDraft.isEmpty, "поле закрылось")
        #expect(await window.frame("profiles.new.caption") != nil, "карточка снова «Новый профиль»")
    }

    @Test("«Новый профиль»: пустое имя — «Третий» (оно и стоит в поле серым); Return в поле тоже создаёт; Esc — ничего не создаёт; имя как у другого — почему, под полем, и «Создать» не идёт")
    func newProfileEdgeCases() async throws {
        let rig = ModelRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("profiles.new"))
        #expect(await window.frame("profiles.new.name") != nil)
        #expect(window.pressEscape(), "Esc нашёл «Отмену» поля")
        #expect(await eventually { !rig.model.newProfileOpen })
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } }, "Esc ничего не создал")
        #expect(await window.click("profiles.new"))
        #expect(await window.click("profiles.new.cancel"), "«Отмена» — нажатием мыши")
        #expect(await eventually { !rig.model.newProfileOpen })
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } }, "«Отмена» ничего не создала")

        #expect(await window.click("profiles.new"))
        #expect(await window.frame("profiles.new.name") != nil)
        #expect(await window.type("работа", into: "profiles.new.name"))
        #expect(await window.frame("profiles.new.problem") != nil, "««работа» уже есть» — под полем")
        _ = await window.click("profiles.new.create")
        #expect(window.pressReturn())
        await window.settle(200)
        await rig.model.waitForActions()
        #expect(!rig.windows.calls.contains { if case .saveNewArrangement = $0 { true } else { false } }, "плохое имя не уходит")
        #expect(rig.model.newProfileOpen, "поле осталось с набранным")

        #expect(await window.type("", into: "profiles.new.name"))
        #expect(await eventually { rig.model.newProfileDraft.isEmpty })
        #expect(window.pressReturn(), "Return с пустым полем")
        #expect(await eventually { rig.windows.calls.contains(.saveNewArrangement("Третий")) }, "пустое имя — по порядку")
        await rig.model.waitForActions()
        #expect(rig.model.activeArrangement?.name == "Третий")
    }

    @Test("«Новый профиль» нельзя (второй вход не решён; нет доступа к окнам): карточка бледная, почему — её подпись; нажатие поля не открывает")
    func newProfileUnavailable() async throws {
        let rig = ModelRig(permission: .notGranted)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.newProfileHint == "Сначала выдайте доступ к окнам")
        #expect(!rig.model.newProfileIsNextStep, "шаг — выдать доступ, «+» не зовёт")
        _ = await window.click("profiles.new")
        await window.settle(200)
        #expect(!rig.model.newProfileOpen, "поле не открылось")

        let duplicate = ModelRig()
        duplicate.displays.monitors = F.duplicateSet
        await LiveLayoutTests.start(duplicate, monitors: 5)
        defer { duplicate.model.stop() }
        #expect(duplicate.model.newProfileHint == "Сначала решите про второй вход TriFold-M", "\(duplicate.model.newProfileHint as Any)")
    }

    // MARK: «Не вернула N окон»

    @Test("«Вернуть» вернул не все: список — значок и имя программы, причина словами; «Скрыть» сворачивает; «Отменить — поставить окна, как было до «Вернуть»» отменяет один раз; сообщением внизу итог не повторяется")
    func missingListActions() async throws {
        let rig = ModelRig(windows: WindowLayerState(
            status: .idle, counts: WindowCounts(seen: 9, known: 29, saved: 9), hasProfile: true, canUndo: true, confirmedSetID: F.oldSetID))
        rig.windows.restoreReport = WindowRestoreReport(
            dryRun: false, planned: 9, moved: 4, reasons: [PartialReason(.appNotRunning, 2), PartialReason(.otherSpace, 2), PartialReason(.windowNotFound, 1)],
            missing: F.fiveMissing())
        rig.model.icons = FixtureAppIcons()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(await window.click("action.restore"))
        #expect(await eventually { rig.model.lastMissing.count == 5 })
        await rig.model.waitForActions()
        #expect(rig.model.banner == nil, "итог — списком, не сообщением внизу")
        let list = try #require(await window.frame("missing.list"))
        for missing in F.fiveMissing() {
            let row = try #require(await window.frame("missing.row.\(missing.id)"), "строка «\(missing.bundleID)»")
            let icon = try #require(window.frames.frame("missing.icon.\(missing.id)"))
            #expect(list.insetBy(dx: -1, dy: -1).contains(row) && row.insetBy(dx: -1, dy: -1).contains(icon), "значок — в своей строке, строка — в списке")
        }
        let block = try #require(await window.frame("profiles.block"))
        #expect(block.contains(list), "список — в блоке «Профили»")
        #expect(await window.click("missing.hide"))
        #expect(await eventually { rig.model.lastMissing.isEmpty })
        #expect(await window.gone("missing.list"))

        #expect(await window.click("action.restore"))
        #expect(await eventually { rig.model.lastMissing.count == 5 })
        await rig.model.waitForActions()
        #expect(await window.click("missing.undo"))
        #expect(await eventually { rig.windows.calls.contains(.undo) })
        await rig.model.waitForActions()
        #expect(rig.windows.calls.filter { $0 == .undo }.count == 1)
        #expect(rig.model.lastMissing.isEmpty, "окна, как были до «Вернуть», — список про них больше не нужен")
        #expect(await window.gone("missing.list"))
    }

    // MARK: Рамки

    @Test("Верх страницы: «Запомнить» и «Вернуть» — справа сверху одной строкой при любой ширине окна и на одном месте при любом тексте (и с длинным именем профиля); крупная строка их не задевает", arguments: [660.0, 760.0, 946.0, 1120.0, 1320.0, 1600.0])
    func headerButtonsTopRight(width: Double) async throws {
        var places: [CGRect] = []
        for name in ["Работа", "Длинное имя профиля ровно в сорок букв!!"] {
            let rig = threeRig()
            var infos = F.threeProfileWindowProfiles()
            infos[0].arrangements[0].name = name
            rig.windows.infoList = infos
            await rig.start()
            let window = stage(rig, size: NSSize(width: width, height: 1500))
            defer { window.close(); rig.model.stop() }
            await window.settle(500)
            let header = try #require(await window.frame("desk.header"))
            let remember = try #require(await window.frame("action.remember"))
            let restore = try #require(await window.frame("action.restore"))
            let status = try #require(await window.frame("profiles.status"))
            #expect(abs(restore.maxX - (width - Metrics.pageMargin)) < 1.5, "«Вернуть» у правого поля страницы: \(restore) при \(width)")
            #expect(abs(remember.minY - header.minY) < 2.5, "кнопки в самом верху: \(remember) при \(width)")
            #expect(remember.maxX <= restore.minX && abs(remember.midY - restore.midY) < 1, "одной строкой, «Запомнить» левее")
            #expect(status.maxX <= remember.minX, "крупная строка не заходит под кнопки: \(status) против \(remember)")
            #expect(status.minX >= Metrics.pageMargin - 0.5, "и стоит в поле страницы")
            places.append(restore)
        }
        #expect(places[0] == places[1], "имя профиля «Вернуть» не сдвигает: \(places)")
    }

    @Test("Профилей у этих мониторов нет: крупно — «Профилей пока нет», «Запомнить» и «Вернуть» нет (запомнить — «Новым профилем»), карточка «Новый профиль» есть")
    func noProfilesNoButtons() async throws {
        let rig = ModelRig()
        var infos = F.windowProfiles()
        infos[0].arrangements = []
        rig.windows.infoList = infos
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        #expect(rig.model.profileStatus == ProfileStatusLine.noProfiles)
        #expect(rig.model.newProfileIsNextStep, "первый шаг — «Новый профиль»: «+» цветом акцента")
        #expect(await window.frame("profiles.status") != nil)
        #expect(await window.frame("profiles.new") != nil)
        #expect(window.frames.frame("action.remember") == nil && window.frames.frame("action.restore") == nil, "без выбранного профиля их нет")
    }

    @Test("Карточки профилей без наложений, в полях страницы; три профиля и «Новый профиль» — в один ряд при любой ширине окна; «Новый профиль» — последней", arguments: [660.0, 760.0, 946.0, 1120.0, 1320.0, 1600.0])
    func cardsWrapWithoutOverlap(width: Double) async throws {
        let rig = threeRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: width, height: 1600))
        defer { window.close(); rig.model.stop() }
        await window.settle(500)
        let page = CGRect(x: Metrics.pageMargin, y: 0, width: width - Metrics.pageMargin * 2, height: 1600)
        var cards: [(String, CGRect)] = []
        for id in ["arr-work", "arr-evening", "arr-edit"] {
            cards.append((id, try #require(await window.frame("profile.\(id)"), "карточка «\(id)»")))
        }
        cards.append(("new", try #require(await window.frame("profiles.new"))))
        for (index, (id, card)) in cards.enumerated() {
            #expect(page.insetBy(dx: -0.5, dy: -0.5).contains(card), "«\(id)» \(card) — в полях страницы при \(width)")
            #expect(card.width >= 139.5 && card.width <= 260.5, "«\(id)» шириной \(card.width)")
            #expect(card.height >= 100, "«\(id)» не сжата по высоте: \(card.height)")
            for (other, otherCard) in cards[(index + 1)...] {
                #expect(!card.insetBy(dx: 1, dy: 1).intersects(otherCard.insetBy(dx: 1, dy: 1)), "«\(id)» \(card) налезает на «\(other)» \(otherCard)")
            }
        }
        let rows = Set(cards.map { Int($0.1.minY.rounded()) })
        #expect(rows.count == 1, "один ряд: \(cards.map(\.1)) при \(width)")
        let last = try #require(cards.last?.1)
        #expect(cards.dropLast().allSatisfy { $0.1.maxX <= last.minX + 1 }, "«Новый профиль» — последней")
    }

    @Test("Картинки карточек: каждое окно — внутри картинки своей карточки, значок каждого окна — внутри своего окна и не больше его; свёрнутое окно не рисуется", arguments: [660.0, 1120.0, 1600.0])
    func thumbnailIconsStayInsideWindows(width: Double) async throws {
        let rig = threeRig()
        await rig.start()
        let window = stage(rig, size: NSSize(width: width, height: 1600))
        defer { window.close(); rig.model.stop() }
        await window.settle(600)
        var windowsSeen = 0
        var iconsSeen = 0
        for item in F.threeArrangements() {
            let picture = try #require(await window.frame("profile.\(item.id).picture"))
            for record in item.windows {
                let windowID = "profile.\(item.id).window.\(record.id)"
                guard let frame = window.frames.frame(windowID) else {
                    #expect(record.isMinimized || record.desktopID != nil, "«\(windowID)» не нарисовано, хотя не свёрнуто и стол известен")
                    continue
                }
                #expect(!record.isMinimized, "свёрнутое окно «\(windowID)» не рисуется")
                windowsSeen += 1
                #expect(picture.insetBy(dx: -0.5, dy: -0.5).contains(frame), "окно \(frame) вылезает из картинки \(picture)")
                if let icon = window.frames.frame("profile.\(item.id).icon.\(record.id)") {
                    iconsSeen += 1
                    #expect(frame.insetBy(dx: -0.5, dy: -0.5).contains(icon), "значок \(icon) вылезает из окна \(frame)")
                    #expect(icon.width <= min(frame.width, frame.height) + 0.5, "значок \(icon) больше окна \(frame)")
                    #expect(icon.width >= StageWindows.IconSize.picture.minimum - 0.5, "значок не мельче \(StageWindows.IconSize.picture.minimum)")
                }
            }
        }
        #expect(windowsSeen >= 12, "окна трёх профилей нарисованы: \(windowsSeen)")
        #expect(iconsSeen >= 10, "у большинства окон — значок: \(iconsSeen)")
        #expect(window.frames.frame("profile.arr-edit.window.edit-6") == nil, "свёрнутый WhatsApp «Монтажа» не нарисован")
    }

    @Test("Карточки приглушены (мониторы ещё подключаются): картинка бледнеет целиком, обои сквозь окна на ней не просвечивают", arguments: ["dark", "light"])
    func dimmedPictureStaysSolid(theme: String) async throws {
        /// Цвет окна на картинке — в стороне от значка, края и строки заголовка.
        func tone(_ wallpapers: any WallpaperProviding) async throws -> [UInt8] {
            let rig = ModelRig(display: DisplayLayerState(status: .settling(since: F.referenceNow), hasProfile: true, setIsComplete: true))
            rig.model.wallpapers = wallpapers
            await rig.start()
            let window = stage(rig)
            defer { window.close(); rig.model.stop() }
            window.window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
            await window.settle(500)
            #expect(!rig.model.canApplyArrangement)
            let item = try #require(rig.model.activeArrangement)
            var frames: [CGRect] = []
            for record in rig.model.pictureWindows(item) {
                if let frame = await window.frame("profile.\(item.id).window.\(record.id)", steps: 20) { frames.append(frame) }
            }
            let largest = try #require(frames.max { $0.width * $0.height < $1.width * $1.height })
            let image = try #require(window.image(scale: 2))
            let point = CGPoint(x: largest.minX + largest.width * 0.12, y: largest.maxY - largest.height * 0.15)
            return try #require(Self.pixel(image, x: Int(point.x * 2), y: Int(point.y * 2)))
        }
        let over = try await tone(SquareWallpapers.shared)
        let bare = try await tone(NoWallpapers.shared)
        #expect(zip(over, bare).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "над обоями \(over), без обоев \(bare)")
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8]? {
        guard let cut = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var rgba = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cut, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba
    }

    @Test("На странице нет прежних капсул, панели «Расстановки» и «Что изменится»: ни одной рамки `toolbar.arrangement.*`, `arrangement.*`, `arrangements.*`, `preview.*`")
    func noOldFrames() async {
        let rig = threeRig()
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(600)
        #expect(await window.frame("profiles.block") != nil)
        let old = window.frames.ids.filter {
            $0.hasPrefix("toolbar.arrangement") || $0.hasPrefix("arrangement.") || $0.hasPrefix("arrangements.") || $0.hasPrefix("preview.")
                || $0 == "toolbar.access" || $0 == "toolbar.pane.profiles" || $0 == "action.previewChanges" || $0 == "status.text"
        }
        #expect(old.isEmpty, "\(old)")
    }
}

/// Картинка профиля — чистое значение: какой стол монитора показать, большие окна сзади, значки — внутри окон.
@MainActor
@Suite("Картинка профиля: чистое решение")
struct ProfilePictureTests {
    private typealias F = MonitorFixtures

    @Test("Стол монитора на картинке: открытый, если у профиля там есть окна; иначе — где окон больше всего; столы неизвестны — все окна")
    func shownDesktop() {
        let windows = F.editWindows()
        #expect(ProfilePicture.shownDesktop(windows.filter { $0.slot == F.middle }, open: F.Desks.middle1, order: [F.Desks.middle1, F.Desks.middle2])
                == F.Desks.middle2, "на открытом у «Монтажа» окон нет — показываем стол с его окнами")
        let mixed = [
            ArrangementWindow(id: "a", slot: F.left, fraction: .init(x: 0, y: 0, width: 0.5, height: 0.5), desktopID: "1"),
            ArrangementWindow(id: "b", slot: F.left, fraction: .init(x: 0.5, y: 0, width: 0.5, height: 0.5), desktopID: "2"),
            ArrangementWindow(id: "c", slot: F.left, fraction: .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5), desktopID: "2"),
        ]
        #expect(ProfilePicture.shownDesktop(mixed, open: "1", order: ["1", "2"]) == "1", "открытый с окнами профиля — он")
        #expect(ProfilePicture.shownDesktop(mixed, open: "9", order: ["1", "2"]) == "2", "иначе — где окон больше")
        #expect(ProfilePicture.shownDesktop(Array(mixed.prefix(2)), open: nil, order: ["2", "1"]) == "2", "поровну — раньше по Mission Control")
        #expect(ProfilePicture.shownDesktop([ArrangementWindow(id: "x", slot: F.left, fraction: .zero)], open: "1", order: []) == nil)
    }

    @Test("Картинка: подключённые мониторы (второй вход не рисуется), окна — внутри своих экранов, большие сзади, значок внутри окна; свёрнутого нет, во весь экран — весь экран")
    func pictureGeometry() throws {
        let size = CGSize(width: 240, height: 96)
        let icons = StageWindows.IconSize.picture
        let all = F.workWindows() + F.eveningWindows(prefix: "ev") + F.editWindows()
        let picture = ProfilePicture.make(windows: F.workWindows(), monitors: F.monitors(), desks: F.desks(), size: size)
        #expect(picture.layout.devices.count == 4)
        #expect(picture.windows.count == 9, "все окна «Работы» — на открытых столах")
        for device in picture.layout.devices {
            let areas = picture.windows.filter { $0.slot == device.id }.map { $0.rect.width * $0.rect.height }
            #expect(areas == areas.sorted(by: >), "большие сзади, мелкие спереди")
        }
        for window in picture.windows {
            let screen = try #require(picture.layout.device(window.slot)).geometry.screen
            #expect(screen.insetBy(dx: -0.01, dy: -0.01).contains(window.rect), "окно внутри своего экрана")
            if let icon = window.icon {
                let box = CGRect(x: icon.center.x - icon.size / 2, y: icon.center.y - icon.size / 2, width: icon.size, height: icon.size)
                #expect(window.rect.insetBy(dx: -0.01, dy: -0.01).contains(box), "значок \(box) внутри окна \(window.rect)")
                #expect(icon.size <= icons.cap && icon.size >= icons.minimum)
            }
        }
        let evening = ProfilePicture.make(windows: F.eveningWindows(), monitors: F.monitors(), desks: F.desks(), size: size)
        let laptop = try #require(evening.layout.device(F.laptop)).geometry.screen
        let fullScreen = try #require(evening.windows.first { $0.slot == F.laptop })
        #expect(fullScreen.isFullScreen && abs(fullScreen.rect.width - laptop.width) < 0.01 && abs(fullScreen.rect.height - laptop.height) < 0.01, "во весь экран — весь экран")
        let edit = ProfilePicture.make(windows: F.editWindows(), monitors: F.monitors(), desks: F.desks(), size: size)
        #expect(!edit.windows.contains { $0.id == "edit-6" }, "свёрнутого нет")
        let duplicate = ProfilePicture.make(windows: all, monitors: F.duplicateSet.monitors, desks: F.newTripleDesks(), size: size)
        #expect(duplicate.layout.devices.count == 4, "второй вход на картинке не рисуется: \(duplicate.layout.devices.map(\.id))")
        let none = ProfilePicture.make(windows: all, monitors: [], desks: F.desks(), size: size)
        #expect(none.layout.devices.isEmpty && none.windows.isEmpty, "мониторов нет — картинки нет")
    }

    @Test("Сетка карточек: колонок — сколько влезает карточек не уже 140; карточка не шире 260; четыре в ряд и у самого узкого окна")
    func gridColumns() {
        let grid = ProfileGrid()
        #expect(grid.columns(for: 660 - 48) == 4)
        #expect(grid.cellWidth(for: 660 - 48, count: 4) == 144)
        #expect(grid.cellWidth(for: 1072, count: 2) == 260, "две карточки — не во всю ширину")
        #expect(grid.cellWidth(for: 1072, count: 4) == 259, "четыре — ровно над четырьмя модулями мониторов")
        #expect(grid.cellWidth(for: 1072, count: 5) < 210, "пятая — мельче, а не с новой строки")
        #expect(grid.columns(for: 1072) == 7)
        #expect(grid.cellWidth(for: 120, count: 1) == 120, "уже минимума — по месту")
    }
}
