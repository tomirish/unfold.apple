#!/bin/bash
# Checks that every App Store profile in scripts/export-options*.plist is on this Mac and allows what
# its target's entitlements ask for, and that the certificate that signs the Mac app's installer is in the
# keychain. A capability added to an App ID at Apple makes the profiles of
# that App ID invalid: they have to be made again, under the same name, and downloaded.
# PROFILES is where to look; Xcode's own folder is the default.
set -euo pipefail
cd "$(dirname "$0")/.."
profiles="${PROFILES:-$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles}"
missing=0

# check <export options> <bundle id> [entitlements file]
check() {
  local name file profile key
  name=$(/usr/libexec/PlistBuddy -c "Print :provisioningProfiles:$2" "scripts/$1")
  for file in "$profiles"/*.mobileprovision "$profiles"/*.provisionprofile; do
    [[ -f "$file" ]] || continue
    profile=$(security cms -D -i "$file" 2>/dev/null) || continue
    [[ "$(plutil -extract Name raw -o - - <<<"$profile")" == "$name" ]] || continue
    [[ -n "${3:-}" ]] || return 0
    while read -r key; do
      # The Mac's sandbox is every app's to use, so no profile names it.
      [[ "$key" != com.apple.security.app-sandbox && "$key" != com.apple.security.network.client ]] || continue
      # plutil takes a dot for a step down, so the dots in the key are escaped.
      if ! plutil -extract "Entitlements.${key//./\\.}" xml1 -o /dev/null - <<<"$profile" >/dev/null 2>&1; then
        echo "check_profiles: the profile \"$name\" does not allow $key: make it again at Apple and download it" >&2
        missing=1
      fi
    done < <(plutil -convert json -o - "$3" | python3 -c 'import json, sys; print(*json.load(sys.stdin), sep="\n")')
    return
  done
  echo "check_profiles: the profile \"$name\" ($2) is not on this Mac: make it at Apple and download it" >&2
  missing=1
}

check export-options.plist net.tomirish.unfold Unfold/Unfold.entitlements
check export-options.plist net.tomirish.unfold.widgets UnfoldWidgets/UnfoldWidgets.entitlements
check export-options-mac.plist net.tomirish.unfold Mac/UnfoldMac.entitlements
check export-options-tv.plist net.tomirish.unfold
if [[ "$(security find-identity -v)" != *'"3rd Party Mac Developer Installer: '* ]]; then
  echo "check_profiles: no \"3rd Party Mac Developer Installer\" certificate with its key is in the keychain: make a Mac Installer Distribution certificate at Apple and install it" >&2
  missing=1
fi
exit "$missing"
