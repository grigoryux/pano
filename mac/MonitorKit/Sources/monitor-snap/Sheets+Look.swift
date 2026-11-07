import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы вида: рабочие столы на карточке экрана во всех состояниях, шапка окна, логотип и значок программы, словарь значков.
// ═══════════════════════════════════════════════════════════════════════════════

@MainActor
func lookSheets() -> [Sheet] {
    desktopSheets() + [headerSheet(), brandSheet(), iconSheet()]
}

// MARK: - Рабочие столы

@MainActor
private func desktopSheets() -> [Sheet] {
    let fixture = MonitorFixtures.desks()
    let monitors = Dictionary(uniqueKeysWithValues: MonitorFixtures.monitors().map { ($0.slot, $0) })
    let apps = MonitorFixtures.Apps.self
    let many = ScreenDesktops(slot: MonitorFixtures.laptop, desktops: (1...8).map { number in
        DesktopOnScreen(
            id: "8\(number)", kind: .regular(number: number), isCurrent: number == 3,
            apps: number.isMultiple(of: 2) ? [AppOnScreen(bundleID: apps.safari), AppOnScreen(bundleID: apps.notes)] : [])
    })
    let everywhere = ScreenDesktops(
        slot: MonitorFixtures.middle,
        desktops: fixture.screen(for: MonitorFixtures.middle)?.desktops ?? [],
        everywhere: [AppOnScreen(bundleID: apps.music)]
    )
    let approximate = ScreenDesktops(
        slot: MonitorFixtures.right,
        desktops: fixture.screen(for: MonitorFixtures.right)?.desktops ?? [],
        unknown: [AppOnScreen(bundleID: apps.mail), AppOnScreen(bundleID: apps.messages, windows: 2)]
    )
    let unknownDesks = ScreenDesktops(
        slot: MonitorFixtures.left,
        desktops: [DesktopOnScreen(id: "now.левая", kind: .regular(number: nil), isCurrent: true,
                                   apps: [AppOnScreen(bundleID: apps.terminal), AppOnScreen(bundleID: apps.preview)])],
        unknown: [AppOnScreen(bundleID: apps.textEdit, windows: 2)]
    )
    var shared = fixture.screen(for: MonitorFixtures.left) ?? ScreenDesktops(slot: MonitorFixtures.left)
    shared.sharedAcrossScreens = true
    let cases: [(String, CanvasMonitor?, ScreenDesktops?)] = [
        ("1 · четыре стола: пустой, во весь экран; открыт первый", monitors[MonitorFixtures.laptop], fixture.screen(for: MonitorFixtures.laptop)),
        ("2 · два стола", monitors[MonitorFixtures.left], fixture.screen(for: MonitorFixtures.left)),
        ("3 · окно на всех столах экрана", monitors[MonitorFixtures.middle], everywhere),
        ("4 · стол части окон неизвестен (столы по файлу системы)", monitors[MonitorFixtures.right], approximate),
        ("5 · столов не знаем: «сейчас на экране» и «где-то ещё»", monitors[MonitorFixtures.left], unknownDesks),
        ("6 · столы общие для всех экранов", monitors[MonitorFixtures.left], shared),
        ("7 · восемь столов: шесть строк и «и ещё 2 стола»", monitors[MonitorFixtures.laptop], many),
        ("8 · экран не подключён", monitors[MonitorFixtures.right].map { var m = $0; m.presence = .ghost(waitingSince: nil); return m }, nil),
    ]
    return [
        Sheet(
            name: "desktops-states", width: 1240,
            view: AnyView(
                SheetFrame(title: "Рабочие столы на карточке экрана", subtitle: "У каждого экрана macOS свои столы: по порядку Mission Control, открытый залит цветом акцента, строка показывает стол на плитке") {
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(chunked(cases, by: 4), id: \.first?.0) { row in
                            HStack(alignment: .top, spacing: 20) {
                                ForEach(row, id: \.0) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        CellLabel(text: item.0)
                                            .frame(width: 270, alignment: .leading)
                                            .lineLimit(2)
                                        if let monitor = item.1 {
                                            ScreenCard(
                                                model: AppModel.showcase { values in values.canvas.desks = fixture }.withSystemIcons(),
                                                monitor: monitor, desktops: item.2
                                            )
                                            .frame(width: 270)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                    .background(StaticWindowGlass(amount: 0.55).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)))
                }
            )
        ),
    ]
}

// MARK: - Шапка окна

@MainActor
private func headerSheet() -> Sheet {
    // «Вторая» нового набора (после переноса) ставится нажатием: на ней «…», остальные капсулы и «+» погашены.
    let busy = AppModel.showcase {
        $0.newMonitors(.carried)
        $0.activity = .applyingArrangement
        $0.applyingArrangement = ArrangementApply(id: MonitorFixtures.carriedArrangements()[1].id, kind: .switching)
    }
    let crowded = AppModel.showcase {
        $0.permission = .notGranted
        $0.installedUpdate = InstalledUpdate(version: "0.1.0 (75)")
    }
    let cases: [(String, AppModel, CGFloat)] = [
        ("1 · обычный день: «pano», капсулы расстановок, значок прав, капсула «Расстановки · Настройки»", AppModel.showcase { _ in }, 1100),
        ("2 · нужен доступ: оранжевая кнопка с подписью", AppModel.showcase { $0.permission = .notGranted }, 1100),
        ("3 · поставлена новая сборка: «Перезапустить»", AppModel.showcase { $0.installedUpdate = InstalledUpdate(version: "0.1.0 (75)") }, 1100),
        ("4 · открыты настройки: значок отмечен", AppModel.showcase { $0.pane = .settings }, 1100),
        ("5 · шесть расстановок, выбранная — с длинным именем", AppModel.showcase { $0.manyArrangements() }, 1100),
        ("6 · новые мониторы: расстановки прежних — пунктиром, без «+»", AppModel.showcase { $0.newMonitors(.carry) }, 1100),
        ("7 · узкое окно 660 pt", AppModel.showcase { _ in }, 660),
        ("8 · узкое окно 660 pt, шесть расстановок: выбранная и «+N»", AppModel.showcase { $0.manyArrangements() }, 660),
        ("9 · узкое окно 660 pt, новые мониторы", AppModel.showcase { $0.newMonitors(.carry) }, 660),
        ("10 · второй вход TriFold-M не решён: расстановки прежних — пунктиром и погашены («Сначала решите про второй вход TriFold-M»)",
         AppModel.showcase { $0.newMonitors(.duplicate) }, 1100),
        ("11 · расстановки перенесены, ставится «Вторая»: на ней «…», остальные и «+» погашены", busy, 1100),
        ("12 · расстановок нет ни у этих мониторов, ни у прежних: «+ Новая расстановка»", AppModel.showcase { $0.noArrangements() }, 1100),
        ("13 · узкое окно 660 pt, «Нужен доступ» и «Перезапустить»: капсулам места нет — полосы нет, значок «Расстановки» справа остаётся",
         crowded, 660),
        ("14 · узкое окно 660 pt, ставится «Вторая»", busy, 660),
    ]
    return Sheet(
        name: "header-states", width: 1180,
        view: AnyView(
            SheetFrame(title: "Шапка окна · строка светофора", subtitle: "В программе это системная полоса инструментов: стекло кнопок рисует macOS. Здесь — её рисованная копия (та же, что в тестах нажатий)") {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(cases, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            CellLabel(text: item.0)
                            WindowHeaderRow(model: item.1)
                                .frame(width: item.2)
                                .background(StaticWindowGlass(amount: item.1.settings.windowGlass))
                                .overlay(alignment: .leading) {
                                    HStack(spacing: 8) {
                                        Circle().fill(Color(hex: 0xFF5F57)).frame(width: 12, height: 12)
                                        Circle().fill(Color(hex: 0xFEBC2E)).frame(width: 12, height: 12)
                                        Circle().fill(Color(hex: 0x28C840)).frame(width: 12, height: 12)
                                    }
                                    .padding(.leading, 20)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                }
            }
        )
    )
}

// MARK: - Логотип и значок программы

@MainActor
private func brandSheet() -> Sheet {
    let iconDir = root.appending(path: "mac/App/Assets.xcassets/AppIcon.appiconset")
    let sizes: [(String, String, CGFloat)] = [
        ("512", "icon_512x512@1x.png", 256), ("128", "icon_128x128@2x.png", 128), ("64", "icon_32x32@2x.png", 64),
        ("32", "icon_32x32@1x.png", 32), ("16", "icon_16x16@1x.png", 16),
    ]
    return Sheet(
        name: "brand", width: 1180,
        view: AnyView(
            SheetFrame(title: "Логотип и значок программы", subtitle: "Слово «pano» из файла владельца без перерисовки; значок — «p» из того же файла на ровной тёмной плитке. Ни одного градиента") {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .bottom, spacing: 40) {
                        ForEach([48.0, 24.0, 14.0, 12.0], id: \.self) { height in
                            // Подпись ниже хвоста «p» (выносной элемент уходит под строчные примерно на треть их высоты).
                            VStack(alignment: .leading, spacing: 10 + height * 0.4) {
                                PanoWordmark(xHeight: height)
                                CellLabel(text: "строчные \(Int(height)) pt")
                            }
                        }
                    }
                    HStack(alignment: .bottom, spacing: 30) {
                        ForEach(sizes, id: \.0) { item in
                            VStack(spacing: 8) {
                                if let image = NSImage(contentsOf: iconDir.appending(path: item.1)) {
                                    Image(nsImage: image).resizable().interpolation(.high).frame(width: item.2, height: item.2)
                                }
                                CellLabel(text: item.0)
                            }
                        }
                    }
                }
            }
        )
    )
}

