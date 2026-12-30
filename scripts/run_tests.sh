#!/bin/bash
# run_tests.sh APP PACKAGE: these suites of the package and then of the app, each a list or "all". For test_all.sh and
# test_changed.sh. SIMULATORS is how many the tests of the app are split over. The package is not tested beside them:
# some of its tests count seconds, and three simulators keep the Mac too busy for that.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1" package="$2"
only=()
if [[ "$package" != all ]]; then only=(--filter "UnfoldKitTests\\.(${package// /|})/"); fi
log=$(mktemp)
trap 'rm -f "$log"' EXIT
# Eight tests at a time. With all at once each waits seconds for its turn on the main thread, and one that looks at a
# passing moment can miss it.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=8
# Xcode writes its whole environment into its build folder: no 1Password token for it.
env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit ${only[@]+"${only[@]}"} 2>&1 | tee "$log"
# A name that finds nothing would pass with no test run.
# shellcheck disable=SC2086
[[ "$package" == all ]] || scripts/pick_tests.py ran "$log" $package
only=()
if [[ "$app" != all ]]; then for suite in $app; do only+=("-only-testing:UnfoldTests/$suite"); done; fi
SIMULATORS="${SIMULATORS:-3}" scripts/test_app.sh ${only[@]+"${only[@]}"}
