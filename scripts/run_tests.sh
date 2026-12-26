#!/bin/bash
# run_tests.sh APP PACKAGE: these suites of the app and of the package side by side, each a list or "all".
# For test_all.sh and test_changed.sh. SIMULATORS is how many the app's tests are split over.
# -m gives each background job its own process group, so that ending this ends them too. Only the tests that
# swift test had started go on to their end, in minutes.
set -muo pipefail
cd "$(dirname "$0")/.." || exit 1
app="$1" package="$2"
logs=$(mktemp -d)
jobs=()
# shellcheck disable=SC2329
end() {
  for job in ${jobs[@]+"${jobs[@]}"}; do kill -- "-$job" 2>/dev/null; done
  wait
  rm -rf "$logs"
}
trap end EXIT
trap 'exit 143' TERM INT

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
  # The random listening is two thirds of the time, one story after another: two processes share it. All that
  # is not in it is the rest.
  local random=() failed=0 half
  for half in 1 2; do
    UNFOLD_PART=$half/2 part --filter 'UnfoldKitTests\.RandomListeningTests/' > "$logs/random$half" 2>&1 &
    random+=($!)
  done
  part --skip 'UnfoldKitTests\.RandomListeningTests/' || failed=1
  for half in 1 2; do
    wait "${random[half - 1]}" || failed=1
    cat "$logs/random$half"
  done
  return "$failed"
}
package_tests > "$logs/package" 2>&1 &
jobs+=($!)
only=()
if [[ "$app" != all ]]; then for suite in $app; do only+=("-only-testing:UnfoldTests/$suite"); done; fi
SIMULATORS="${SIMULATORS:-3}" scripts/test_app.sh ${only[@]+"${only[@]}"} &
jobs+=($!)
failed=0
wait "${jobs[1]}" || failed=1
wait "${jobs[0]}" || failed=1
jobs=()
cat "$logs/package"
exit "$failed"
