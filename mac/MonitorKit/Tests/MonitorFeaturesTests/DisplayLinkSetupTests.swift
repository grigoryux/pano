import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import SwiftUI
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Настройка монитора через DisplayLink на новом Mac — по одному шагу (владелец 22.10.2026: «действий минимум, всё предельно просто»):
// нет DisplayLink Manager — «Установить» (официальный установщик скачивается и открывается сам); выключен — «Запустить»; запущен, а
// монитор так и не показался — «Открыть настройки» записи экрана. Значок DisplayLink Manager в строке меню убирается в «Системных
// настройках» — кнопка в «Настройках» открывает нужный раздел. Системные настройки в тестах не открываются: модель зовёт подставленную
// открывалку.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
@Suite("Настройка DisplayLink: по одному шагу, одна кнопка", .serialized, .timeLimit(.minutes(1)))
struct DisplayLinkSetupTests {
    let now = MonitorFixtures.referenceNow

    /// Холст: левая и средняя напрямую, ноутбук; правая (через DisplayLink) показалась или нет (ждём её пунктиром — четыре монитора на
    /// холсте, как ждёт запуск модели в тестах); адаптер подключён; DisplayLink Manager — как задано.
    func canvas(installed: Bool, running: Bool, rightShown: Bool = false) -> MonitorsCanvasModel {
        var model = MonitorFixtures.completeSet
        if !rightShown {
            for index in model.monitors.indices where model.monitors[index].slot == MonitorFixtures.right {
                model.monitors[index].presence = .ghost(waitingSince: nil)
            }
        }
        model.displayLink = DisplayLinkState(installed: installed, running: running, adapterConnected: true)
        return model
    }

    // MARK: Тексты

    @Test("Каждый шаг — заголовок «что не так», пояснение «почему», одна кнопка «что сделать»")
    func texts() {
        let missing = StatusPresenter.present(.noProfile, now: now, setup: .notInstalled)
        #expect(missing.title == "Нужен DisplayLink Manager" && missing.subtitle == "Без него монитор через DisplayLink не включится")
        #expect(missing.callToAction == StatusCallToAction(title: "Установить", command: .installDisplayLink))
        let opened = StatusPresenter.present(.idle, now: now, setup: .installerOpened)
        #expect(opened.title == "Установите DisplayLink Manager" && opened.subtitle == "Пройдите шаги установщика — он открыт")
        #expect(opened.callToAction?.command == .installDisplayLink, "закрыли установщик — его можно скачать и открыть заново")
        let off = StatusPresenter.present(.paused, now: now, setup: .off)
        #expect(off.title == "DisplayLink Manager выключен" && off.callToAction == StatusCallToAction(title: "Запустить DisplayLink Manager", command: .startDisplayLink))
        let dark = StatusPresenter.present(.idle, now: now, setup: .noPicture)
        #expect(dark.title == "Монитор через DisplayLink не включился" && dark.subtitle == "Разрешите DisplayLink Manager запись экрана")
        #expect(dark.callToAction == StatusCallToAction(title: "Открыть настройки", command: .openScreenRecordingSettings))
        for item in [missing, opened, off, dark] {
            #expect(item.tone == .attention && item.glyph.badge == .symbol("exclamationmark"))
            #expect(item.callToAction?.isCoveredByMainButtons == false, "кнопка видна под состоянием — её не делают «Запомнить» и «Вернуть»")
        }
    }

