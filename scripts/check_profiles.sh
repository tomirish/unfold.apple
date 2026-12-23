#!/bin/bash
# Checks that every App Store profile in scripts/export-options.plist is on this Mac and allows what
# its target's entitlements ask for. A capability added to an App ID at Apple makes the profiles of
# that App ID invalid: they have to be made again, under the same name, and downloaded.
# PROFILES is where to look; Xcode's own folder is the default.
set -euo pipefail
cd "$(dirname "$0")/.."
profiles="${PROFILES:-$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles}"
missing=0

# check <bundle id> <entitlements file>
check() {
  local name file profile key
  name=$(/usr/libexec/PlistBuddy -c "Print :provisioningProfiles:$1" scripts/export-options.plist)
  for file in "$profiles"/*.mobileprovision; do
    [[ -f "$file" ]] || continue
    profile=$(security cms -D -i "$file" 2>/dev/null) || continue
    [[ "$(plutil -extract Name raw -o - - <<<"$profile")" == "$name" ]] || continue
    while read -r key; do
      # plutil takes a dot for a step down, so the dots in the key are escaped.
      if ! plutil -extract "Entitlements.${key//./\\.}" xml1 -o /dev/null - <<<"$profile" >/dev/null 2>&1; then
        echo "check_profiles: the profile \"$name\" does not allow $key: make it again at Apple and download it" >&2
        missing=1
      fi
    done < <(plutil -convert json -o - "$2" | python3 -c 'import json, sys; print(*json.load(sys.stdin), sep="\n")')
    return
  done
  echo "check_profiles: the profile \"$name\" ($1) is not on this Mac: make it at Apple and download it" >&2
  missing=1
}

check net.tomirish.unfold Unfold/Unfold.entitlements
check net.tomirish.unfold.widgets UnfoldWidgets/UnfoldWidgets.entitlements
exit "$missing"
