#!/bin/bash
# Прогон сценария Maestro по приложению — с настоящим системным диалогом.
#
# Подготовка вынесена сюда, а не в сценарий: чистая установка и раскладка
# демоданных должны быть детерминированными, иначе прогон зависит от того,
# что осталось от прошлого раза.
set -euo pipefail
cd "$(dirname "$0")/.."

FLOW="${1:-maestro/}"
DEVICE="${MAESTRO_DEVICE:-iPhone 17 Pro}"
BUNDLE="com.recon.Recon"
export MAESTRO_CLI_NO_ANALYTICS=1

echo "→ сборка"
xcodebuild -project Recon.xcodeproj -scheme Recon \
  -destination "platform=iOS Simulator,name=$DEVICE" build >/dev/null

APP=$(find ~/Library/Developer/Xcode/DerivedData/Recon-*/Build/Products/Debug-iphonesimulator \
      -maxdepth 1 -name Recon.app | head -1)
[ -n "$APP" ] || { echo "приложение не собралось"; exit 1; }

echo "→ чистая установка"
xcrun simctl terminate booted "$BUNDLE" 2>/dev/null || true
xcrun simctl uninstall booted "$BUNDLE" 2>/dev/null || true
xcrun simctl install booted "$APP"

echo "→ демоданные в «Документы» приложения"
CONTAINER=$(xcrun simctl get_app_container booted "$BUNDLE" data)
mkdir -p "$CONTAINER/Documents"
cp fixtures/gateway.csv fixtures/bank.csv "$CONTAINER/Documents/"


echo "→ прогон $FLOW"
maestro test "$FLOW"

echo "→ скриншоты в evidence/screenshots/"
LATEST=$(ls -td "$HOME"/.maestro/tests/*/ | head -1)
find "$LATEST" -name "maestro-0*.png" -exec cp {} evidence/screenshots/ \; 2>/dev/null || true