    @Test("Шаг настройки важнее спокойных состояний, «не запомнено», «нужен доступ» и ожидания; уступает работе, «стоят не так» и сбоям")
    func priority() {
        for status in [RestoreStatus.idle, .paused, .applied(at: nil), .noProfile, .needsPermission(.notGranted),
                       .assembling(have: 3, want: 4, since: now), .incompleteSet(have: 3, want: 4),
                       .partial(placed: 1, total: 2, reasons: [])] {
            #expect(StatusPresenter.present(status, now: now, setup: .notInstalled).title == "Нужен DisplayLink Manager", "\(status)")
        }
        for status in [RestoreStatus.settling, .restoring(done: 1, total: 3), .layoutDiffers(changes: 1), .failed(.storeCorrupt)] {
            #expect(StatusPresenter.present(status, now: now, setup: .notInstalled).title != "Нужен DisplayLink Manager", "\(status)")
        }
        let named = StatusPresenter.MissingScreen(name: "TriFold-R", viaDisplayLink: true, displayLinkOff: true)
        let waiting = StatusPresenter.present(.assembling(have: 3, want: 4, since: now), now: now, missing: named, setup: .off)
        #expect(waiting.title == "Ждём TriFold-R · 0 с", "кого ждём, известно — «выключен» скажет само ожидание, по имени")
        #expect(waiting.callToAction?.command == .startDisplayLink)
    }

    // MARK: Модель

    @Test("Шаг считается по холсту: адаптера нет — ничего; не установлен; выключен; запущен — пусто, пока не прошло 30 с без монитора")
    func modelSteps() async {
        let rig = ModelRig()
        rig.displays.monitors = canvas(installed: false, running: false)
        await rig.start()
        #expect(rig.model.displayLinkSetup == .notInstalled)
        #expect(rig.model.presentation.title == "Нужен DisplayLink Manager")

        rig.displays.monitors = canvas(installed: true, running: false)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == .off)

