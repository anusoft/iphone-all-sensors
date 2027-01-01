#!/bin/bash
# Full App Store screenshot pipeline (see docs/appstore/15-screenshots-aeo.md).
#   make_screenshots.sh <iphone|ipad> <simulator-udid> [langs...]
# 1. builds + installs the app, 2. accepts permission prompts (UI test), 3. draws the two recap cards on this Mac,
# 4. captures Scripts/store/screens.txt in every app language (demo sensor feed, simulated GPS walk),
# 5. composes Codex background art + localized captions + framed screenshot into fastlane/screenshots/<locale>/.
set -e
DEV=$1; U=$2; shift 2
REPO=$(cd "$(dirname "$0")/../.." && pwd); cd "$REPO"
RAW=/tmp/store-raw/$DEV
xcrun simctl boot "$U" 2>/dev/null || true; xcrun simctl bootstatus "$U" -b >/dev/null
xcrun simctl ui "$U" appearance dark
xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensors -destination "id=$U" -derivedDataPath /tmp/dd build -quiet
xcrun simctl install "$U" /tmp/dd/Build/Products/Debug-iphonesimulator/iPhoneSensors.app
xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensorsUITests -destination "id=$U" -derivedDataPath /tmp/dd \
  -only-testing:iPhoneSensorsUITests/ScreenshotPrimeUITests test -quiet || true
LANGS=${*:-"en ar bn de es fr hi it ja ko pt ru th ur zh"}
mkdir -p "$RAW/recap" /tmp/recap-stills
for card in poster:primary:steps aurora:polar:rings; do
  IFS=: read -r style palette scene <<< "$card"
  Scripts/recap/render.sh --style "$style" --palette "$palette" --lang "$(echo $LANGS | tr ' ' ,)" --still "$scene" --out /tmp/recap-stills
  for l in $LANGS; do cp "/tmp/recap-stills/$style-$palette-$l-portrait.png" "$RAW/recap/$style-$l.png"; done
done
SETTLE=${SETTLE:-7} Scripts/store/capture_all.sh "$U" "$RAW" "$@"
swiftc -O Scripts/store/compose.swift -o /tmp/compose
python3 Scripts/store/build_manifest.py "$DEV" "$RAW" docs/appstore/screenshots/art fastlane/screenshots $LANGS > /tmp/manifest-$DEV.json
/tmp/compose /tmp/manifest-$DEV.json
