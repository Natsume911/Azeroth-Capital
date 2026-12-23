#!/usr/bin/env bash
# Packages the addon for CurseForge and other addon sites:
#   <out>/AzerothCapital-<version>.zip, with the AzerothCapital and
#   AzerothCapital_World folders at the root of the archive, as the game's
#   AddOns folder expects them.
#
#   scripts/package-addon.sh [out-dir]      (default: dist)
#
# The version is the TOC's "## Version". The archive holds only the addon's
# own files (no tests, no dotfiles); Data/AppData.lua is the empty
# placeholder the desktop app later replaces with prices and lists.
# AzerothCapital_World is the world catalogue and the starting prices, loaded
# on demand: its WorldData.lua, which holds both, is generated first
# (scripts/build-world-pack.py and scripts/release-prices.sh, at release in
# CI); without them, or with prices over three days old, the archive is not
# made.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/addon/AzerothCapital"
WORLD="$ROOT/addon/AzerothCapital_World"
TOC="$SRC/AzerothCapital.toc"
VERSION="$(sed -n 's/^## Version: *//p' "$TOC" | tr -d '\r' | head -1)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Error: no valid '## Version' in $TOC" >&2; exit 1; }
WORLD_VERSION="$(sed -n 's/^## Version: *//p' "$WORLD/AzerothCapital_World.toc" | tr -d '\r' | head -1)"
[[ "$WORLD_VERSION" == "$VERSION" ]] || { echo "Error: AzerothCapital_World.toc is at version $WORLD_VERSION, the addon at $VERSION: raise both" >&2; exit 1; }
[[ -s "$WORLD/WorldData.lua" ]] || { echo "Error: $WORLD/WorldData.lua is missing: run python3 -I scripts/build-world-pack.py --cache <dir> first" >&2; exit 1; }
grep -q '^AzerothCapitalWorldData = {' "$WORLD/WorldData.lua" || { echo "Error: $WORLD/WorldData.lua is not a world pack" >&2; exit 1; }
PRICES_DAY="$(sed -n '/^AzerothCapitalWorldPrices = {/,$ s/^format=1,day=\([0-9]*\),.*/\1/p' "$WORLD/WorldData.lua" | head -1)"
[[ "$PRICES_DAY" =~ ^[0-9]+$ ]] || { echo "Error: the starting prices are missing from $WORLD/WorldData.lua: run scripts/release-prices.sh first" >&2; exit 1; }
(( $(date -u +%s) / 86400 - PRICES_DAY <= 3 )) || { echo "Error: the prices in $WORLD/WorldData.lua are over three days old: run scripts/release-prices.sh again" >&2; exit 1; }

OUT="${1:-$ROOT/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/AzerothCapital" "$WORK/AzerothCapital_World"
(cd "$SRC" && find . -type f ! -name '.*' ! -path '*/.*/*' | tar -cf - -T -) | (cd "$WORK/AzerothCapital" && tar -xf -)
(cd "$WORLD" && find . -type f ! -name '.*' ! -path '*/.*/*' | tar -cf - -T -) | (cd "$WORK/AzerothCapital_World" && tar -xf -)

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
# When it was packaged, for the reminder of an old release.
RELEASED="${SOURCE_DATE_EPOCH:-$(date -u +%s)}"
sed -i.bak -e "s/^ns.released = nil\$/ns.released = $RELEASED/" "$WORK/AzerothCapital/Core.lua"
rm -f "$WORK/AzerothCapital/Core.lua.bak"
grep -q "^ns.released = $RELEASED\$" "$WORK/AzerothCapital/Core.lua" || { echo "Error: release time stamp failed" >&2; exit 1; }

# Every file a .toc names is in the archive: the game says "Error loading"
# of one that is not.
for toc in "$WORK/AzerothCapital/AzerothCapital.toc" "$WORK/AzerothCapital_World/AzerothCapital_World.toc"; do
  while IFS= read -r file; do
    [[ -s "$(dirname "$toc")/$file" ]] || { echo "Error: $(basename "$toc") names $file, which is not there" >&2; exit 1; }
  done < <(tr -d '\r' < "$toc" | grep -vE '^(#|[[:space:]]*$)' | tr '\\' '/')
done

ZIP="$OUT/AzerothCapital-$VERSION.zip"
rm -f "$ZIP"
(cd "$WORK" && zip -qr -X "$ZIP" AzerothCapital AzerothCapital_World)
echo "$ZIP"
