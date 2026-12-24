#!/bin/bash
# Runs every test on a clean checkout, the package's and the app's, and notes what was tested. Asked
# again for the same files, it says so and runs nothing: the upload does not repeat a run that passed.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "$(git status --porcelain)" ]]; then
  echo "test_all: commit first, so the tests match a commit" >&2
  exit 1
fi
# What the tests see: every file but the documents and the scripts that only start them or upload.
tested_files() {
  git ls-tree -r HEAD | grep -v -E $'\t(docs/|\\.github/|scripts/(test_all|testflight)\\.sh$|.*\\.md$)' | git hash-object --stdin
}
files=$(tested_files)
note="$HOME/.local/share/unfold/tested"
if [[ -f "$note" && "$(cat "$note")" == "$files" ]]; then
  echo "test_all: these files have passed every test already"
  exit 0
fi
# Xcode writes its whole environment into its build folder: no 1Password token for it.
env -u OP_SERVICE_ACCOUNT_TOKEN swift test --package-path UnfoldKit
scripts/test_app.sh
if [[ -n "$(git status --porcelain)" || "$(tested_files)" != "$files" ]]; then
  echo "test_all: the files changed during the tests" >&2
  exit 1
fi
mkdir -p "$(dirname "$note")"
echo "$files" > "$note"
