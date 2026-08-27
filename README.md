# Recon («Сверка»)

iOS-приложение для сверки выгрузки платёжного шлюза с банковской выпиской.
Домашнее задание №2: агенты, workflow, изоляция.

Два CSV на входе — список расхождений на выходе: чего не хватает с каждой
стороны, где разошлись суммы, где дубли, где сдвиг по времени.

## Почему свой вариант

Работаю iOS-разработчиком в крипто-платёжном сервисе. Сверка выгрузки шлюза
с выпиской — задача из моей предметной области, и деньги в ней ведут себя
ровно так, как ведут в проде: копейки, разные валюты, дубли, сдвиги времени.
Это же делает задачу честным полигоном для агентов: `Decimal` вместо `Double`
и идемпотентность сопоставления — те места, где агент чаще всего пишет
правдоподобный, но неверный код.

## Как запустить

Внешних зависимостей нет — все пакеты локальные.

```bash
# тесты одного пакета (Xcode и симулятор не нужны)
cd Packages/ReconDomain && swift test

# тесты всех пакетов — 266 объявленных тестов, прогон зелёный.
# 62 из них — тесты агента-ломателя, они помечаются skipped (см. ниже).
for p in Packages/*/; do (cd "$p" && swift test) || echo "FAILED: $p"; done

# аудит агента-ломателя — 62 теста, по умолчанию пропускаются.
# Сейчас все зелёные: все 23 находки ломателя закрыты, плюс один тест
# на квадратичность, добавленный уже после аудита (sessions/session-5.md).
# Флаг оставлен как место
# для красных — туда пишутся найденные, но ещё не исправленные дефекты,
# чтобы основной прогон оставался зелёным, а дефекты — видимыми.
# Список и разбор — в REPORT.md, раздел «Агент-ломатель».
for p in Packages/*/; do (cd "$p" && RECON_BREAKER=1 swift test); done

# сквозная проверка: настоящие файлы через настоящий парсер и движок
cd Tools/IntegrationCheck && swift run IntegrationCheck

# приложение
xcodebuild -project Recon.xcodeproj -scheme Recon \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

# прогон по экранам на симуляторе: импорт → сводка → список → карточка → экспорт
xcodebuild test -project Recon.xcodeproj -scheme Recon \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:ReconUITests/ReconFlowUITests

# прогон по экранам через Maestro (сценарии на YAML, правятся без пересборки)
./scripts/run-maestro-flow.sh

# хрупкие тесты системных диалогов — выключены по умолчанию
TEST_RUNNER_RECON_FRAGILE_UI=1 xcodebuild test -project Recon.xcodeproj \
  -scheme Recon -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:ReconUITests/ReconSystemDialogUITests
```

Запуск на симуляторе:

```bash
open -a Simulator
APP=$(find ~/Library/Developer/Xcode/DerivedData/Recon-*/Build/Products/Debug-iphonesimulator \
      -maxdepth 1 -name Recon.app | head -1)
xcrun simctl install booted "$APP"

# положить демоданные туда, где их увидит файловый диалог
C=$(xcrun simctl get_app_container booted com.recon.Recon data)
mkdir -p "$C/Documents" && cp fixtures/*.csv "$C/Documents/"

xcrun simctl launch booted com.recon.Recon
```

В приложении: «Выбрать файл» → **На iPhone → Recon** → `gateway.csv`
для шлюза и `bank.csv` для банка, затем «Сверить».

Ожидаемый результат описан в `fixtures/EXPECTED.md`: **семь расхождений**
пяти классов из шести, дельта 59.50 USD и 99.99 EUR. Разные валюты не
складываются в одно число — ни в расчёте, ни на экране.

Шестого класса, `matchedByAmount`, в демоданных нет: единственная пара,
сведённая фолбэком, расходится ещё и по времени и потому попадает
в `timeShift`. Почему класс вообще есть — в `SPEC.md` §3.

## Что где лежит

| Путь | Что это |
|---|---|
| `SPEC.md` | спецификация и критерии приёмки — источник истины |
| `AGENTS.md` | правила для агента: Часть I — курса, Часть II — проекта |
| `Packages/ReconDomain` | типы, контракты и правила сверки |
| `Packages/ReconImport` | разбор CSV |
| `Packages/ReconFeatures` | экраны |
| `Packages/ReconComposition` | сборка зависимостей |
| `fixtures/` | демоданные и эталон результата |
| `fixtures/injected/` | **учебные инъекции** — читать `fixtures/injected/README.md` |
| `.claude/skills/recon-run/` | workflow: повторяемый прогон изменения |
| `maestro/` | сценарии прогона по экранам — читать `maestro/README.md` |
| `ReconUITests/` | UI-тесты на XCUITest |
| `tasks/` | брифы для параллельных агентов |
| `sessions/` | журнал работы: промпты, решения, состояние |
| `evidence/` | сохранённые выводы команд — доказательства для отчёта |
| `reports/` | отчёты прогонов workflow |
| `REPORT.md` | отчёт по заданию: что делалось и что не сработало |

## Архитектура

Четыре локальных SPM-пакета, зависимости строго в одну сторону:

```
ReconComposition → ReconFeatures → ReconDomain
                 → ReconImport   → ReconDomain
```

`ReconDomain` не зависит ни от кого и содержит **контракты** — протоколы
`TransactionSource` и `ReconciliationEngine` плюс типы `Money`, `Transaction`,
`Discrepancy`. Контракты зафиксированы до того, как работа разошлась по трём
веткам: именно поэтому три параллельных агента не столкнулись в одних файлах.

`ReconDomain` и `ReconImport` — чистый Swift без UI, проверяются одной командой
`swift test`. Это сделано намеренно: агент в отдельном worktree должен уметь
проверить себя сам, без Xcode и симулятора.

## Деньги

Ни одного `Double` и ни одного `Float`. Только `Decimal`, обёрнутый в `Money`
вместе с кодом валюты. Суммы в разных валютах не складываются и не
упорядочиваются — это ошибка, а не ноль.

## Отчёт

Что делалось, что получилось и что не сработало — в `REPORT.md`.
Журнал сессий с дословными промптами — в `sessions/`.
