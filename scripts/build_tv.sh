#!/bin/bash
# Generates the Xcode project and builds the Apple TV app for the tvOS simulator, unsigned.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
# Xcode writes its whole environment into its build folder: no 1Password token for it.
env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild build -project Unfold.xcodeproj -scheme UnfoldTV -destination "generic/platform=tvOS Simulator" \
  CODE_SIGNING_ALLOWED=NO