        rig.displays.monitors = canvas(installed: true, running: true)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == nil, "только что запустился — монитору нужно время")
        await rig.time.advance(31)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == .noPicture, "30 с без монитора — подсказка про запись экрана")
        #expect(rig.model.presentation.callToAction?.command == .openScreenRecordingSettings)

        rig.displays.monitors = canvas(installed: true, running: true, rightShown: true)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == nil, "монитор показался — шагов нет")

        rig.displays.monitors = canvas(installed: true, running: true)
        await rig.model.reloadCanvas()
        await rig.time.advance(60)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == nil, "монитор уже показывался — разрешение есть, пропажа — провод или сон, а не настройка")

        var noAdapter = canvas(installed: false, running: false)
        noAdapter.displayLink?.adapterConnected = false
        rig.displays.monitors = noAdapter
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == nil, "DisplayLink не подключён — человеку без него ничего не предлагаем")
        rig.model.stop()
    }

    @Test("«Установить» настоящим нажатием: одно скачивание, на кнопке «Скачиваю… 50 %», потом «Пройдите шаги установщика»; прошли — следующий шаг")
    func installFlow() async {
        let rig = ModelRig()
        rig.displays.monitors = canvas(installed: false, running: false)
        let gate = Gate()
        rig.displays.installDisplayLinkGate = gate
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(400)
        #expect(rig.model.systemBanner?.primary?.command == .installDisplayLink)
        #expect(await window.click("banner.primary"), "кнопка — в полосе над профилями")
        #expect(await eventually { rig.model.activity == .installingDisplayLink && rig.model.displayLinkDownload == 0.5 })
        let action = try? #require(rig.model.systemBanner?.primary)
        #expect(action.map(rig.model.callToActionTitle) == "Скачиваю… 50 %", "сколько скачано — на кнопке")
        #expect(await window.click("banner.primary"))
        await gate.open()
        await rig.model.waitForActions()
        #expect(rig.displays.calls.filter { $0 == .installDisplayLink }.count == 1, "второе нажатие посреди скачивания ничего не запускает")
        #expect(rig.model.banner?.text == "Установщик DisplayLink Manager открыт — пройдите его шаги", "\(rig.model.banner as Any)")
        #expect(rig.model.displayLinkSetup == .installerOpened && rig.model.presentation.title == "Установите DisplayLink Manager")
        #expect(rig.model.displayLinkDownload == nil && rig.model.activity == nil)

        rig.displays.displayLinkInstalled = true
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == .off, "установили — следующий шаг: запустить")
    }

    @Test("Скачать не вышло — итог говорит, что открыта страница загрузок; нет интернета — почему; шаг остаётся «Установить»")
    func installFailures() async {
        let rig = ModelRig()
        rig.displays.monitors = canvas(installed: false, running: false)
        await rig.start()
        rig.displays.installDisplayLinkResult = .refused("не получилось скачать — открыла страницу DisplayLink, скачайте оттуда")
        await rig.model.run(.installDisplayLink)
        #expect(rig.model.banner?.text == "Не получилось скачать — открыла страницу DisplayLink, скачайте оттуда" && rig.model.banner?.tone == .attention)
        #expect(rig.model.displayLinkSetup == .notInstalled)
        rig.displays.installDisplayLinkResult = .failed("нет интернета — подключитесь и нажмите ещё раз")
        await rig.model.run(.installDisplayLink)
        #expect(rig.model.banner?.text == "Нет интернета — подключитесь и нажмите ещё раз" && rig.model.banner?.tone == .bad)
        rig.displays.installDisplayLinkResult = .done()
        rig.displays.displayLinkInstalled = true
        await rig.model.reloadCanvas()
        let calls = rig.displays.calls.filter { $0 == .installDisplayLink }.count
        await rig.model.run(.installDisplayLink)
        #expect(rig.displays.calls.filter { $0 == .installDisplayLink }.count == calls, "уже установлен — скачивать нечего")
        rig.model.stop()
    }

    @Test("Внешний монитор с неизвестным подключением — им может быть монитор через DisplayLink: подсказку про запись экрана не даём")
    func unknownLinkSuppressesHint() async {
        let rig = ModelRig()
        var shown = canvas(installed: true, running: true, rightShown: true)
        for index in shown.monitors.indices where shown.monitors[index].slot == MonitorFixtures.right { shown.monitors[index].link = .unknown }
        rig.displays.monitors = shown
        await rig.start()
        await rig.time.advance(60)
        await rig.model.reloadCanvas()
        #expect(rig.model.displayLinkSetup == nil)
        rig.model.stop()
    }

    @Test("«Открыть настройки» и «Убрать…» значка DisplayLink Manager открывают нужные разделы «Системных настроек» — по нажатию, по разу")
    func settingsLinks() async {
        let rig = ModelRig()
        var opened: [URL] = []
        rig.model.openSystemSettings = { opened.append($0) }
        await rig.start()
        rig.model.perform(.openScreenRecordingSettings)
        rig.model.perform(.openMenuBarSettings)
        #expect(opened == [SystemSettingsLinks.screenRecording, SystemSettingsLinks.menuBar])
        #expect(SystemSettingsLinks.screenRecording.absoluteString.hasSuffix("Privacy_ScreenCapture"))
        #expect(SystemSettingsLinks.menuBar.absoluteString.contains("ControlCenter-Settings"), "в macOS 26 «Строка меню» — бывший «Пункт управления»")
        rig.model.stop()
    }

    @Test("В «Настройках» строка «Значок DisplayLink Manager» — только когда он установлен; «Убрать…» нажимается настоящим щелчком")
    func iconRow() async {
        let rig = ModelRig()
        var opened: [URL] = []
        rig.model.openSystemSettings = { opened.append($0) }
        rig.displays.monitors = canvas(installed: true, running: true, rightShown: true)
        await rig.start()
        let window = stage(rig)
        defer { window.close(); rig.model.stop() }
        await window.settle(300)
        #expect(await window.click("toolbar.pane.settings"))
        await window.settle(400)
        #expect(await window.click("settings.displayLinkIcon"))
        #expect(await eventually { opened == [SystemSettingsLinks.menuBar] })

        rig.displays.monitors = MonitorFixtures.completeSet
        rig.displays.monitors.displayLink = nil
        await rig.model.reloadCanvas()
        await window.settle(400)
        #expect(window.frames.frame("settings.displayLinkIcon") == nil, "DisplayLink Manager не установлен — строки нет")
    }
}
