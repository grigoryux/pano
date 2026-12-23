import Foundation
import MonitorMac

// Точка входа. Флаги проверок работают без окна, без значка в строке меню и без Dock; экраны, окна и настройки
// системы не меняют — только чтение. Код 75 — «проверить нельзя, и это не вина программы».
//   --self-check       чистая логика собранной программы во временной папке
//   --smoke-displays   какие экраны видит программа, их ключи и набор
//   --smoke-windows    сколько окон видит Accessibility против оконного сервера
//   --dry-run-plan     что программа сделала бы с сохранённой раскладкой; запись запрещена
//   --smoke-pointer    скорость курсора: штатные кривые, узел ввода, выбор ползунков; только чтение
//   --smoke-wallpapers обои мониторов: чьи нашлись, какие можно читать без запроса доступа, прочитались ли; только чтение
//   --record-for <с>   короткий прогон записи событий на настоящих экранах, журнал во временной папке
//   --smoke-runtime    сквозная проверка сборки (экраны, окна, право) на настоящих экранах и окнах; запись запрещена,
//                      данные во временной папке; идёт десятки секунд, в гейт не входит
// Иначе — обычный запуск.
let arguments = CommandLine.arguments
if arguments.contains("--self-check") { exit(SelfChecks.logic()) }
if arguments.contains("--smoke-displays") { exit(SelfChecks.displays()) }
if arguments.contains("--smoke-windows") { exit(SelfChecks.windows()) }
if arguments.contains("--dry-run-plan") { exit(SelfChecks.dryRunPlan()) }
if arguments.contains("--smoke-pointer") { exit(SelfChecks.pointerSpeed()) }
if arguments.contains("--smoke-wallpapers") { exit(WallpaperSmoke.run()) }
if let index = arguments.firstIndex(of: "--record-for"), index + 1 < arguments.count, let seconds = Double(arguments[index + 1]) {
    exit(SelfChecks.recordDisplays(seconds: seconds))
}
if arguments.contains("--smoke-runtime") { exit(RuntimeSmoke.run()) }
// Младшая копия при работающей старшей (прежняя Monitor.app и новая PANO.app) вела бы те же экраны и окна: уходим, значок старшей уже в строке меню.
if SingleInstance.olderCopyIsRunning() { exit(0) }
MonitorApp.main()
