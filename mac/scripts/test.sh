#!/usr/bin/env bash
# Тесты пакета MonitorKit (без экрана): опознание, стабилизатор, планировщики, хранение, часы, снимки вида.
#
#   mac/scripts/test.sh                              # всё
#   mac/scripts/test.sh --filter MonitorCoreTests
#
# Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код swift test>. Журнал — mac/.build/logs/test.log.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$MAC/scripts/lib.sh"
LOG_DIR="$MAC/.build/logs"
LOG="${MONITOR_TEST_LOG:-$LOG_DIR/test.log}"
mkdir -p "$LOG_DIR"

code=1
finish() {
  release_lock
  echo "TRUE_EXIT=$code"
  exit "$code"
}
trap finish EXIT
acquire_lock || { code=1; exit 1; }

swift test --package-path "$MAC/MonitorKit" "$@" > "$LOG" 2>&1
code=$?
grep -E "Test run with [0-9]+ tests?" "$LOG" | tail -1
grep -E "✘|error:|recorded an issue" "$LOG" | head -40
[ "$code" -ne 0 ] && echo "журнал: $LOG"
exit "$code"
