#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${OUT:-build/dev-suite}"
DELAY="${DELAY:-2}"
TIMEOUT="${TIMEOUT:-40}"
APP="build/Slashlight.app"
mkdir -p "$OUT"

if [[ "${NO_BUILD:-}" != 1 ]]; then
  SIGNING_IDENTITY=- scripts/build-app.sh >/dev/null 2>&1
fi
EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"

run() {
  local home
  home="$(mktemp -d "${TMPDIR:-/tmp}/slashlight-suite.XXXXXX")"
  local extra=()
  [[ "${DARK:-}" == 1 ]] && extra+=(--dark)
  SLASHLIGHT_ISOLATED_HOME="$home" perl -e 'alarm shift; exec @ARGV' "$TIMEOUT" "$EXE" "$@" ${extra[@]+"${extra[@]}"} 2>/dev/null \
    || { local code=$?; [[ $code == 142 ]] && echo "!! timed out after ${TIMEOUT}s: $*" >&2; return "$code"; }
  rm -rf "$home"
}

slug() { tr -cs '[:alnum:]' '-' <<<"$1" | sed 's/^-//; s/-$//'; }

query() {
  local q="$1" png
  png="$OUT/query-$(slug "$q").png"
  echo "── search \"$q\" → $png"
  run --dump --snapshot "$png" --query "$q" --delay "$DELAY"
}

open_ext() {
  local id="$1" png
  png="$OUT/open-$(slug "$id").png"
  echo "── open $id → $png"
  run --dump --snapshot "$png" --open "$id" --delay "$DELAY"
}

settings() {
  local tab="$1" png
  png="$OUT/settings-$(slug "$tab").png"
  echo "── Settings → $tab → $png"
  run --settings --tab "$tab" --snapshot-settings "$png"
}

case "${1:-all}" in
  query) query "${2:?query text}" ;;
  open) open_ext "${2:?extension id}" ;;
  settings) settings "${2:?tab name}" ;;
  all)
    query "his"
    query "settings"
    query "saf"
    query "2+2"
    open_ext clipboard
    for tab in General Hotkeys Extensions Permissions About; do settings "$tab"; done
    ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
