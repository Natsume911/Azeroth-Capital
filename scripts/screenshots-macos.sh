#!/usr/bin/env bash
# Takes screenshots of every tab of every section of the built app, and of
# Settings, on the fictional demo market (no network, no game data), in the
# dark and the light theme, at a fixed 1280×800 window. A tab is named by
# its page's id (`-AzerothCapitalPage trading`: Trade › Bargains; a
# section's id opens its first tab). Used by CI; also handy locally after
# scripts/build-macos.sh.
#   scripts/screenshots-macos.sh [output dir] [--log]
# With --log, small JPEG copies are also printed base64-encoded between
# markers, so they can be read from the CI log.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Azeroth Capital.app"
OUT="${1:-$ROOT/dist/screenshots}"
LOG="${2:-}"
[[ -d "$APP" ]] || { echo "Build the app first: scripts/build-macos.sh" >&2; exit 1; }
mkdir -p "$OUT"

# A clean desktop: hide the Dock so it covers nothing.
defaults write com.apple.dock autohide -bool true 2>/dev/null && killall Dock 2>/dev/null || true

capture() { # theme page [crafting tab]
  local theme=$1 page=$2 tab=${3:-planner} file="$OUT/$2-$1.png"
  [[ "$tab" != "planner" ]] && file="$OUT/$2-$tab-$1.png"
  pkill -x AzerothCapital 2>/dev/null || true
  sleep 1
  open -n "$APP" --args -AppleLanguages "(en)" -AzerothCapitalDemo YES -AzerothCapitalPage "$page" -AzerothCapitalItem 900004 \
    -appearance "$theme" -AzerothCapitalWindow 1280x800 -AzerothCapitalCraftingTab "$tab"
  sleep 14
  osascript -e 'tell application "Azeroth Capital" to activate' 2>/dev/null || true
  sleep 2
  screencapture -x -o "$file"
  echo "captured $page ($theme)"
  if [[ "$LOG" == "--log" ]]; then
    local small="$OUT/.shot.jpg"
    sips -Z 1280 -s format jpeg -s formatOptions 62 "$file" --out "$small" >/dev/null
    local name; name=$(basename "$file" .png)
    echo "=====SHOT $name BEGIN====="
    base64 -i "$small" | fold -w 900
    echo "=====SHOT $name END====="
    rm -f "$small"
  fi
}

# Today; Market: Prices, Cross-market, Demand; Professions; Trade: Bargains,
# Vendor flipping, Services; Explore: Atlas, Maps; Wealth: Overview,
# Portfolio, Accounting, Character; Settings.
for page in today market markets demand crafting trading vendor services atlas maps dashboard portfolio accounting character settings; do
  capture dark "$page"
done
for page in today dashboard market markets trading settings; do
  capture light "$page"
done
capture dark crafting stock
capture dark crafting lab
capture light demand
pkill -x AzerothCapital 2>/dev/null || true
ls -la "$OUT"
