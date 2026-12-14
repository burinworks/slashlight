#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
REF=""
for r in origin/test test; do git rev-parse -q --verify "$r^{commit}" >/dev/null && { REF="$r"; break; }; done
if [[ -z "$REF" ]]; then git rev-list --count --first-parent HEAD 2>/dev/null || echo 0; exit 0; fi
for c in $(git rev-list --first-parent "$REF"); do
  if git merge-base --is-ancestor "$c" HEAD; then git rev-list --count --first-parent "$c"; exit 0; fi
done
echo 0
