#!/usr/bin/env bash
# Сборка Monitor: XcodeGen → xcodebuild → проверка подписи готового .app.
#
#   mac/scripts/build.sh                          # Debug → MonitorDev.app
#   CONFIGURATION=Release mac/scripts/build.sh    # Release → Monitor.app
#
# Итог — ПОСЛЕДНЯЯ строка TRUE_EXIT=<код>: 0 — xcodebuild прошёл И подпись та («Apple Development», команда
# 8GL6222HG3, hardened runtime, без песочницы, требование совпадает с signing/). Пустая личность подписи дала бы
# зелёную сборку без подписи — поэтому подпись проверяется здесь (scripts/check-signature.sh), а не на веру.
#
# Ключ кабинета Apple по умолчанию НЕ нужен: у Monitor нет прав, требующих профиля обеспечения (ни Связки,
# ни микрофона). Если xcodebuild всё же попросит профиль: MONITOR_ASC=1 — подтянуть ключ кабинета из
# ~/.claude/credentials/apple-asc.env (путь переопределяет MONITOR_ASC_ENV), как в DeskOS.
#
# Без сертификата команды 8GL6222HG3 (сборка из открытого репозитория) — своя подпись, MONITOR_SIGNING:
#   MONITOR_SIGNING=team MONITOR_TEAM_ID=<команда>   свой сертификат «Apple Development»: требование то же, что
#                                                     в signing/, но по своей команде — право «Универсальный доступ»
#                                                     переживает пересборку и продление сертификата;
#   MONITOR_SIGNING=adhoc                            без учётной записи Apple (подпись только для этого Mac): право
#                                                     «Универсальный доступ» придётся выдавать заново после каждой пересборки.
# Без MONITOR_SIGNING сборка ровно прежняя.
#
# Ничего не открывает и не показывает: ни Xcode, ни окна программы.
# Журнал — mac/.build/logs/build-<конфигурация>.log.
set -uo pipefail

MAC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$MAC/scripts/lib.sh"
CONFIGURATION="${CONFIGURATION:-Debug}"
DERIVED="$MAC/.build/DerivedData"
LOG_DIR="$MAC/.build/logs"
LOG="${MONITOR_BUILD_LOG:-$LOG_DIR/build-$CONFIGURATION.log}"
mkdir -p "$LOG_DIR"

code=1
finish() {
  release_lock
  echo "TRUE_EXIT=$code"
  exit "$code"
}
trap finish EXIT
acquire_lock || { code=1; exit 1; }

XCODEGEN="$(command -v xcodegen || true)"
XCODEGEN="${XCODEGEN:-/opt/homebrew/bin/xcodegen}"
if ! "$XCODEGEN" generate --spec "$MAC/project.yml" --project "$MAC" --quiet > "$LOG_DIR/xcodegen.log" 2>&1; then
  cat "$LOG_DIR/xcodegen.log"
  echo "xcodegen не сгенерировал проект"
  code=1
  exit 1
fi

# Номер сборки — число коммитов: в «О программе» видно, та ли версия стоит.
BUILD_NUMBER="$(git -C "$MAC" rev-list --count HEAD 2> /dev/null || echo 1)"

PROVISIONING=()
if [ "${MONITOR_ASC:-0}" = 1 ]; then
  ASC_ENV="${MONITOR_ASC_ENV:-$HOME/.claude/credentials/apple-asc.env}"
  if [ ! -f "$ASC_ENV" ]; then
    echo "нет $ASC_ENV — без ключа кабинета профиль не выпустить"
    code=1
    exit 1
  fi
  # shellcheck disable=SC1090
  set -a; . "$ASC_ENV"; set +a
  PROVISIONING=(
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration
    -authenticationKeyPath "$WC_ASC_KEY_PATH"
    -authenticationKeyID "$WC_ASC_KEY_ID"
    -authenticationKeyIssuerID "$WC_ASC_ISSUER_ID"
  )
fi

