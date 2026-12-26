#!/bin/bash
# run_tests.sh APP PACKAGE: these suites of the app and of the package side by side, each a list or "all".
# For test_all.sh and test_changed.sh. SIMULATORS is how many the app's tests are split over.
# -m gives each background job its own process group, so that ending this ends them too. Only the tests that
# swift test had started go on to their end, within a minute.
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

# Xcode writes its whole environment into its build folder: no 1Password token for it.
package_tests() {
  if [[ "$package" == all ]]; then
    env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit
    return
  fi
  env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit --filter "UnfoldKitTests\\.(${package// /|})/" | tee "$logs/picked" || return 1
  # A name that finds nothing would pass with no test run.
  # shellcheck disable=SC2086
  scripts/pick_tests.py ran "$logs/picked" $package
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
