import AppKit
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Monitor — программа в строке меню, которая возвращает расстановку экранов и окон. Оболочка нарочно тонкая:
// только сцены. Всё остальное — в пакете MonitorKit (там же тесты и листы состояний).
//
//   • Из строки меню открывается панель (`MenuBarExtra` со стилем `.window`): состояние крупно, макет стола, профили, «Запомнить» и
//     «Вернуть», «Возвращать после сна», яркость. Её открывает нажатие владельца на значок; сама программа фокус не берёт.
//   • Окно одно (сцена `Window`) и не открывается само: ни при запуске (`.suppressed`), ни при восстановлении
//     сеанса (`.disabled`). Открывает его только владелец — кнопкой в панели или повторным запуском программы. Окно — стекло до
//     самого верха, шапка — системная полоса инструментов, правая панель — системная боковая (`MainWindow`).
//   • Сцены `Settings` нет: настройки открываются в окне справа.
//
// ⛔ Программа никогда не выхватывает фокус сама. Единственное место, где она выходит на передний план, —
// `OwnerAction.bringForward()` (MonitorFeatures); зовётся из нажатий владельца и из повторного запуска, за этим следит
// scripts/lint.sh. За этим Mac работает человек.
// ═══════════════════════════════════════════════════════════════════════════════

struct MonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = LiveFactory.model()

    var body: some Scene {
        MenuBarExtra {
            MenuPopover(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Window(LiveFactory.displayName, id: MainWindow.sceneID) {
            MainWindow(model: model)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        // Шапка — системная полоса инструментов в строке светофора: имя рисует сама страница (слово «pano»), заголовок окна не нужен.
        .windowToolbarStyle(.unified(showsTitle: false))
        // Состояние, профили, макет стола и модули четырёх мониторов видны сразу, без прокрутки; с правой панелью страница ужимается до
        // своего минимума (`MainWindow.pageMinWidth`).
        .defaultSize(width: 1120, height: 980)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Выход отложен до итога проверки записи (см. `applicationShouldTerminate`).
    private var waitingForQuit = false

    /// Программа живёт в строке меню: закрытие последнего окна её не завершает.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Слежение за экранами и окнами работает с первого запуска: запись событий (ступень L0) и координаторы в режиме
        // тени. Автовосстановление выключено, пока владелец не включит его; ничего не меняется без его решения.
        LiveFactory.runtime().start()
    }

    /// Выход посреди проверки записи раскладки оставил бы экраны переставленными (возврат делает сама проверка в конце, ~25 с):
    /// пока она идёт, системе отвечаем «подожди». Так же устроены «Выйти», «Перезапустить» и выход из системы — все идут сюда.
    /// Скорость курсора выше максимума уходит вместе с программой: пока она стоит в системе, выход ждёт её возврата (секунды).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = LiveFactory.model()
        guard QuitGate.mustWait(model) || model.pointerSpeedNeedsCleanup else { return .terminateNow }
        // Повторная просьба выйти, пока ждём, второго ответа системе не заводит: ответ один.
        if !waitingForQuit {
            waitingForQuit = true
            Task { @MainActor in
                await QuitGate.waitUntilSafe(model: model)
                await model.stopPointerSpeed()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        LiveFactory.runtime().stop()
    }

    /// Повторный запуск уже работающей программы (двойной щелчок по ней в Finder, `open`, Spotlight): значок в строке
    /// меню может спрятаться за вырез экрана, и это единственный способ достучаться до окна. Это просьба владельца,
    /// поэтому окно открывается и выходит вперёд — через ту же команду, что и пункт меню «Открыть окно».
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        LiveFactory.model().perform(.openWindow(nil))
        return true
    }
}
