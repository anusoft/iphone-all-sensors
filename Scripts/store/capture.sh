#!/bin/bash
# Raw App Store captures from a booted simulator.
# Usage: capture.sh <udid> <outdir> <lang> <specfile>
# specfile lines: <name>[:<seconds to wait>]=<launch args>   e.g.  gps=--showoff 01 0
set -u
U=$1; OUT=$2; LANG_=$3; SPEC=$4
SETTLE=${SETTLE:-6}
mkdir -p "$OUT"
xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName "" >/dev/null 2>&1
launch() {
  # shellcheck disable=SC2086
  xcrun simctl launch --terminate-running-process "$U" com.1moby.allsensors \
    -hasCompletedPermissionFlow YES -hasSeenShowOffTutorial YES \
    -AppleLanguages "($LANG_)" -AppleLocale "$LANG_" $args </dev/null 2>/dev/null | awk '{print $NF}'
}
while IFS= read -r spec; do
  [ -z "$spec" ] && continue
  name=${spec%%=*}; args=${spec#*=}; wait=$SETTLE
  case $name in *:*) wait=${name#*:}; name=${name%%:*};; esac
  # iOS sometimes restarts the app by itself (for location) before our launch arrives. That process
  # has none of the options and would show the first-run page in English, so check and launch again.
  for _ in 1 2 3 4; do
    pid=$(launch)
    ps -o args= -p "$pid" 2>/dev/null | grep -q hasSeenShowOffTutorial && break
    pid=""; python3 -c "import time;time.sleep(1)"
  done
  [ -n "$pid" ] || { echo "  $name FAILED: no launch with options"; continue; }
  python3 -c "import time;time.sleep($wait)"
  xcrun simctl io "$U" screenshot "$OUT/$name.png" >/dev/null 2>&1 </dev/null && echo "  $name"
done < "$SPEC"
