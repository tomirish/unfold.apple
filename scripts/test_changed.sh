#!/bin/bash
# Runs the tests that the changes since the last commit that passed need, and says which it leaves out and why.
# The upload wants this to pass (scripts/testflight.sh). Which tests a file needs is in scripts/tests_for.txt;
# scripts/test_all.sh runs every test.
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
scripts/run_tests.sh "$app" "$package"
if [[ -n "$(git status --porcelain)" || "$(git rev-parse HEAD)" != "$commit" ]]; then
  echo "test_changed: the files changed during the tests" >&2
  exit 1
fi
echo "$commit" > "$note"
