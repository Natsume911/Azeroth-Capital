#!/usr/bin/env bash
# Copies the addon into a WoW Forever installation (macOS or Linux/Wine).
#   scripts/install-addon.sh ["/Applications/World of Warcraft/_forever_"]
# The desktop app can do the same from Settings → World of Warcraft.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FOREVER="${1:-/Applications/World of Warcraft/_forever_}"
TARGET="$FOREVER/Interface/AddOns"
[[ -d "$FOREVER" ]] || { echo "Folder not found: $FOREVER" >&2; exit 1; }
mkdir -p "$TARGET"
STAGE="$TARGET/.AzerothCapital.installing"
rm -rf "$STAGE"
cp -R "$ROOT/addon/AzerothCapital" "$STAGE"
# Keep the data exported by the app, if any.
if [[ -f "$TARGET/AzerothCapital/Data/AppData.lua" ]]; then
  cp "$TARGET/AzerothCapital/Data/AppData.lua" "$STAGE/Data/AppData.lua"
fi
rm -rf "$TARGET/AzerothCapital"
mv "$STAGE" "$TARGET/AzerothCapital"
# The world catalogue beside it, when its data was generated
# (python3 -I scripts/build-world-pack.py).
if [[ -f "$ROOT/addon/AzerothCapital_World/WorldData.lua" ]]; then
  rm -rf "$TARGET/.AzerothCapital_World.installing"
  cp -R "$ROOT/addon/AzerothCapital_World" "$TARGET/.AzerothCapital_World.installing"
  rm -rf "$TARGET/AzerothCapital_World"
  mv "$TARGET/.AzerothCapital_World.installing" "$TARGET/AzerothCapital_World"
fi
echo "Installed in $TARGET/AzerothCapital — restart WoW (or /reload) and enable \"Azeroth Capital\"."
