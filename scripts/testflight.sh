#!/bin/bash
# Builds the app for iPhone and iPad, Mac and Apple TV and uploads all three to TestFlight with an App Store
# Connect API key kept in 1Password, so no Xcode sign-in is needed. They share one build number, the upload
# time (UTC, yyyymmddHHMM), so every upload is higher than the last, a re-upload of the same commit included.
# Nothing is uploaded until all three are built, signed and accepted by Apple's validation, so that the
# devices stay on the same version.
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
  rm -rf "$keydir" "$out/derived"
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

# archive <scheme> <platform> [xcodebuild arguments]: each has a build folder of its own, so two can run at once.
archive() {
  local scheme=$1 platform=$2
  shift 2
  env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild archive -project Unfold.xcodeproj -scheme "$scheme" \
    -destination "generic/platform=$platform" -archivePath "$out/$scheme.xcarchive" \
    -derivedDataPath "$out/derived/$scheme" -quiet CURRENT_PROJECT_VERSION="$build" "$@"
}
{ archive UnfoldMac macOS && archive UnfoldTV tvOS; } &
others=$!
failed=0
archive Unfold iOS -allowProvisioningUpdates "${auth[@]}" || failed=1
wait "$others" || failed=1
if [[ "$failed" != 0 ]]; then
  echo "testflight: an archive failed, so nothing is uploaded" >&2
  exit 1
fi

# export_app <scheme> <export options>: adds the signed .ipa or .pkg that goes to Apple to apps.
apps=()
export_app() {
  local number files
  number=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" "$out/$1.xcarchive/Info.plist")
  if [[ "$number" != "$build" ]]; then
    echo "testflight: $1 does not have this run's build number, so nothing is uploaded" >&2
    exit 1
  fi
  if ! env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild -exportArchive -archivePath "$out/$1.xcarchive" -exportPath "$out/export/$1" \
    -exportOptionsPlist "scripts/$2" -quiet; then
    echo "testflight: $1 could not be signed for the store, so nothing is uploaded" >&2
    exit 1
  fi
  files=("$out/export/$1"/*.[ip][pk][ag])
  apps+=("${files[0]}")
}
export_app Unfold export-options.plist
export_app UnfoldMac export-options-mac.plist
export_app UnfoldTV export-options-tv.plist

key=(--api-key "$key_id" --api-issuer "$issuer_id" --p8-file-path "$keydir/AuthKey.p8")
for app in "${apps[@]}"; do
  if ! env -u OP_SERVICE_ACCOUNT_TOKEN xcrun altool --validate-app "$app" "${key[@]}"; then
    echo "testflight: Apple does not accept ${app#"$out/export/"}, so nothing is uploaded" >&2
    exit 1
  fi
done
for app in "${apps[@]}"; do
  if ! env -u OP_SERVICE_ACCOUNT_TOKEN xcrun altool --upload-package "$app" "${key[@]}"; then
    echo "testflight: the upload of ${app#"$out/export/"} failed; run this again, so that every device gets the same new build" >&2
    exit 1
  fi
done
# When this build was uploaded: TestFlight builds stop opening 90 days later.
mkdir -p "$HOME/.local/share/unfold"
date +%s > "$HOME/.local/share/unfold/testflight-last-upload"
echo "testflight: build $build uploaded for iPhone and iPad, Mac and Apple TV; it reaches the TestFlight app once Apple has processed it"
