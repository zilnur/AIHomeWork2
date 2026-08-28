#!/bin/bash
# Кладёт демонаборы из fixtures/demo/ туда, где их увидит файловый диалог
# приложения на запущенном симуляторе.
#
#   ./scripts/load-demo-data.sh            # все три набора
#   ./scripts/load-demo-data.sh day        # только «рабочий день»
#   ./scripts/load-demo-data.sh clean messy-day
#
# Приложение должно быть установлено: контейнер «Документов» появляется
# только после установки. Как собрать и поставить — в README.md.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE="${RECON_BUNDLE_ID:-com.recon.Recon}"
ALL=(day clean messy-day)
SCENARIOS=("$@")
[ ${#SCENARIOS[@]} -eq 0 ] && SCENARIOS=("${ALL[@]}")

for s in "${SCENARIOS[@]}"; do
  for side in gateway bank; do
    [ -f "fixtures/demo/$s-$side.csv" ] || {
      echo "нет такого набора: $s (есть: ${ALL[*]})" >&2
      exit 1
    }
  done
done

if ! xcrun simctl list devices booted | grep -q "(Booted)"; then
  echo "не найден запущенный симулятор — откройте его: open -a Simulator" >&2
  exit 1
fi

CONTAINER=$(xcrun simctl get_app_container booted "$BUNDLE" data 2>/dev/null) || {
  echo "приложение $BUNDLE не установлено на запущенном симуляторе." >&2
  echo "Соберите и поставьте его — раздел «Запуск на симуляторе» в README.md." >&2
  exit 1
}

mkdir -p "$CONTAINER/Documents"
for s in "${SCENARIOS[@]}"; do
  cp "fixtures/demo/$s-gateway.csv" "fixtures/demo/$s-bank.csv" "$CONTAINER/Documents/"
  echo "→ $s: $s-gateway.csv и $s-bank.csv"
done

# Основные демоданные кладём всегда: на них написан эталон fixtures/EXPECTED.md
cp fixtures/gateway.csv fixtures/bank.csv "$CONTAINER/Documents/"
echo "→ основной набор: gateway.csv и bank.csv"

cat <<'HINT'

Дальше — в приложении: «Выбрать файл» → «На iPhone» → «Recon».
Что должно получиться на экране — fixtures/demo/EXPECTED.md.

На живом устройстве симулятора нет: положите те же файлы в «Файлы»
любым способом (AirDrop, iCloud Drive, «Поделиться» из почты) —
приложение читает их тем же системным диалогом.
HINT
