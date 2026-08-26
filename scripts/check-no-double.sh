#!/bin/bash
# Проверяет, что в расчётах нет Double и Float.
# Комментарии не считаются: слово Double встречается в документации намеренно.
set -uo pipefail
cd "$(dirname "$0")/.."

HITS=$(grep -rnE '\b(Double|Float|CGFloat)\b' --include='*.swift' Packages/*/Sources/ 2>/dev/null \
       | grep -vE ':[0-9]+:[[:space:]]*(//|\*|/\*)')

if [ -n "$HITS" ]; then
  echo "НАРУШЕНИЕ: в расчётах найдены Double/Float —"
  echo "$HITS"
  exit 1
fi

echo "OK: Double/Float в расчётах нет"
