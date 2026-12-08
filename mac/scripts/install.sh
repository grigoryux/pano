#!/usr/bin/env bash
# Сборка и установка PANO в /Applications/PANO.app (исполняемый файл внутри — Monitor, идентификатор agency.uxcode.monitor).
#
#   mac/scripts/install.sh            # собрать Release, проверить подпись, поставить
#   mac/scripts/install.sh --wait     # если программа запущена — ждать её закрытия (до 2 часов)
#   mac/scripts/install.sh --now      # поставить сразу и при запущенной: она работает по-старому до перезапуска
#                                     # (в меню появится «Перезапустить»)
#
# Программу НЕ запускает и запущенную не закрывает: значок в строке меню появляется только тогда, когда
# владелец сам откроет программу. Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код>. Собранная программа копируется во
# временную папку сразу после сборки, до ожидания: что бы ни происходило потом в папке сборки, ставится именно
# эта копия.
#
# Программа живёт в строке меню постоянно, поэтому `--wait` (ждать, пока владелец нажмёт ⌘Q) подходит плохо:
# обычный путь — `--now`, а запущенная копия сама заметит подмену файла и предложит «Перезапустить».
#
# Имя. До 20.10.2026 программа ставилась как Monitor.app; теперь она называется PANO. Это та же программа (тот же идентификатор
# пакета, а значит и выданное право «Универсальный доступ»), поэтому прежняя копия под старым именем убирается, как только из неё
# вышли. Запущенную прежнюю копию скрипт не закрывает: владелец сам выходит из неё и открывает PANO (вторая копия при работающей
# первой тут же уходит сама, см. SingleInstance).
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APPNAME="PANO"
TARGET="/Applications/$APPNAME.app"
# Исполняемый файл и папка сборки называются по-прежнему Monitor: имя файла входит в требование подписи и пути данных.
EXECUTABLE="Monitor"
LEGACY="/Applications/$EXECUTABLE.app"
BUNDLE_ID="agency.uxcode.monitor"
code=1
finish() {
  [ -n "${STAGE:-}" ] && rm -rf "$STAGE"
  echo "TRUE_EXIT=$code"
  exit "$code"
}
trap finish EXIT

# Чужую программу с тем же именем не трогаем: заменяем только свою (тот же идентификатор пакета).
if [ -e "$TARGET" ]; then
  EXISTING_ID="$(defaults read "$TARGET/Contents/Info" CFBundleIdentifier 2> /dev/null || true)"
  if [ "$EXISTING_ID" != "$BUNDLE_ID" ]; then
    echo "$TARGET — другая программа (${EXISTING_ID:-без идентификатора}), не трогаю: уберите или переименуйте её сами"
    echo "$TARGET is a different app (${EXISTING_ID:-no bundle id}), not touching it: move it away first"
    code=1
    exit 1
  fi
fi

# Прежний результат сборки убираем: так в установку не попадёт устаревшая копия, если сборка не обновила файл.
APP="$MAC/.build/DerivedData/Build/Products/Release/$EXECUTABLE.app"
rm -rf "$APP" "$APP.dSYM"
CONFIGURATION=Release bash "$MAC/scripts/build.sh" | tail -6
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
  echo "сборка красная — не ставлю"
  code=1
  exit 1
fi

# Свою копию забираем сразу, ДО ожидания.
find -H /tmp -maxdepth 1 -name 'monitor-install.*' -mmin +1440 -exec rm -rf {} + 2> /dev/null
STAGE="$(mktemp -d /tmp/monitor-install.XXXXXX)"
ditto "$APP" "$STAGE/$APPNAME.app"
if ! codesign --verify --strict --deep "$STAGE/$APPNAME.app"; then
  echo "подпись копии не проходит проверку"
  code=1
  exit 1
fi

MODE="${1:-}"
running() { pgrep -f "$TARGET/Contents/MacOS/$EXECUTABLE" > /dev/null 2>&1; }
if running; then
  if [ "$MODE" = "--wait" ]; then
    echo "программа запущена — жду, пока её закроют"
    for _ in $(seq 1 720); do running || break; sleep 10; done
  fi
  if running && [ "$MODE" != "--now" ]; then
    echo "программа запущена — новую версию поставлю после её закрытия (запустите с --wait или --now)"
    code=2
    exit 2
  fi
fi

# Старые копии, из которых уже ничего не запущено, — убрать (их кладёт сюда установка при запущенной программе; до переименования
# они назывались по-старому).
for old in "/Applications/.$APPNAME.old"*.app "/Applications/.$EXECUTABLE.old"*.app; do
  [ -e "$old" ] || continue
  lsof -a -c "$EXECUTABLE" -t "$old/Contents/MacOS/$EXECUTABLE" > /dev/null 2>&1 || rm -rf "$old"
done

RESTART=0
if running; then
  # Запущенная копия работает по-старому до перезапуска; новую кладём рядом и меняем местами одним
  # переименованием. Старую НЕ стираем: у запущенной программы должен остаться свой файл на диске.
  NEXT="/Applications/.$APPNAME.next.app"
  OLD="/Applications/.$APPNAME.old-$(date +%Y%m%d-%H%M%S).app"
  rm -rf "$NEXT"
  ditto "$STAGE/$APPNAME.app" "$NEXT"
  mv "$TARGET" "$OLD" && mv "$NEXT" "$TARGET"
  # Из перенесённой копии ничего не запущено (программа работает из ещё более старой) — убрать сразу.
  lsof -a -c "$EXECUTABLE" -t "$OLD/Contents/MacOS/$EXECUTABLE" > /dev/null 2>&1 || rm -rf "$OLD"
  RESTART=1
else
  rm -rf "$TARGET"
  ditto "$STAGE/$APPNAME.app" "$TARGET"
fi
rm -rf "$STAGE"
if ! codesign --verify --strict --deep "$TARGET"; then
  echo "подпись установленной копии не проходит проверку"
  code=1
  exit 1
fi

echo "установлено: $TARGET (версия $(defaults read "$TARGET/Contents/Info" CFBundleShortVersionString), сборка $(defaults read "$TARGET/Contents/Info" CFBundleVersion))"
[ "$RESTART" = 1 ] && echo "программа была запущена — в меню появится «Перезапустить»; новая версия заработает после перезапуска"

# Прежняя копия под старым именем (только наша: идентификатор тот же). Не запущена — убираем; запущена — оставляем и говорим, что делать.
if [ -e "$LEGACY" ] && [ "$(defaults read "$LEGACY/Contents/Info" CFBundleIdentifier 2> /dev/null)" = "$BUNDLE_ID" ]; then
  if pgrep -f "$LEGACY/Contents/MacOS/$EXECUTABLE" > /dev/null 2>&1; then
    echo "прежняя копия $LEGACY ещё запущена: выйдите из неё (значок в строке меню → «Выйти») и откройте PANO; прежняя копия уберётся при следующей установке"
  else
    rm -rf "$LEGACY"
    echo "прежняя копия $LEGACY убрана: программа теперь называется PANO"
  fi
fi
code=0
exit 0