// MARK: - Словарь значков

@MainActor
private func iconSheet() -> Sheet {
    let entries: [(String, String)] = [
        ("Запомнить", PanoIcon.remember), ("Вернуть", PanoIcon.restore), ("Отменить", PanoIcon.undo),
        ("Что изменится", PanoIcon.preview), ("Расстановки", PanoIcon.profiles),
        ("Настройки", PanoIcon.settings), ("Права", PanoIcon.access), ("Открыть окно", PanoIcon.openWindow),
        ("Выйти", PanoIcon.quit), ("Яркость", PanoIcon.brightnessHigh), ("Встроенный экран", PanoIcon.builtInDisplay),
        ("Внешний монитор", PanoIcon.externalDisplay), ("Во весь экран", PanoIcon.fullScreen), ("Перезапустить", PanoIcon.relaunch),
        ("Разрешение", PanoIcon.resolution), ("DisplayLink", PanoIcon.displayLink), ("Второй вход", PanoIcon.duplicate),
    ]
    return Sheet(
        name: "icons", width: 1180,
        view: AnyView(
            SheetFrame(title: "Словарь значков", subtitle: "Один знак — одно значение; «Вернуть» и «Отменить» — разные стрелки; «Права» — знак Универсального доступа") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(200), spacing: 16, alignment: .leading), count: 5), alignment: .leading, spacing: 18) {
                    ForEach(entries, id: \.0) { entry in
                        HStack(spacing: 12) {
                            Image(systemName: entry.1)
                                .font(.system(size: 20, weight: .regular))
                                .frame(width: 32, height: 32)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.0).font(.system(size: 13, weight: .medium))
                                Text(entry.1).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        )
    )
}

private extension AppModel {
    /// Настоящие значки приложений из системы (листы ставят их себе сами).
    func withSystemIcons() -> AppModel {
        icons = SystemAppIcons()
        return self
    }
}
