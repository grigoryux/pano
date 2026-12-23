#!/usr/bin/env bash
# Правила, которые нельзя нарушить незаметно (первый шаг гейта). Только чтение исходников.
#
#   ⛔ Фокус и окна владельца: программа не выхватывает фокус (`activate`) нигде, кроме обработчика клика владельца.
#   ⛔ Приватность: заголовки окон из оконного сервера (`kCGWindowName`) не читаем — заголовки берём через
#      Accessibility, иначе macOS спросит право на запись экрана.
#   ⛔ Закрытые вызовы: `_AXUIElementGetWindow` не используем (окна опознаём открытыми средствами). Единственное исключение —
#      три функции ЧТЕНИЯ рабочих столов (решение владельца 20.10.2026), только в MonitorMac/Windows/SkyLightSpaces.swift:
#      `dlopen`/`dlsym`, имя библиотеки и имена `SLS…` — только там, и строкой — только эти три имени.
#   ⛔ Запись: Accessibility-запись окон — только в MonitorMac/Windows/, запись конфигурации экранов — только
#      в MonitorMac/Displays/. Остальной код (и тесты) ничего на экране и в окнах изменить не может.
#   ⛔ Скорость курсора: запись в систему (`IOHIDSetCFTypeParameter`, `IOHIDSetAccelerationWithKey`, ключ `UserPointerAccelCurvesKey`), вызов
#      `launchctl` и замена прежней фоновой программы — только в MonitorMac/Pointer/ (решение владельца 29.10.2026). Самопроверки
#      гейта (`--smoke-pointer`) и всё остальное скорость курсора не пишут.
#   ⛔ Окна на экране: «вывести окно вперёд» (`orderFront*`, `makeKey*`) — только в обработчике клика владельца
#      (`OwnerAction`) и в слое затемнения (`MonitorMac/Dimming/`, окно без мыши и фокуса, по выбору владельца).
#   ⛔ Области экранов: живой слой и оболочка берут видимые области у ScreenAreaProvider (со строкой меню и Dock), а не
#      целые границы (BoundsDisplayAreas): иначе «сдвинула бы N» в сухом прогоне расходится с настоящим планом.
#   ⛔ Обои: спросить macOS, какие обои стоят, можно только в Ports/Wallpapers.swift — там белый список папок: чтение из остальных вызвало
#      бы у владельца запрос доступа, — и в самопроверке `--smoke-wallpapers`. Менять обои нельзя нигде.
#   ⛔ Градиентов нет нигде — ни в программе, ни в значке (решение владельца 20.10.2026: «градиенты ненавижу»). Цвет — ровный,
#      по смыслу.
#   ⛔ Системные переключатель, ползунок и стекло — только через обёртки оформления (`NativeControls`, `FloatingGlass`): на листах
#      состояний вместо них рисуются двойники (системные `ImageRenderer` рисует «запрещающим знаком», стекло — пропадает).
#   ⛔ Потолок ожидания набора тестов — `.timeLimit(.hangGuard)`, а не голые минуты: на машинах GitHub (`CI=true`) он втрое больше.
#
# Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код>.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$MAC" || exit 1
violations=0

# forbid <описание> <шаблон ERE> [<допустимый путь (ERE по пути файла)>]
forbid() {
  local what="$1" pattern="$2" allowed="${3:-}" hits
  hits="$(grep -rnE --include='*.swift' "$pattern" App MonitorKit/Sources MonitorKit/Tests scripts 2> /dev/null || true)"
  # Комментарии (строки, начинающиеся с //) не считаются.
  hits="$(printf '%s\n' "$hits" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
  [ -n "$allowed" ] && hits="$(printf '%s\n' "$hits" | grep -vE "^($allowed)" || true)"
  hits="$(printf '%s\n' "$hits" | sed '/^$/d')"
  if [ -n "$hits" ]; then
    echo "ЗАПРЕЩЕНО: $what"
    printf '%s\n' "$hits" | head -20 | sed 's/^/  /'
    violations=$((violations + 1))
  fi
}

forbid "захват фокуса (activate) вне MonitorFeatures/OwnerAction.swift" \
  'NSApp(lication\.shared)?\.activate|\.activate\(|activate\(ignoringOtherApps|NSRunningApplication.*activate' \
  'MonitorKit/Sources/MonitorFeatures/OwnerAction\.swift'
forbid "заголовки окон из оконного сервера (kCGWindowName)" 'kCGWindowName'
forbid "закрытый _AXUIElementGetWindow" '_AXUIElementGetWindow'
# Шаблон `CGS[A-Z]` здесь нельзя: он ловит открытый ключ сеанса `CGSSessionScreenIsLocked` (SelfChecks+Windows.swift).
forbid "закрытые вызовы (только чтение столов в SkyLightSpaces.swift)" 'dlopen|dlsym|SkyLight|\bSLS[A-Z]' \
  'MonitorKit/Sources/MonitorMac/Windows/SkyLightSpaces\.swift'

