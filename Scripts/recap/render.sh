#!/bin/bash
# Renders recap previews on this Mac from the app's own drawing code.
# usage: Scripts/recap/render.sh [--style id,id] [--palette id|all] [--lang en,th] [--shape portrait,square,wide]
#                                [--font id] [--hide] [--phone] [--video [--seconds n]] [--styles folder] [--out folder]
set -euo pipefail
cd "$(dirname "$0")/../.."
APP=iPhoneSensors/iPhoneSensors
BUILD="${RECAP_BUILD:-${TMPDIR:-/tmp}/recap-render}"
mkdir -p "$BUILD"
SOURCES=("$APP/Services/RecapData.swift" "$APP/Services/RecapText.swift" "$APP/Services/RecapStyle.swift" "$APP/Services/RecapPages.swift"
         "$APP/Services/RecapVideo.swift" "$APP/Views/Dashboard/RecapStage.swift" Scripts/recap/main.swift)
# Only the language list from the 18,000-line localization file.
awk '/^@MainActor/{exit} {print}' "$APP/Services/LocalizationManager.swift" > "$BUILD/AppLanguage.swift"
STAMP=$(cat "${SOURCES[@]}" "$BUILD/AppLanguage.swift" | shasum | cut -d' ' -f1)
if [ ! -x "$BUILD/recap" ] || [ "$(cat "$BUILD/stamp" 2>/dev/null)" != "$STAMP" ]; then
  xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -o "$BUILD/recap" "${SOURCES[@]}" "$BUILD/AppLanguage.swift"
  echo "$STAMP" > "$BUILD/stamp"
fi
exec "$BUILD/recap" "$@"
