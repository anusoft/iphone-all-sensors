#!/bin/bash
# Capture every screen in every app language: capture_all.sh <udid> <outroot> [langs...]
# Before running: install a Debug build, run ScreenshotPrimeUITests once, and start a GPS route:
#   xcrun simctl location <udid> start --speed=1.5 --interval=1 37.7955,-122.3937 37.7990,-122.3975 37.8024,-122.4058 37.8060,-122.4100
U=$1; ROOT=$2; shift 2
LANGS=${*:-"en ar bn de es fr hi it ja ko pt ru th ur zh"}
DIR=$(cd "$(dirname "$0")" && pwd)
for l in $LANGS; do
  echo "== $l"
  sed "s/\$/ -appLanguage $l/" "$DIR/screens.txt" > /tmp/screens-$l.txt
  "$DIR/capture.sh" "$U" "$ROOT/$l" "$l" /tmp/screens-$l.txt
done
