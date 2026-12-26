#!/bin/bash
# Builds the iPhone and iPad app and uploads it to TestFlight with an App Store Connect API key kept
# in 1Password, so no Xcode sign-in is needed. The build number is the upload time (UTC,
# yyyymmddHHMM), so every upload is higher than the last, a re-upload of the same commit included.
# Run on the Mac from a clean checkout of the newest commit on GitHub's main: scripts/testflight.sh
# scripts/local.env (gitignored) must set ASC_KEY_ITEM, the op://<vault>/<item> path of the key; the
# item holds the fields "key id" and "issuer id" and the file AuthKey.p8.
# The commit is tested and built in a checkout of its own, build/testflight/unfold, so nothing changed
# here meanwhile gets in. The tests that its changes need run first (scripts/test_changed.sh); a failure
# stops everything before the key is read.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PATH="/opt/homebrew/bin:$PATH"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "testflight: commit first, so the build matches a commit" >&2
  exit 1
fi
if ! git fetch --quiet origin main; then
  echo "testflight: cannot reach GitHub to check that this commit is on main" >&2
  exit 1
fi
commit=$(git rev-parse HEAD)
if [[ "$commit" != "$(git rev-parse FETCH_HEAD)" ]]; then
  echo "testflight: this is not the newest commit on GitHub's main; merge or pull first" >&2
  exit 1
fi
if ! scripts/check_profiles.sh; then
  echo "testflight: a signing profile is missing or out of date, so there is no build" >&2
  exit 1
fi
# shellcheck source=/dev/null
[[ -f scripts/local.env ]] && source scripts/local.env
if [[ -z "${ASC_KEY_ITEM:-}" ]]; then
  echo "testflight: set ASC_KEY_ITEM in scripts/local.env to the key's op:// path" >&2
  exit 1
fi
# The checkout below has no local.env.
[[ -z "${SIMULATOR:-}" ]] || export SIMULATOR
build=$(date -u +%Y%m%d%H%M)

repo=$PWD
out=$repo/build/testflight
keydir=$(mktemp -d)
clean_up() {
  rm -rf "$keydir"
  git -C "$repo" worktree remove --force "$out/unfold" 2>/dev/null || true
}
trap clean_up EXIT
# What an upload that was cut off left behind.
git worktree remove --force "$out/unfold" 2>/dev/null || true
rm -rf "$out"
git worktree add --quiet --detach "$out/unfold" "$commit"
cd "$out/unfold"

# Xcode writes its whole environment into its build folder, so no build is given the 1Password token.
# Only op, below, needs it.
if ! xcodegen generate --quiet || ! scripts/test_changed.sh; then
  echo "testflight: no project or failed tests, so there is no build" >&2
  exit 1
fi
if [[ -n "$(git status --porcelain)" || "$(git rev-parse HEAD)" != "$commit" ]]; then
  echo "testflight: the tested checkout has changed, so there is no build" >&2
  exit 1
fi
if ! key_id=$(op read "$ASC_KEY_ITEM/key id") || ! issuer_id=$(op read "$ASC_KEY_ITEM/issuer id") \
  || ! op read --out-file "$keydir/AuthKey.p8" "$ASC_KEY_ITEM/AuthKey.p8" >/dev/null; then
  echo "testflight: cannot read the App Store Connect key from 1Password" >&2
  exit 1
fi
auth=(-authenticationKeyPath "$keydir/AuthKey.p8" -authenticationKeyID "$key_id"
  -authenticationKeyIssuerID "$issuer_id")
env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild archive -project Unfold.xcodeproj -scheme Unfold -destination generic/platform=iOS \
  -archivePath "$out/Unfold.xcarchive" -allowProvisioningUpdates "${auth[@]}" -quiet \
  CURRENT_PROJECT_VERSION="$build"
env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild -exportArchive -archivePath "$out/Unfold.xcarchive" -exportPath "$out" \
  -exportOptionsPlist scripts/export-options.plist -allowProvisioningUpdates "${auth[@]}"
# When this build was uploaded: TestFlight builds stop opening 90 days later.
mkdir -p "$HOME/.local/share/unfold"
date +%s > "$HOME/.local/share/unfold/testflight-last-upload"
echo "testflight: build $build uploaded; it reaches the TestFlight app once Apple has processed it"
