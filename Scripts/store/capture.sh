#!/bin/bash
# Raw App Store captures from a booted simulator.
# Usage: capture.sh <udid> <outdir> <lang> <specfile>
# specfile lines: <name>=<launch args>   e.g.  gps=--showoff 01 0
set -u
U=$1; OUT=$2; LANG_=$3; SPEC=$4
SETTLE=${SETTLE:-6}
mkdir -p "$OUT"
xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName "" >/dev/null 2>&1
while IFS= read -r spec; do
  [ -z "$spec" ] && continue
  name=${spec%%=*}; args=${spec#*=}
  # shellcheck disable=SC2086
  xcrun simctl launch --terminate-running-process "$U" com.1moby.allsensors \
    -hasCompletedPermissionFlow YES -hasSeenShowOffTutorial YES \
    -AppleLanguages "($LANG_)" -AppleLocale "$LANG_" $args >/dev/null </dev/null
  python3 -c "import time;time.sleep($SETTLE)"
  xcrun simctl io "$U" screenshot "$OUT/$name.png" >/dev/null 2>&1 </dev/null && echo "  $name"
done < "$SPEC"
