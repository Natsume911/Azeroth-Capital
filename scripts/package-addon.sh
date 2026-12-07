#!/usr/bin/env bash
# Packages the addon for CurseForge and other addon sites:
#   <out>/AzerothCapital-<version>.zip, with the AzerothCapital folder at the
#   root of the archive, as the game's AddOns folder expects it.
#
#   scripts/package-addon.sh [out-dir]      (default: dist)
#
# The version is the TOC's "## Version". The archive holds only the addon's
# own files (no tests, no dotfiles); Data/AppData.lua is the empty
# placeholder the desktop app later replaces with prices and lists.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/addon/AzerothCapital"
TOC="$SRC/AzerothCapital.toc"
VERSION="$(sed -n 's/^## Version: *//p' "$TOC" | tr -d '\r' | head -1)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Error: no valid '## Version' in $TOC" >&2; exit 1; }

OUT="${1:-$ROOT/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/AzerothCapital"
(cd "$SRC" && find . -type f ! -name '.*' ! -path '*/.*/*' | tar -cf - -T -) | (cd "$WORK/AzerothCapital" && tar -xf -)

# The placeholder ships, never someone's exported data.
cat > "$WORK/AzerothCapital/Data/AppData.lua" <<'LUA'
-- Placeholder. The Azeroth Capital desktop app replaces this file with
-- market prices, your shopping list and farming routes
-- (Settings > World of Warcraft > Export to the addon), then /reload.
AzerothCapitalAppData = nil
LUA

# Which build the game runs, for the addon's self-test.
sed -i.bak -e "s/^ns.build = \"dev\"\$/ns.build = \"release-$VERSION\"/" "$WORK/AzerothCapital/Core.lua"
rm -f "$WORK/AzerothCapital/Core.lua.bak"
grep -q "^ns.build = \"release-$VERSION\"\$" "$WORK/AzerothCapital/Core.lua" || { echo "Error: build stamp failed" >&2; exit 1; }

ZIP="$OUT/AzerothCapital-$VERSION.zip"
rm -f "$ZIP"
(cd "$WORK" && zip -qr -X "$ZIP" AzerothCapital)
echo "$ZIP"
