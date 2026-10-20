#!/usr/bin/env bash
# Правила, которые нельзя нарушить незаметно (первый шаг гейта). Только чтение исходников.
#
#   ⛔ Фокус и окна владельца: программа не выхватывает фокус (`activate`) нигде, кроме обработчика клика владельца.
#   ⛔ Приватность: заголовки окон из оконного сервера (`kCGWindowName`) не читаем — заголовки берём через
#      Accessibility, иначе macOS спросит право на запись экрана.
#   ⛔ Закрытые вызовы: `_AXUIElementGetWindow` не используем (окна опознаём открытыми средствами).
#   ⛔ Запись: Accessibility-запись окон — только в MonitorMac/Windows/, запись конфигурации экранов — только
#      в MonitorMac/Displays/. Остальной код (и тесты) ничего на экране и в окнах изменить не может.
#   ⛔ Окна на экране: «вывести окно вперёд» (`orderFront*`, `makeKey*`) — только в обработчике клика владельца
#      (`OwnerAction`) и в слое затемнения (`MonitorMac/Dimming/`, окно без мыши и фокуса, по выбору владельца).
#   ⛔ Области экранов: живой слой и оболочка берут видимые области у ScreenAreaProvider (со строкой меню и Dock), а не
#      целые границы (BoundsDisplayAreas): иначе «сдвинула бы N» в сухом прогоне расходится с настоящим планом.
#   ⛔ Градиентов нет нигде — ни в программе, ни в значке (решение владельца 20.10.2026: «градиенты ненавижу»). Цвет — ровный,
#      по смыслу.
#   ⛔ Системные переключатель, ползунок и стекло — только через обёртки оформления (`NativeControls`, `FloatingGlass`): на листах
#      состояний вместо них рисуются двойники (системные `ImageRenderer` рисует «запрещающим знаком», стекло — пропадает).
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
forbid "запись в окна чужих программ (Accessibility) вне MonitorMac/Windows/" \
  'AXUIElementSetAttributeValue|AXUIElementPerformAction|AXUIElementPostKeyboardEvent' \
  'MonitorKit/Sources/MonitorMac/Windows/'
forbid "вывод окна на экран (orderFront*, makeKey*) вне MonitorFeatures/OwnerAction.swift и MonitorMac/Dimming/" \
  'orderFrontRegardless|orderFront\(|makeKeyAndOrderFront|makeKey\(' \
  'MonitorKit/Sources/MonitorFeatures/OwnerAction\.swift|MonitorKit/Sources/MonitorMac/Dimming/'
forbid "изменение конфигурации экранов вне MonitorMac/Displays/" \
  'CGBeginDisplayConfiguration|CGCompleteDisplayConfiguration|CGConfigureDisplay[A-Za-z]*|CGDisplaySetDisplayMode|CGSetDisplayTransferBy|CGRestorePermanentDisplayConfiguration' \
  'MonitorKit/Sources/MonitorMac/Displays/'
forbid "целые границы экранов (BoundsDisplayAreas) в живом слое и оболочке: сухой прогон и слой окон обязаны видеть строку меню и Dock (ScreenAreaProvider)" \
  'BoundsDisplayAreas' \
  'MonitorKit/Sources/MonitorWindows/|MonitorKit/Tests/'
forbid "градиент (владелец: «градиенты ненавижу»): цвет только ровный, по смыслу" \
  'Gradient|\.gradient\b'
forbid "системные переключатель, ползунок и стекло в обход обёрток (PanoSwitchStyle, PanoSlider, FloatingGlass): на листах состояний они не рисуются" \
  '\bSlider\(|toggleStyle\(\.switch\)|buttonStyle\(\.glass|\.glassEffect\(' \
  'MonitorKit/Sources/MonitorDesign/Components/NativeControls\.swift|MonitorKit/Sources/MonitorDesign/Surface/FloatingGlass\.swift|MonitorKit/Tests/'

if [ "$violations" -eq 0 ]; then
  echo "lint: правил нарушено 0"
else
  echo "lint: нарушено правил: $violations"
fi
echo "TRUE_EXIT=$([ "$violations" -eq 0 ] && echo 0 || echo 1)"
exit "$([ "$violations" -eq 0 ] && echo 0 || echo 1)"
