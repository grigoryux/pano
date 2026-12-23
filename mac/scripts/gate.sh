#!/usr/bin/env bash
# Гейт Monitor — обязателен после каждой правки исходников.
#
#   0. замок на тяжёлые прогоны (/tmp/monitor-gate.lock): параллельные прогоны ждут друг друга
#   1. lint: фокус, заголовки окон, закрытые вызовы, запись в окна и экраны — только где разрешено
#   2. тесты пакета (опознание, стабилизатор, планировщики, хранение, часы, снимки вида)
#   3. листы состояний рендерятся (PNG без окон)
#   4. Debug-сборка приложения + проверка подписи
#   5. Release-сборка приложения + проверка подписи
#   6. самопроверка собранной программы без окна и без значка (чистая логика во временной папке)
#   7. --smoke-displays: настоящие экраны, только чтение (75 — нет сессии пользователя)
#   8. --smoke-windows: окна глазами Accessibility, только чтение (75 — нет права)
#   9. --dry-run-plan: что сделала бы программа с раскладкой; запись запрещена (75 — нет профиля/сессии)
#  10. --smoke-pointer: скорость курсора на настоящем Mac, только чтение: штатные кривые, узел ввода, ползунки, ступень из штатных кривых
#      строится (75 — нет трекпада или мыши Apple)
#  11. --smoke-wallpapers: обои настоящих мониторов для макета стола, только чтение и только из папок, о которых macOS не спрашивает
#      (75 — нет сессии пользователя)
#  12. --smoke-runtime: сквозная проверка сборки на настоящих экранах и окнах (холст, «Сохранить», «Применить сейчас», окна);
#      применитель и перемещатель отказывают, данные во временной папке (75 — нет сессии пользователя)
#
# Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код>. Код 75 у шага — «пропущено», не красный.
# Экраны, окна, скорость курсора и настройки системы гейт не меняет.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$MAC/scripts/lib.sh"
LOG_DIR="$MAC/.build/logs"
mkdir -p "$LOG_DIR"
failed=0

finish() {
  release_lock
  echo "TRUE_EXIT=$failed"
  exit "$failed"
}
trap finish EXIT
acquire_lock || { failed=1; exit 1; }

step() {
  local name="$1"; shift
  local started=$SECONDS
  "$@" > "$LOG_DIR/gate-$name.log" 2>&1
  local code=$?
  if [ $code -eq 75 ]; then
    # 75 — проверить нельзя не по вине программы (нет сессии пользователя, нет права): не красный.
    printf '%-14s %s (%ss)\n' "$name" "пропущено" "$((SECONDS - started))"
    tail -3 "$LOG_DIR/gate-$name.log"
    return
  fi
  printf '%-14s %s (%ss)\n' "$name" "$([ $code -eq 0 ] && echo ok || echo "КРАСНЫЙ ($code)")" "$((SECONDS - started))"
  if [ $code -ne 0 ]; then
    failed=1
    tail -25 "$LOG_DIR/gate-$name.log"
  fi
}

step lint       bash "$MAC/scripts/lint.sh"
step test       bash "$MAC/scripts/test.sh"
step snapshots  bash "$MAC/scripts/snapshots.sh"
step debug      bash "$MAC/scripts/build.sh"
step release    env CONFIGURATION=Release bash "$MAC/scripts/build.sh"

RELEASE_BIN="$MAC/.build/DerivedData/Build/Products/Release/Monitor.app/Contents/MacOS/Monitor"

selfcheck() {
  local home
  home="$(mktemp -d /tmp/monitor-selfcheck.XXXXXX)"
  # Исполняемый файл запускается напрямую с --self-check: до AppKit дело не доходит, процесс не регистрируется
  # приложением, окна и значка нет. Временный HOME — настоящие данные не трогаются.
  HOME="$home" "$RELEASE_BIN" --self-check
  local code=$?
  rm -rf "$home"
  return $code
}
step selfcheck  selfcheck

smoke() {
  local flag="$1" home code
  home="$(mktemp -d /tmp/monitor-smoke.XXXXXX)"
  # Только чтение: временный HOME, чтобы программа ничего не записала в настоящие папки.
  HOME="$home" "$RELEASE_BIN" "$flag"
  code=$?
  rm -rf "$home"
  return $code
}
step displays   smoke --smoke-displays
step windows    smoke --smoke-windows
step dryrun     smoke --dry-run-plan
step pointer    smoke --smoke-pointer
step wallpapers smoke --smoke-wallpapers
step runtime    smoke --smoke-runtime

exit "$failed"
