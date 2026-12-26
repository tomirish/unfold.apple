#!/bin/bash
# Runs the tests that the changes since the last commit that passed need, and says which it leaves out and why.
# The upload wants this to pass (scripts/testflight.sh). Which tests a file needs is in scripts/tests_for.txt;
# scripts/test_all.sh runs every test, and GitHub does at night (test.yml).
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "$(git status --porcelain)" ]]; then
  echo "test_changed: commit first, so the tests match a commit" >&2
  exit 1
fi
note="$HOME/.local/share/unfold/tested-commit"
commit=$(git rev-parse HEAD)
passed=$(cat "$note" 2>/dev/null || true)
if [[ -z "$passed" ]] || ! git cat-file -e "$passed^{commit}" 2>/dev/null; then
  echo "test_changed: no commit is known that passed, so every test runs"
  exec scripts/test_all.sh
fi
picked=$(scripts/pick_tests.py pick "$passed" "$commit")
if [[ -z "$picked" ]]; then
  exit 0
fi
{ read -r app; read -r package; } <<< "$picked"
if [[ "$app" == all && "$package" == all ]]; then
  exec scripts/test_all.sh
fi
log=$(mktemp)
trap 'rm -f "$log"' EXIT
# A name that finds nothing would pass with no test run, so the log has to have each suite.
only=()
if [[ "$package" != all ]]; then only=(--filter "UnfoldKitTests\\.(${package// /|})/"); fi
# Xcode writes its whole environment into its build folder: no 1Password token for it.
env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit ${only[@]+"${only[@]}"} 2>&1 | tee "$log"
# shellcheck disable=SC2086
[[ "$package" == all ]] || scripts/pick_tests.py ran "$log" $package
only=()
if [[ "$app" != all ]]; then for suite in $app; do only+=("-only-testing:UnfoldTests/$suite"); done; fi
scripts/test_app.sh ${only[@]+"${only[@]}"} 2>&1 | tee "$log"
# shellcheck disable=SC2086
[[ "$app" == all ]] || scripts/pick_tests.py ran "$log" $app
if [[ -n "$(git status --porcelain)" || "$(git rev-parse HEAD)" != "$commit" ]]; then
  echo "test_changed: the files changed during the tests" >&2
  exit 1
fi
echo "$commit" > "$note"
