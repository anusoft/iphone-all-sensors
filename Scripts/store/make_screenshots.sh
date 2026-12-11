#!/bin/bash
# Full App Store screenshot pipeline (see docs/appstore/15-screenshots-aeo.md).
#   make_screenshots.sh <iphone|ipad> <simulator-udid> [langs...]
# 1. builds + installs the app, 2. accepts permission prompts (UI test), 3. starts a simulated GPS walk,
# 4. captures Scripts/store/screens.txt in every app language (demo sensor feed),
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
xcrun simctl location "$U" start --speed=1.5 --interval=1 37.7955,-122.3937 37.7990,-122.3975 37.8024,-122.4058 37.8060,-122.4100
SETTLE=${SETTLE:-7} Scripts/store/capture_all.sh "$U" "$RAW" "$@"
swiftc -O Scripts/store/compose.swift -o /tmp/compose
python3 Scripts/store/build_manifest.py "$DEV" "$RAW" docs/appstore/screenshots/art fastlane/screenshots > /tmp/manifest-$DEV.json
/tmp/compose /tmp/manifest-$DEV.json
