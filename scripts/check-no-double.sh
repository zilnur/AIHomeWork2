#!/bin/bash
# Проверяет главное правило проекта: суммы считаются только в Decimal.
#
# Комментарии не считаются — слово Double встречается в документации намеренно.
#
# Отдельно печатается, где используется TimeInterval. Это псевдоним Double,
# и раньше скрипт его не видел: он молча давал зелёный, хотя окно допуска
# и расстояние между датами — арифметика с плавающей точкой прямо в правиле
# сверки. Нашёл это агент-ломатель. Для времени Double допустим (арифметика
# Date в Foundation на нём и построена), но он должен быть виден, а не спрятан
# за зелёной строкой.
set -uo pipefail
cd "$(dirname "$0")/.."

filter() { grep -vE ':[0-9]+:[[:space:]]*(//|\*|/\*)'; }

MONEY=$(grep -rnE '\b(Double|Float|CGFloat)\b' --include='*.swift' Packages/*/Sources/ 2>/dev/null | filter)
TIME=$(grep -rnE '\bTimeInterval\b' --include='*.swift' Packages/*/Sources/ 2>/dev/null | filter)

STATUS=0
if [ -n "$MONEY" ]; then
  echo "НАРУШЕНИЕ: Double/Float в исходниках —"
  echo "$MONEY"
  STATUS=1
else
  echo "OK: явных Double/Float в исходниках нет"
fi

if [ -n "$TIME" ]; then
  echo
  echo "К сведению: TimeInterval (= Double) используется во времени, не в суммах —"
  echo "$TIME" | sed 's/^/  /'
  echo "  Это допустимо. Важно, что оно видно: суммы по-прежнему только Decimal."
fi

exit $STATUS
