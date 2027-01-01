#!/bin/bash
# Capture every screen in every app language: capture_all.sh <udid> <outroot> [langs...]
# Before running: install a Debug build and run ScreenshotPrimeUITests once.
U=$1; ROOT=$2; shift 2
LANGS=${*:-"en ar bn de es fr hi it ja ko pt ru th ur zh"}
DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$ROOT"
for l in $LANGS; do
  echo "== $l"
  # The simulated walk starts again for every language, so each one shows the same part of the map, moving.
  xcrun simctl location "$U" start --speed=1.5 --interval=1 37.7955,-122.3937 37.7990,-122.3975 37.8024,-122.4058 37.8060,-122.4100
  sed "s/\$/ -appLanguage $l/" "$DIR/screens.txt" > "$ROOT/screens-$l.txt"
  "$DIR/capture.sh" "$U" "$ROOT/$l" "$l" "$ROOT/screens-$l.txt"
done
