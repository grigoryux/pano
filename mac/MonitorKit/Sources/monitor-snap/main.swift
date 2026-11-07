import AppKit
import Foundation
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы состояний в PNG — без окон и без экрана владельца.
//
//   swift run --package-path mac/MonitorKit monitor-snap [--out <папка>] [--only <часть имени>]
//
// По умолчанию пишет в `<репозиторий>/.context/design/`. Каждый лист — в светлой и тёмной теме.
//   window-*          окно целиком в характерных состояниях (Сейчас: всё на месте, ждём экраны, нет раскладки, нужен доступ,
//                     «что изменится» (в том числе отказ окон и «сдвигать нечего, но не нашла»), слой не подключён;
//                     провал проверки записи с крестиком; полоса «Перезапустить»; три монитора не подключены — маленькие карточки;
//                     пунктир вытолкнут из-под плитки)
//   window-new-1…3    новый тройной монитор по шагам владельца: второй вход не решён → перенести расстановки → перенесено
//   statuses-*        каждое состояние: значок в строке меню, строка состояния, макет системного меню (statuses-i — новый тройной)
//   menu-last-action  меню со строкой «Последнее действие» и с кнопками, выключенными по занятости слоёв
//   menubar-glyphs    значки строки меню крупно, с двумя состояниями от мониторов (второй вход, перенос расстановок)
//   permissions       четыре состояния чек-листа прав
//   canvas-*          состояния стола (окна открытых столов, неоткрытый стол, «что изменится», нет и ждём экран, второй вход,
//                     пунктир вытолкнут из-под плитки)
//   desktops-states   рабочие столы на карточке экрана во всех состояниях
//   header-states     шапка окна (строка светофора): капсулы расстановок на 1100 и 660 pt — шесть и «+N», прежних мониторов
//                     пунктиром, второй вход не решён, «занято», пусто, полоса свёрнута
//   brand, icons      логотип и значок программы; словарь значков
//   profiles, settings-*   панели окна (расстановки — и с переносом с прежних мониторов)
// ═══════════════════════════════════════════════════════════════════════════════

let arguments = CommandLine.arguments
func argument(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

// main.swift → monitor-snap → Sources → MonitorKit → mac → корень репозитория
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let outDir = URL(fileURLWithPath: argument("--out") ?? root.appending(path: ".context/design").path)
let only = argument("--only")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let sheets: [Sheet] = windowSheets() + statusSheets() + menuSheets() + paneSheets() + lookSheets()

var written = 0
var failed = 0
for sheet in sheets where only == nil || sheet.name.contains(only!) {
    for (scheme, suffix) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
        guard let output = SnapshotRenderer.render(sheet.view, width: sheet.width, scale: sheet.scale, colorScheme: scheme) else {
            print("не нарисовался: \(sheet.name)-\(suffix)")
            failed += 1
            continue
        }
        let file = outDir.appending(path: "\(sheet.name)-\(suffix).png")
        do {
            try output.png.write(to: file)
            written += 1
        } catch {
            print("не записан \(file.path): \(error.localizedDescription)")
            failed += 1
        }
    }
}
print("листов записано: \(written), ошибок: \(failed), папка: \(outDir.path)")
exit(failed == 0 ? 0 : 1)
