#!/usr/bin/env bash
# The starting prices the addon ships with, made from the project's own
# market data (docs/MARKET-DATA.md): downloads the collector's three files
# from the draft release market-data, writes Prices.lua in the same folder
# and puts it in the world catalogue's data,
# addon/AzerothCapital_World/WorldData.lua, made before it
# (scripts/build-price-pack.py says why they have no file of their own).
#
#   GH_TOKEN=... scripts/release-prices.sh [folder for the download] [--alone]
#
# --alone stops at Prices.lua: for a job that hands it to another.
#
# A draft release is seen only with a token that can write to the
# repository. It fails when the files cannot be read, are older than three
# days or say little: a release never goes out without its prices.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$(mktemp -d)}"
mkdir -p "$DIR"
FILES=(index.json.gz current.json.gz history.json.gz)
# (The collector puts new files in the place of the old ones every hour: for
# a while one is not there, and gh is content with the others. They are
# asked for again, for a few minutes at most.)
for try in 1 2 3 4 5; do
  for file in "${FILES[@]}"; do rm -f "$DIR/$file"; done
  gh release download market-data --repo "${GITHUB_REPOSITORY:-Natsume911/Azeroth-Capital}" --dir "$DIR" --clobber \
    --pattern index.json.gz --pattern current.json.gz --pattern history.json.gz || true
  MISSING=""
  for file in "${FILES[@]}"; do [[ -s "$DIR/$file" ]] || MISSING="$MISSING $file"; done
  [[ -z "$MISSING" ]] && break
  if (( try == 5 )); then echo "Error: the release market-data has no$MISSING" >&2; exit 1; fi
  echo "Not there yet:$MISSING. Again in 45 seconds."
  sleep 45
done
# (On Windows python3 is a stub of the store.)
PYTHON="$(command -v python || command -v python3)"
# With them how the bargains turned out (the scorecard's record), for the
# proof beside a bargain in game: without it the addon only says nothing.
rm -f "$DIR/scorecard.json.gz"
gh release download market-data --repo "${GITHUB_REPOSITORY:-Natsume911/Azeroth-Capital}" --dir "$DIR" --clobber \
  --pattern scorecard.json.gz 2>/dev/null || echo "The bargains' results could not be read: left out."
# With them the paces measured by the players who share their results
# (docs/SHARED-RESULTS.md), once there are any.
rm -f "$DIR/learned.json"
gh release download market-data --repo "${GITHUB_REPOSITORY:-Natsume911/Azeroth-Capital}" --dir "$DIR" --clobber \
  --pattern learned.json 2>/dev/null || echo "Nothing learned from players yet."
"$PYTHON" -I "$ROOT/scripts/build-price-pack.py" --market "$DIR" --learned "$DIR/learned.json" --out "$DIR/Prices.lua"
[[ "${2:-}" == "--alone" ]] || "$PYTHON" -I "$ROOT/scripts/build-price-pack.py" --join "$DIR/Prices.lua"
