#!/bin/bash
# run_tests.sh APP PACKAGE: these suites of the app and of the package side by side, each a list or "all".
# For test_all.sh and test_changed.sh. SIMULATORS is how many the app's tests are split over.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
app="$1" package="$2"
logs=$(mktemp -d)
# shellcheck disable=SC2046
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$logs"' EXIT

# Without the lock, for two at once out of one build that is done.
# Xcode writes its whole environment into its build folder: no 1Password token for it.
part() { env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit --skip-build --ignore-lock "$@"; }
package_tests() {
  env -u OP_SERVICE_ACCOUNT_TOKEN swift build --package-path UnfoldKit --build-tests || return 1
  if [[ "$package" != all ]]; then
    part --filter "UnfoldKitTests\\.(${package// /|})/" | tee "$logs/picked" || return 1
    # A name that finds nothing would pass with no test run.
    # shellcheck disable=SC2086
    scripts/pick_tests.py ran "$logs/picked" $package
    return
  fi
  # The random listening is two thirds of the time, one test after another. All that is not in it is the rest.
  part --filter 'UnfoldKitTests\.RandomListeningTests/' > "$logs/random" 2>&1 &
  local random=$! failed=0
  part --skip 'UnfoldKitTests\.RandomListeningTests/' || failed=1
  wait "$random" || failed=1
  cat "$logs/random"
  return "$failed"
}
package_tests > "$logs/package" 2>&1 &
kit=$!
only=()
if [[ "$app" != all ]]; then for suite in $app; do only+=("-only-testing:UnfoldTests/$suite"); done; fi
failed=0
SIMULATORS="${SIMULATORS:-3}" scripts/test_app.sh ${only[@]+"${only[@]}"} || failed=1
wait "$kit" || failed=1
cat "$logs/package"
exit "$failed"
