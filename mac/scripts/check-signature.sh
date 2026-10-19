#!/usr/bin/env bash
# Проверка подписи готового Monitor.app. Вызывает build.sh; можно и руками:
#   mac/scripts/check-signature.sh <путь к .app> [Debug|Release]
#
# Проверяется:
#   • подпись цела (codesign --verify --strict --deep);
#   • личность — «Apple Development», команда 8GL6222HG3; включён hardened runtime; песочницы нет
#     (Accessibility в песочнице не работает);
#   • требование подписи (designated requirement) в точности такое, как в signing/requirement-<конфигурация>.txt.
#     Право «Универсальный доступ» macOS хранит вместе с требованием. По умолчанию Xcode строит требование по
#     CN сертификата, а в CN сидит UID сертификата и он меняется при продлении (текущий действует до 03.07.2027):
#     право слетело бы, а переключатель в настройках остался бы включённым. Поэтому требование задано по команде
#     (project.yml → OTHER_CODE_SIGN_FLAGS) и сверяется здесь. Менять файлы signing/ можно только осознанно:
#     после этого выданное право придётся выдать заново;
#   • срок листового сертификата: меньше 60 дней — предупреждение, меньше 14 — провал (не сам по себе сбросит
#     право, но при просроченном сертификате сборка перестаёт подписываться).
#
# Код 0 — подпись та. Печатает причину и выходит с 1 при любом расхождении.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:?путь к .app}"
CONFIGURATION="${2:-Debug}"
REQUIREMENT_FILE="$MAC/signing/requirement-$CONFIGURATION.txt"
TMP="$(mktemp -d /tmp/monitor-sign.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "ПОДПИСЬ: $*"
  exit 1
}

if ! codesign --verify --strict --deep "$APP" > "$TMP/verify.log" 2>&1; then
  cat "$TMP/verify.log"
  fail "не проходит проверку"
fi

DETAILS="$(codesign -dv --verbose=2 "$APP" 2>&1)"
AUTHORITY="$(printf '%s\n' "$DETAILS" | sed -n 's/^Authority=//p' | head -1)"
TEAM="$(printf '%s\n' "$DETAILS" | sed -n 's/^TeamIdentifier=//p' | head -1)"
FLAGS="$(printf '%s\n' "$DETAILS" | sed -n 's/^CodeDirectory.*flags=\([^ ]*\).*/\1/p' | head -1)"
ENTITLEMENTS="$(codesign -d --entitlements - --xml "$APP" 2> /dev/null)"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
echo "SIGNED_BY=${AUTHORITY:-ad-hoc} TEAM=${TEAM:-нет} FLAGS=${FLAGS:-?} ID=$BUNDLE_ID"

if [[ "$AUTHORITY" != Apple\ Development* ]] || [ "$TEAM" != "8GL6222HG3" ]; then
  fail "ожидалась «Apple Development» команды 8GL6222HG3, получено «${AUTHORITY:-ad-hoc}» / ${TEAM:-нет}"
fi
[[ "$FLAGS" == *runtime* ]] || fail "нет hardened runtime"
if grep -q "com.apple.security.app-sandbox" <<< "$ENTITLEMENTS"; then
  fail "песочница включена — Accessibility в ней не работает"
fi

# Вложенного кода (отладочных библиотек Xcode) быть не должно: он подписывается теми же флагами и не проходит
# проверку требования, которое называет идентификатор программы.
NESTED="$(find "$APP/Contents" -type f \( -name '*.dylib' -o -name '*.framework' -o -name '*.xpc' \) 2> /dev/null | head -3)"
[ -z "$NESTED" ] || fail "в пакете вложенный код (ENABLE_DEBUG_DYLIB должен быть NO): $NESTED"

# Требование подписи и листовой сертификат.
DR="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p' | head -1)"
( cd "$TMP" && codesign -d --extract-certificates "$APP" > /dev/null 2>&1 )
CN=""
NOT_AFTER=""
if [ -f "$TMP/codesign0" ]; then
  CN="$(openssl x509 -inform DER -in "$TMP/codesign0" -noout -subject -nameopt multiline,-esc_msb 2> /dev/null | sed -n 's/^ *commonName *= *//p')"
  NOT_AFTER="$(openssl x509 -inform DER -in "$TMP/codesign0" -noout -enddate 2> /dev/null | sed 's/^notAfter=//')"
fi
echo "ТРЕБОВАНИЕ: $DR"
echo "СЕРТИФИКАТ: ${CN:-?} до ${NOT_AFTER:-?}"
[ -n "$DR" ] || fail "не удалось прочитать требование подписи"

[ -f "$REQUIREMENT_FILE" ] || fail "нет $REQUIREMENT_FILE — эталон требования не записан"
EXPECT_DR="$(sed -n 's/^designated => //p' "$REQUIREMENT_FILE" | head -1)"
if [ "$DR" != "$EXPECT_DR" ]; then
  echo "ожидалось: $EXPECT_DR"
  fail "требование подписи не совпало с signing/requirement-$CONFIGURATION.txt — выданное право «Универсальный доступ» сбросится. Если так и задумано, обновите файл и выдайте право заново"
fi

# Срок листового сертификата.
if [ -n "$NOT_AFTER" ]; then
  END="$(date -j -f "%b %e %T %Y %Z" "$NOT_AFTER" +%s 2> /dev/null || echo 0)"
  LEFT_DAYS=$(( (END - $(date +%s)) / 86400 ))
  if [ "$END" -eq 0 ]; then
    echo "ПОДПИСЬ: срок сертификата не разобран («$NOT_AFTER»)"
  elif [ "$LEFT_DAYS" -lt 14 ]; then
    fail "сертификат подписи действует ещё $LEFT_DAYS дн. — пора продлевать (требование по команде право не сбросит)"
  elif [ "$LEFT_DAYS" -lt 60 ]; then
    echo "ПОДПИСЬ: внимание — сертификат действует ещё $LEFT_DAYS дн."
  else
    echo "ПОДПИСЬ: сертификат действует ещё $LEFT_DAYS дн."
  fi
fi

echo "ПОДПИСЬ: ок (Apple Development, 8GL6222HG3, hardened runtime, без песочницы, требование по команде как в signing/)"
exit 0
