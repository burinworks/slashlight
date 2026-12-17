#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
FEED="${1:-}"
REF=""
BASE=""
for r in origin/test test; do git rev-parse -q --verify "$r^{commit}" >/dev/null && { REF="$r"; break; }; done
if [[ -z "$REF" ]]; then
  N="$(git rev-list --count --first-parent HEAD 2>/dev/null || echo 0)"
else
  N=0
  for c in $(git rev-list --first-parent "$REF"); do
    if git merge-base --is-ancestor "$c" HEAD; then N="$(git rev-list --count --first-parent "$c")"; BASE="$c"; break; fi
  done
fi
if [[ -z "$FEED" || ! -s "$FEED" ]]; then echo "$N"; exit 0; fi
MAX="$(grep -o '<sparkle:version>[0-9]*</sparkle:version>' "$FEED" | grep -o '[0-9]*' | sort -n | tail -1 || true)"
MAX="${MAX:-0}"
if (( N > MAX )); then echo "$N"
elif (( N == MAX )) && [[ -n "$BASE" ]] && git diff --quiet "$BASE" HEAD; then echo "$N"
else echo "$((MAX + 1))"
fi
