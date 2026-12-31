#!/bin/bash
# Every check the removed GitHub build ran, except the build itself. Run it on this Mac before a release.
cd "$(dirname "$0")/.." || exit 1
export LC_ALL=en_US.UTF-8
failed=0
for script in Scripts/validate_*.rb; do ruby "$script" || failed=1; done

guard() { # message, pattern
  local found
  found="$(find iPhoneSensors/iPhoneSensors -name '*.swift' -print0 | xargs -0 grep -nE "$2")"
  if [ -n "$found" ]; then echo "$found"; echo "$1"; failed=1; fi
}
guard "Use appLog instead of print in app Swift files." '^[[:space:]]*print\('
guard "Do not log device identifiers or precise coordinates." \
  'appLog\(.*(deviceName|identifierForVendor|deviceIdentifierForVendor|coordinate\.latitude|coordinate\.longitude|String\(format: "%\.6f", location\.coordinate)'

if command -v swiftlint >/dev/null; then swiftlint lint --quiet || failed=1; else echo "SwiftLint is not installed, so lint was not checked."; fi
[ $failed = 0 ] && echo "All checks that ran passed."
exit $failed
