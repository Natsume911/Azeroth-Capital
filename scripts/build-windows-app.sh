#!/usr/bin/env bash
# Builds Azeroth Capital for Windows: the window (desktop/), the shell
# (desktop/src-tauri) and its installer, with the addon inside.
#
#   scripts/build-windows-app.sh      → dist/AzerothCapital-Windows-Setup.exe
#
# Needs Rust, Node.js and, on Windows, WebView2 (part of Windows 10 and 11).
# The version is the workspace's (Cargo.toml); the build number and commit
# are stamped into the app and into the bundled addon, whose self-test
# reports them back, as the Mac build does.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -1)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Error: no workspace version in Cargo.toml" >&2; exit 1; }
BUILD="${GITHUB_RUN_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
COMMIT="$(git rev-parse --short=7 HEAD 2>/dev/null || echo dev)"
export AC_BUILD="$BUILD" AC_COMMIT="$COMMIT"

# The addon the installer carries, stamped with this build.
STAGE=desktop/src-tauri/addon
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R addon/AzerothCapital "$STAGE/AzerothCapital"
# The world catalogue beside it, when its data was generated (at release).
if [[ -f addon/AzerothCapital_World/WorldData.lua ]]; then
  cp -R addon/AzerothCapital_World "$STAGE/AzerothCapital_World"
fi
ADDON_BUILD="${BUILD}-${COMMIT}"
sed -i.bak -e "s/^ns.build = \"dev\"\$/ns.build = \"${ADDON_BUILD}\"/" "$STAGE/AzerothCapital/Core.lua"
rm -f "$STAGE/AzerothCapital/Core.lua.bak"
grep -q "^ns.build = \"${ADDON_BUILD}\"\$" "$STAGE/AzerothCapital/Core.lua" || { echo "addon build stamp failed" >&2; exit 1; }

# The engine's bridge for the window must match the engine.
python3 scripts/gen-desktop-api.py --check

cd desktop
npm ci --no-audit --no-fund
npx tauri build --config "{\"version\":\"${VERSION}\"}" "$@"
cd ..

mkdir -p dist
SETUP="$(ls desktop/src-tauri/target/release/bundle/nsis/*-setup.exe | head -1)"
cp "$SETUP" dist/AzerothCapital-Windows-Setup.exe
echo "dist/AzerothCapital-Windows-Setup.exe (Azeroth Capital ${VERSION}, build ${BUILD} ${COMMIT})"
