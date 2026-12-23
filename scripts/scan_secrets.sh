#!/bin/bash
# gitleaks over the working tree, or over the whole history with "history". Run before every push:
# this repo is public. A deny-list of private words (names, hostnames) can sit outside the repo
# at ~/.config/unfold/deny-words, one per line; it is checked against the tree and against the
# messages of the commits GitHub's main doesn't have yet, and the script says so when there is no list.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "history" ]]; then gitleaks git --no-banner .; else gitleaks dir --no-banner .; fi
deny="${HOME}/.config/unfold/deny-words"
if [[ ! -f "$deny" ]]; then
  echo "scan_secrets: no list of private words at $deny, so none were looked for" >&2
  exit 0
fi
if git ls-files -z | xargs -0 grep -I -n -i -w -F -f "$deny"; then
  echo "scan_secrets: a word from $deny is in the tree" >&2
  exit 1
fi
if ! git rev-parse --verify --quiet origin/main >/dev/null; then
  echo "scan_secrets: no origin/main to compare with; run git fetch first" >&2
  exit 1
fi
if git log --format='%h %B' origin/main..HEAD | grep -n -i -w -F -f "$deny"; then
  echo "scan_secrets: a word from $deny is in a commit message" >&2
  exit 1
fi
