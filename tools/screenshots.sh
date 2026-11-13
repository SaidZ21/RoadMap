#!/bin/bash
# Запускает приложение в симуляторе с демо-данными и снимает экраны.
# Использование: tools/screenshots.sh <путь к LifeOS.app> <папка для снимков>
set -euo pipefail
APP="$1"; OUT="$2"
mkdir -p "$OUT"
DEVICE=$(xcrun simctl list devices available | grep -E "iPhone 1[5-7]( Pro)? \(" | grep -v Max | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
echo "Device: $DEVICE"
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl ui "$DEVICE" appearance light || true
xcrun simctl status_bar "$DEVICE" override --time "9:41" --batteryLevel 100 --batteryState charged --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$DEVICE" "$APP"
BUNDLE=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$APP/Info.plist")

SCREENS="${SCREENS:-words folder set flashcards flip import add}"
for s in $SCREENS; do
  xcrun simctl terminate "$DEVICE" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$DEVICE" "$BUNDLE" -AppleLanguages "(ru)" -AppleLocale ru_RU -demo "$s"
  sleep 7
  xcrun simctl io "$DEVICE" screenshot "$OUT/$s.png"
  echo "shot $s"
done