# Своя подпись (см. начало файла). Пустой массив не меняет аргументов xcodebuild.
SIGNING=()
case "${MONITOR_SIGNING:-}" in
  "") ;;
  team)
    if ! [[ "${MONITOR_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]]; then
      echo "MONITOR_SIGNING=team: задайте MONITOR_TEAM_ID — десять знаков команды из своего сертификата «Apple Development»"
      echo "MONITOR_SIGNING=team needs MONITOR_TEAM_ID: the 10-character team ID of your Apple Development certificate"
      code=1
      exit 1
    fi
    TEMPLATE="$MAC/signing/requirement-$CONFIGURATION.txt"
    if [ ! -f "$TEMPLATE" ]; then
      echo "нет $TEMPLATE"
      code=1
      exit 1
    fi
    mkdir -p "$MAC/.build/signing"
    sed "s/leaf\[subject\.OU\] = \"[A-Z0-9]*\"/leaf[subject.OU] = \"$MONITOR_TEAM_ID\"/" "$TEMPLATE" \
      > "$MAC/.build/signing/requirement-$CONFIGURATION.txt"
    # Одним аргументом: $(SRCROOT) и $(CONFIGURATION) раскрывает сам xcodebuild, кавычки переживают пробелы в пути.
    SIGNING=(
      DEVELOPMENT_TEAM="$MONITOR_TEAM_ID"
      'OTHER_CODE_SIGN_FLAGS=--requirements "$(SRCROOT)/.build/signing/requirement-$(CONFIGURATION).txt"'
    )
    ;;
  adhoc)
    if [ "${MONITOR_ASC:-0}" = 1 ]; then
      echo "MONITOR_ASC=1 не сочетается с MONITOR_SIGNING=adhoc: подписи для этого Mac профиль не нужен"
      echo "MONITOR_ASC=1 cannot be combined with MONITOR_SIGNING=adhoc"
      code=1
      exit 1
    fi
    # Требование из signing/ здесь вшивать нельзя: подпись без сертификата его не выполнит, и проверка целостности упадёт.
    # Hardened runtime для подписи «-» Xcode сам не включает (замер 08.12.2026: флаги 0x2 вместо 0x10002) — явно.
    SIGNING=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS=--options=runtime)
    ;;
  *)
    echo "MONITOR_SIGNING=$MONITOR_SIGNING: известны только team и adhoc"
    echo "MONITOR_SIGNING=$MONITOR_SIGNING: only team and adhoc are supported"
    code=1
    exit 1
    ;;
esac

xcodebuild build \
  -project "$MAC/Monitor.xcodeproj" \
  -scheme Monitor \
  -configuration "$CONFIGURATION" \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" \
  -skipPackagePluginValidation \
  ${PROVISIONING[@]+"${PROVISIONING[@]}"} \
  ${SIGNING[@]+"${SIGNING[@]}"} \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  -quiet > "$LOG" 2>&1
xcode_code=$?
echo "XCODEBUILD_EXIT=$xcode_code"
grep -E "error:|BUILD FAILED" "$LOG" | head -40
if [ "$xcode_code" -ne 0 ]; then
  echo "журнал: $LOG"
  if [ -z "${MONITOR_SIGNING:-}" ] && grep -q -i -E "sign|certificate|development team|provisioning" "$LOG"; then
    echo "нет сертификата команды 8GL6222HG3? своя подпись: MONITOR_SIGNING=adhoc bash mac/scripts/build.sh (подробно — README)"
    echo "no 8GL6222HG3 certificate? build with your own signing: MONITOR_SIGNING=adhoc bash mac/scripts/build.sh (see README)"
  fi
  code="$xcode_code"
  exit "$xcode_code"
fi

PRODUCT="MonitorDev"
[ "$CONFIGURATION" = "Release" ] && PRODUCT="Monitor"
APP="$DERIVED/Build/Products/$CONFIGURATION/$PRODUCT.app"
if [ ! -d "$APP" ]; then
  echo "СБОРКА: нет $APP"
  code=1
  exit 1
fi
echo "APP=$APP"

if ! bash "$MAC/scripts/check-signature.sh" "$APP" "$CONFIGURATION"; then
  code=1
  exit 1
fi
code=0
exit 0
