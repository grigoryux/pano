#!/usr/bin/env bash
# Листы состояний без экрана: статусы, чек-лист прав, холст мониторов, список профилей — в PNG
# (светлая и тёмная тема). Смотреть глазами: <репозиторий>/.context/design/.
#
#   mac/scripts/snapshots.sh            # все листы
#   mac/scripts/snapshots.sh статус     # только листы с этой частью имени
#
# Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код>.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$MAC/scripts/lib.sh"
LOG_DIR="$MAC/.build/logs"
mkdir -p "$LOG_DIR"

code=1
finish() {
  release_lock
  echo "TRUE_EXIT=$code"
  exit "$code"
}
trap finish EXIT
acquire_lock || { code=1; exit 1; }

ARGS=()
[ -n "${1:-}" ] && ARGS=(--only "$1")
swift run --package-path "$MAC/MonitorKit" monitor-snap ${ARGS[@]+"${ARGS[@]}"} > "$LOG_DIR/snapshots.log" 2>&1
code=$?
tail -2 "$LOG_DIR/snapshots.log"
exit "$code"
