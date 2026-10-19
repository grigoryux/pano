#!/usr/bin/env bash
# Общее для скриптов Monitor: замок на тяжёлые прогоны (сборки, тесты, снимки).
# Два-три параллельных прогона дают нагрузку 30–50 на 12 ядер, и таймерные тесты падают, поэтому всё тяжёлое идёт
# под одним замком /tmp/monitor-gate.lock (папка с файлом pid). Замок ничей, если хозяин умер, — его снимает следующий.
# Скрипт, взявший замок, выставляет MONITOR_LOCK_HELD=1: вложенные скрипты (gate.sh → test.sh) не ждут сами себя.
#
#   . "$MAC/scripts/lib.sh"; acquire_lock || exit 1; ...; release_lock

LOCK_DIR="${MONITOR_LOCK_DIR:-/tmp/monitor-gate.lock}"
LOCK_OWNED=0

acquire_lock() {
  if [ "${MONITOR_LOCK_HELD:-0}" = 1 ]; then return 0; fi
  local waited=0 announced=0 holder
  until mkdir "$LOCK_DIR" 2> /dev/null; do
    holder="$(cat "$LOCK_DIR/pid" 2> /dev/null || true)"
    if [ -n "$holder" ] && ! kill -0 "$holder" 2> /dev/null; then
      rm -rf "$LOCK_DIR"  # хозяин замка умер — замок ничей
      continue
    fi
    if [ -z "$holder" ] && [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +1 2> /dev/null)" ]; then
      rm -rf "$LOCK_DIR"  # замок без pid дольше минуты: хозяин не успел записаться
      continue
    fi
    if [ "$announced" = 0 ]; then
      echo "жду замок $LOCK_DIR (держит pid ${holder:-?})"
      announced=1
    fi
    if [ "$waited" -ge 3600 ]; then
      echo "замок занят больше часа — не жду"
      return 1
    fi
    sleep 5
    waited=$((waited + 5))
  done
  echo "$$" > "$LOCK_DIR/pid"
  LOCK_OWNED=1
  export MONITOR_LOCK_HELD=1
  return 0
}

release_lock() {
  if [ "$LOCK_OWNED" = 1 ]; then
    rm -rf "$LOCK_DIR"
    LOCK_OWNED=0
  fi
}
