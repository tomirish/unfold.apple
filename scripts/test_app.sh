#!/bin/bash
# Generates the Xcode project and runs the app's tests on an iPhone simulator.
# SIMULATOR names one, by name or UDID (default: the newest available iPhone). On the Mac, scripts/local.env may
# set it; on CI the first available iPhone on the newest runtime is used.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f scripts/local.env ]] && source scripts/local.env
xcodegen generate --quiet
if [[ -z "${SIMULATOR:-}" ]]; then
  SIMULATOR=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
runtimes = sorted((r for r in devices if "iOS" in r), key=lambda r: [int(x) for x in r.rsplit("iOS-", 1)[1].split("-")])
for runtime in reversed(runtimes):
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    if phones:
        print(phones[-1]["udid"]); break
')
fi
if [[ "$SIMULATOR" =~ ^[0-9A-F-]{36}$ ]]; then where="id=${SIMULATOR}"; else where="name=${SIMULATOR}"; fi
echo "Testing on simulator ${SIMULATOR}"
xcodebuild test -project Unfold.xcodeproj -scheme Unfold -destination "platform=iOS Simulator,arch=arm64,${where}" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
