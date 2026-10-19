import Foundation
import MonitorMac

// Точка входа. Флаги проверок работают без окна, без значка в строке меню и без Dock; экраны, окна и настройки
// системы не меняют — только чтение. Код 75 — «проверить нельзя, и это не вина программы».
//   --self-check       чистая логика собранной программы во временной папке
//   --smoke-displays   какие экраны видит программа, их ключи и набор
//   --smoke-windows    сколько окон видит Accessibility против оконного сервера
//   --dry-run-plan     что программа сделала бы с сохранённой раскладкой; запись запрещена
// Иначе — обычный запуск.
let arguments = CommandLine.arguments
if arguments.contains("--self-check") { exit(SelfChecks.logic()) }
if arguments.contains("--smoke-displays") { exit(SelfChecks.displays()) }
if arguments.contains("--smoke-windows") { exit(SelfChecks.windows()) }
if arguments.contains("--dry-run-plan") { exit(SelfChecks.dryRunPlan()) }
MonitorApp.main()