# В самом SkyLightSpaces.swift: имена функций строкой — только три разрешённых (ничего пишущего), `dlsym` — только с ними,
# `dlopen` — только уже загруженной библиотеки (RTLD_NOLOAD), без загрузки чего-то нового.
spaces_file="MonitorKit/Sources/MonitorMac/Windows/SkyLightSpaces.swift"
if [ -f "$spaces_file" ]; then
  allowed_sls='SLSMainConnectionID|SLSCopyManagedDisplaySpaces|SLSCopySpacesForWindows'
  code="$(grep -nE '.' "$spaces_file" | grep -vE '^[0-9]+:[[:space:]]*//' || true)"
  extra_names="$(printf '%s\n' "$code" | grep -oE '"SLS[A-Za-z0-9_]*"' | grep -vxE "\"($allowed_sls)\"" || true)"
  odd_dlsym="$(printf '%s\n' "$code" | grep -E 'dlsym\(' | grep -vE "dlsym\([^,]+, *\"($allowed_sls)\"\)" || true)"
  odd_dlopen="$(printf '%s\n' "$code" | grep -E 'dlopen\(' | grep -vE 'dlopen\("/System/Library/PrivateFrameworks/SkyLight\.framework/SkyLight", *RTLD_NOLOAD' || true)"
  if [ -n "$extra_names$odd_dlsym$odd_dlopen" ]; then
    echo "ЗАПРЕЩЕНО: в SkyLightSpaces.swift — только три функции чтения столов и только уже загруженная библиотека"
    printf '%s\n' "$extra_names" "$odd_dlsym" "$odd_dlopen" | sed '/^$/d' | head -20 | sed 's/^/  /'
    violations=$((violations + 1))
  fi
fi
forbid "запись в окна чужих программ (Accessibility) вне MonitorMac/Windows/" \
  'AXUIElementSetAttributeValue|AXUIElementPerformAction|AXUIElementPostKeyboardEvent' \
  'MonitorKit/Sources/MonitorMac/Windows/'
forbid "вывод окна на экран (orderFront*, makeKey*) вне MonitorFeatures/OwnerAction.swift и MonitorMac/Dimming/" \
  'orderFrontRegardless|orderFront\(|makeKeyAndOrderFront|makeKey\(' \
  'MonitorKit/Sources/MonitorFeatures/OwnerAction\.swift|MonitorKit/Sources/MonitorMac/Dimming/'
forbid "изменение конфигурации экранов вне MonitorMac/Displays/" \
  'CGBeginDisplayConfiguration|CGCompleteDisplayConfiguration|CGConfigureDisplay[A-Za-z]*|CGDisplaySetDisplayMode|CGSetDisplayTransferBy|CGRestorePermanentDisplayConfiguration' \
  'MonitorKit/Sources/MonitorMac/Displays/'
forbid "запись скорости курсора, launchctl и замена прежней фоновой программы вне MonitorMac/Pointer/ (самопроверки и гейт скорость не пишут)" \
  'IOHIDSetCFTypeParameter|IOHIDSetAccelerationWithKey|UserPointerAccelCurvesKey|/bin/launchctl|\.setCurves\(|\.setAcceleration\(|\.saveRecovery\(|\.retireLegacyAgent\(' \
  'MonitorKit/Sources/MonitorMac/Pointer/|MonitorKit/Tests/MonitorMacTests/(PointerSpeedSessionTests|LegacyPointerAgentTests)\.swift'
forbid "целые границы экранов (BoundsDisplayAreas) в живом слое и оболочке: сухой прогон и слой окон обязаны видеть строку меню и Dock (ScreenAreaProvider)" \
  'BoundsDisplayAreas' \
  'MonitorKit/Sources/MonitorWindows/|MonitorKit/Tests/'
forbid "вопрос macOS об обоях вне Ports/Wallpapers.swift (белый список папок) и самопроверки --smoke-wallpapers" \
  'desktopImageURL|desktopImageOptions' \
  'MonitorKit/Sources/MonitorFeatures/Ports/Wallpapers\.swift|App/WallpaperSmoke\.swift'
forbid "смена обоев владельца" 'setDesktopImageURL'
forbid "градиент (владелец: «градиенты ненавижу»): цвет только ровный, по смыслу" \
  'Gradient|\.gradient\b|CGShading'
forbid "системные переключатель, ползунок, список, поле ввода и стекло в обход обёрток (PanoSwitchStyle, PanoSlider, PanoPopUp, PanoTextField, .panoGlass, FloatingGlass): на листах состояний они не рисуются" \
  '\bSlider\(|toggleStyle\(\.switch\)|SwitchToggleStyle|buttonStyle\(\.glass|Glass(Prominent)?ButtonStyle\(|\.glassEffect\(|GlassEffectContainer|\bNS(Slider|Switch|PopUpButton)\b|\bPicker\(|\bMenu *[({]|\bTextField\(' \
  'MonitorKit/Sources/MonitorDesign/Components/NativeControls\.swift|MonitorKit/Sources/MonitorDesign/Surface/FloatingGlass\.swift|MonitorKit/Tests/'
forbid "потолок набора тестов голыми минутами — нужен .hangGuard (HangGuard.swift): на машинах GitHub он втрое больше, голая минута роняла там независший тест" \
  '\.timeLimit\(\.(minutes|seconds)\('

if [ "$violations" -eq 0 ]; then
  echo "lint: правил нарушено 0"
else
  echo "lint: нарушено правил: $violations"
fi
echo "TRUE_EXIT=$([ "$violations" -eq 0 ] && echo 0 || echo 1)"
exit "$([ "$violations" -eq 0 ] && echo 0 || echo 1)"
