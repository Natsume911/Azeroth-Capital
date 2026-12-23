#!/usr/bin/env bash
# The starting prices the addon ships with, made from the project's own
# market data (docs/MARKET-DATA.md): downloads the collector's three files
# from the draft release market-data and writes
# addon/AzerothCapital_World/Prices.lua (scripts/build-price-pack.py).
#
#   GH_TOKEN=... scripts/release-prices.sh [folder for the download]
#
# A draft release is seen only with a token that can write to the
# repository. It fails when the files cannot be read, are older than three
# days or say little: a release never goes out without its prices.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$(mktemp -d)}"
mkdir -p "$DIR"
gh release download market-data --repo "${GITHUB_REPOSITORY:-Natsume911/Azeroth-Capital}" --dir "$DIR" --clobber \
  --pattern index.json.gz --pattern current.json.gz --pattern history.json.gz
# (On Windows python3 is a stub of the store.)
PYTHON="$(command -v python || command -v python3)"
"$PYTHON" -I "$ROOT/scripts/build-price-pack.py" --market "$DIR"
