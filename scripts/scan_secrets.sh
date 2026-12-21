#!/bin/bash
# gitleaks over the working tree, or over the whole history with "history". Run before every push:
# this repo is public. A deny-list of private words (names, hostnames) can sit outside the repo
# at ~/.config/unfold/deny-words, one per line; it is checked when present.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "history" ]]; then gitleaks git --no-banner .; else gitleaks dir --no-banner .; fi
deny="${HOME}/.config/unfold/deny-words"
if [[ -f "$deny" ]]; then
  if git ls-files -z | xargs -0 grep -I -n -i -w -F -f "$deny"; then
    echo "scan_secrets: a word from $deny is in the tree" >&2
    exit 1
  fi
fi
