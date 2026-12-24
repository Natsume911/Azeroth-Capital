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
#
# Signed when AC_WINDOWS_SIGN is set (the Release workflow sets it up from
# the repository's secrets: scripts/sign-windows.ps1 -Setup, docs/SIGNING.md):
# Tauri then signs the app, its uninstaller and the installer with
# scripts/sign-windows.ps1 as it builds them. Without it nothing is signed.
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

CONFIG="{\"version\":\"${VERSION}\"}"
if [[ -n "${AC_WINDOWS_SIGN:-}" ]]; then
  SIGN_SCRIPT="$(cygpath -m "$PWD/scripts/sign-windows.ps1" 2>/dev/null || echo "$PWD/scripts/sign-windows.ps1")"
  [[ "$SIGN_SCRIPT" =~ ^[A-Za-z0-9:/._-]+$ ]] || { echo "Error: unexpected characters in $SIGN_SCRIPT" >&2; exit 1; }
  # "%1": the file Tauri signs (bundle > windows > signCommand).
  CONFIG="{\"version\":\"${VERSION}\",\"bundle\":{\"windows\":{\"signCommand\":{\"cmd\":\"pwsh\",\"args\":[\"-NoProfile\",\"-NonInteractive\",\"-ExecutionPolicy\",\"Bypass\",\"-File\",\"${SIGN_SCRIPT}\",\"-Path\",\"%1\"]}}}}"
  echo "Signing on: the app, its uninstaller and the installer."
fi

cd desktop
# (The packages' own install scripts do not see the signing secret.)
env -u AZURE_CLIENT_SECRET npm ci --no-audit --no-fund
npx tauri build --config "$CONFIG" "$@"
cd ..

mkdir -p dist
# This version's installer, by its name: the CI keeps the build folder between
# runs, with the installers of earlier versions still in it.
SETUPS=(desktop/src-tauri/target/release/bundle/nsis/*_"${VERSION}"_*-setup.exe)
[[ ${#SETUPS[@]} -eq 1 && -f "${SETUPS[0]}" ]] || { echo "Error: not one installer of ${VERSION}: ${SETUPS[*]}" >&2; exit 1; }
cp "${SETUPS[0]}" dist/AzerothCapital-Windows-Setup.exe
if [[ -n "${AC_WINDOWS_SIGN:-}" ]]; then
  # The installer's signature must hold; the app's (signed in place by
  # Tauri before it is packed) is checked too.
  pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File scripts/sign-windows.ps1 -Verify dist/AzerothCapital-Windows-Setup.exe
  pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File scripts/sign-windows.ps1 -Verify desktop/src-tauri/target/release/azeroth-capital.exe \
    || echo "::warning::The app's own file in target/release shows no valid signature: check the installed app (docs/SIGNING.md)."
fi
echo "dist/AzerothCapital-Windows-Setup.exe (Azeroth Capital ${VERSION}, build ${BUILD} ${COMMIT})"
