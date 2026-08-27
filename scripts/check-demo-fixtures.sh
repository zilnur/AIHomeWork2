#!/bin/bash
# Демоданные в бандле приложения обязаны совпадать с fixtures/.
# Иначе UI-тест проверяет одно, а эталон fixtures/EXPECTED.md описывает другое.
set -uo pipefail
cd "$(dirname "$0")/.."

STATUS=0
for f in gateway.csv bank.csv; do
  if ! diff -q "fixtures/$f" "Recon/DemoFixtures/$f" >/dev/null 2>&1; then
    echo "РАСХОЖДЕНИЕ: fixtures/$f и Recon/DemoFixtures/$f различаются"
    STATUS=1
  fi
done
[ $STATUS -eq 0 ] && echo "OK: демоданные совпадают с fixtures/"
exit $STATUS
