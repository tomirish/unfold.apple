#!/bin/bash
# Generates the Xcode project and runs the app's tests on an iPhone or iPad simulator.
# DEVICE is iPhone (the default) or iPad. SIMULATOR names one, by name or UDID (default: the newest
# available DEVICE). On the Mac, scripts/local.env may set it instead; on CI the newest runtime's last
# matching simulator is used. Arguments go to xcodebuild: -only-testing:UnfoldTests/ProfilePageTests.
# SIMULATORS=2 splits the tests over so many at once (scripts/test_app_split.py); only suites can be named then.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="${DEVICE:-iPhone}"
[[ "$DEVICE" == iPhone || "$DEVICE" == iPad ]] || { echo "DEVICE must be iPhone or iPad" >&2; exit 2; }
# shellcheck source=/dev/null
[[ -n "${SIMULATOR:-}" || ! -f scripts/local.env ]] || source scripts/local.env
xcodegen generate --quiet
if [[ -z "${SIMULATOR:-}" ]]; then
  SIMULATOR=$(xcrun simctl list devices available -j | DEVICE="$DEVICE" python3 -c '
import json, os, sys
devices = json.load(sys.stdin)["devices"]
runtimes = sorted((r for r in devices if "iOS" in r), key=lambda r: [int(x) for x in r.rsplit("iOS-", 1)[1].split("-")])
for runtime in reversed(runtimes):
    phones = [d for d in devices[runtime] if d["name"].startswith(os.environ["DEVICE"])]
    if phones:
        print(phones[-1]["udid"]); break
')
fi
if [[ -n "${SIMULATORS:-}" ]]; then exec scripts/test_app_split.py "$SIMULATOR" "$SIMULATORS" "$@"; fi
if [[ "$SIMULATOR" =~ ^[0-9A-F-]{36}$ ]]; then where="id=${SIMULATOR}"; else where="name=${SIMULATOR}"; fi
echo "Testing on ${DEVICE} simulator ${SIMULATOR}"
# An app launched while its simulator is still starting fails with "No such process". If this doesn't
# work out, the tests say why.
xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null || true
# Xcode writes its whole environment into its build folder: no 1Password token for it.
env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild test -project Unfold.xcodeproj -scheme Unfold -destination "platform=iOS Simulator,arch=arm64,${where}" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO "$@"
