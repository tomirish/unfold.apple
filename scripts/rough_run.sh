#!/bin/bash
# The rough run: a crash, a freeze or a lost place found here, before a build goes to anyone.
# What it covers and what counts as a fault: docs/rough-run.md.
#
#   scripts/rough_run.sh            both layers
#   scripts/rough_run.sh package    hours of listening in virtual time, no simulator
#   scripts/rough_run.sh simulator  the real app in a simulator, for nine minutes
#
# SEEDS (1-24), HOURS (12), SECONDS_IN_APP (540) and SEED (1) change how much. WORKERS (at most 4)
# caps how much of the Mac the build takes. SIMULATOR names the simulator, as in test_app.sh.
# Exit code 1 when anything was found.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:$PATH"
layer="${1:-both}"
[[ "$layer" == both || "$layer" == package || "$layer" == simulator ]] || { echo "rough_run: both, package or simulator" >&2; exit 2; }
workers="${WORKERS:-4}"
found=0

# Xcode writes its whole environment into its build folder: no 1Password token for it.
if [[ "$layer" != simulator ]]; then
  env -u OP_SERVICE_ACCOUNT_TOKEN swift build --quiet -c release --package-path Rough --jobs "$workers"
  Rough/.build/release/Rough --seeds "${SEEDS:-1-24}" --hours "${HOURS:-12}" || found=1
fi

if [[ "$layer" != package ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  # shellcheck source=/dev/null
  [[ -n "${SIMULATOR:-}" || ! -f scripts/local.env ]] || source scripts/local.env
  if [[ -z "${SIMULATOR:-}" ]]; then
    echo "rough_run: set SIMULATOR to a simulator's name or UDID" >&2
    exit 2
  fi
  python3 Rough/test_rough_sim.py
  xcodegen generate --quiet --spec Rough/project.yml
  built=$PWD/build/rough
  mkdir -p "$built"
  if ! env -u OP_SERVICE_ACCOUNT_TOKEN xcodebuild build-for-testing -project Rough/UnfoldRough.xcodeproj -scheme UnfoldRough \
    -destination "generic/platform=iOS Simulator" ARCHS=arm64 -derivedDataPath "$built" -jobs "$workers" -quiet \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO > "$built/build.log" 2>&1; then
    grep "error:" "$built/build.log" | sort -u >&2 || tail -20 "$built/build.log" >&2
    echo "rough_run: the simulator layer did not build" >&2
    exit 1
  fi
  runs=("$built"/Build/Products/*.xctestrun)
  env -u OP_SERVICE_ACCOUNT_TOKEN python3 Rough/rough_sim.py --xctestrun "${runs[0]}" --simulator "$SIMULATOR" \
    --seconds "${SECONDS_IN_APP:-540}" --seed "${SEED:-1}" || found=1
fi
exit "$found"
