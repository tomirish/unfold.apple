#!/bin/bash
# Generates the Xcode project and builds the Mac app, unsigned. Its logic is UnfoldKit's, which
# `swift test` already runs on the Mac; this proves the Mac screens compile and link.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild build -project Unfold.xcodeproj -scheme UnfoldMac -destination "platform=macOS" \
  CODE_SIGNING_ALLOWED=NO
